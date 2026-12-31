//! Local persistence for already-encrypted KDBX bytes. The caller authenticates
//! the initial file and supplies a verifier for each subsequent revision.
//! Live vaults are only replaced by same-directory rename, never truncated.

use sha2::{Digest, Sha256};
use std::{
    ffi::OsString,
    fmt,
    fs::{self, DirBuilder, File, OpenOptions},
    io::{self, Read, Write},
    os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt},
    path::{Path, PathBuf},
};
use tempfile::NamedTempFile;

const RETAIN: usize = 10;
const BACKUP_SUFFIX: &str = ".vaulta-backups";
// This experiment reopens whole revisions in memory. Bound untrusted reads
// before any allocation and enforce the same ceiling when publishing.
const MAX_BYTES: u64 = 256 * 1024 * 1024;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Error {
    Conflict,
    Verification,
    InvalidPath,
    AlreadyExists,
    ReadOnly,
    NoSpace,
    Interrupted,
    Io,
    /// The new revision was published. Reopen before attempting another save.
    Durability,
}

impl Error {
    pub fn code(self) -> &'static str {
        match self {
            Self::Conflict => "conflict",
            Self::Verification => "verification",
            Self::InvalidPath => "invalidPath",
            Self::AlreadyExists => "alreadyExists",
            Self::ReadOnly => "readOnly",
            Self::NoSpace => "noSpace",
            Self::Interrupted => "interrupted",
            Self::Io => "io",
            Self::Durability => "durability",
        }
    }
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.code())
    }
}

impl std::error::Error for Error {}

impl From<io::Error> for Error {
    fn from(e: io::Error) -> Self {
        match e.kind() {
            io::ErrorKind::AlreadyExists => Self::AlreadyExists,
            io::ErrorKind::PermissionDenied | io::ErrorKind::ReadOnlyFilesystem => Self::ReadOnly,
            io::ErrorKind::StorageFull | io::ErrorKind::QuotaExceeded => Self::NoSpace,
            io::ErrorKind::Interrupted => Self::Interrupted,
            _ if e.raw_os_error() == Some(libc::ELOOP) => Self::InvalidPath,
            _ => Self::Io,
        }
    }
}

type Result<T> = std::result::Result<T, Error>;

#[derive(PartialEq, Eq)]
struct Revision {
    device: u64,
    inode: u64,
    digest: [u8; 32],
}

impl Revision {
    fn of(file: &File, bytes: &[u8]) -> Result<Self> {
        let meta = file.metadata()?;
        Ok(Self {
            device: meta.dev(),
            inode: meta.ino(),
            digest: Sha256::digest(bytes).into(),
        })
    }
}

pub struct Store {
    path: PathBuf,
    revision: Revision,
}

fn absolute(path: &Path) -> Result<PathBuf> {
    let path = std::path::absolute(path)?;
    let name = path.file_name().ok_or(Error::InvalidPath)?;
    Ok(path
        .parent()
        .ok_or(Error::InvalidPath)?
        .canonicalize()?
        .join(name))
}

fn backup_dir(path: &Path) -> PathBuf {
    let mut name = OsString::from(".");
    name.push(path.file_name().expect("validated vault filename"));
    name.push(BACKUP_SUFFIX);
    path.with_file_name(name)
}

fn is_managed_snapshot(path: &Path) -> bool {
    path.file_name()
        .is_some_and(|name| version(Path::new(&name.to_ascii_lowercase())).is_some())
        && path.parent().and_then(Path::file_name).is_some_and(|n| {
            let lower = n.to_ascii_lowercase();
            let name = lower.as_encoded_bytes();
            name.starts_with(b".") && name.ends_with(BACKUP_SUFFIX.as_bytes())
        })
}

fn check_new_vault_destination(path: &Path) -> Result<()> {
    // Independent vaults must not share a retention queue or be pruned as a snapshot.
    if is_managed_snapshot(path) {
        return Err(Error::InvalidPath);
    }
    match backup_dir(path).symlink_metadata() {
        Ok(_) => Err(Error::AlreadyExists),
        Err(e)
            if e.kind() == io::ErrorKind::NotFound
                || e.raw_os_error() == Some(libc::ENAMETOOLONG) =>
        {
            Ok(())
        }
        Err(e) => Err(e.into()),
    }
}

fn regular(path: &Path, writable: bool) -> Result<File> {
    let file = OpenOptions::new()
        .read(true)
        .write(writable)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(path)?;
    let meta = file.metadata()?;
    if !meta.is_file() || meta.nlink() != 1 {
        return Err(Error::InvalidPath);
    }
    if writable && meta.permissions().readonly() {
        return Err(Error::ReadOnly);
    }
    Ok(file)
}

struct AdvisoryLock(File);

impl Drop for AdvisoryLock {
    fn drop(&mut self) {
        // A concurrently spawned process can hold a duplicate descriptor
        // until exec. Closing our descriptor alone then leaves flock active.
        let _ = self.0.unlock();
    }
}

impl AdvisoryLock {
    fn exclusive(file: File) -> Result<Self> {
        file.try_lock().map_err(|e| match e {
            fs::TryLockError::WouldBlock => Error::Conflict,
            fs::TryLockError::Error(err) => err.into(),
        })?;
        Ok(Self(file))
    }

    fn shared(file: File) -> Result<Self> {
        file.try_lock_shared().map_err(|_| Error::Conflict)?;
        Ok(Self(file))
    }
}

fn read(file: &mut File) -> Result<Vec<u8>> {
    if file.metadata()?.len() > MAX_BYTES {
        return Err(Error::Verification);
    }
    let mut bytes = Vec::new();
    file.take(MAX_BYTES + 1).read_to_end(&mut bytes)?;
    if bytes.len() as u64 > MAX_BYTES {
        return Err(Error::Verification);
    }
    Ok(bytes)
}

fn read_revision(path: &Path, writable: bool) -> Result<(Revision, Vec<u8>)> {
    let mut file = regular(path, writable)?;
    let bytes = read(&mut file)?;
    let revision = Revision::of(&file, &bytes)?;
    Ok((revision, bytes))
}

fn sync_parent(path: &Path) -> Result<()> {
    File::open(path.parent().ok_or(Error::InvalidPath)?)?.sync_all()?;
    Ok(())
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Point {
    BackupDirectorySync,
    BackupWrite,
    BackupSync,
    StageWrite,
    StageSync,
    Replace,
    ExportWrite,
    #[cfg(test)]
    DirectWrite,
    CommitSync,
}

#[cfg(test)]
thread_local! {
    static CRASH: std::cell::Cell<Option<Point>> = const { std::cell::Cell::new(None) };
    static FAILURE: std::cell::Cell<Option<(Point, Error)>> = const { std::cell::Cell::new(None) };
}

fn checkpoint(_point: Point) -> Result<()> {
    #[cfg(test)]
    if CRASH.get() == Some(_point) {
        // The parent test sends SIGKILL. Do not run destructors on timeout.
        File::create_new("ready").unwrap();
        std::thread::sleep(std::time::Duration::from_secs(15));
        std::process::exit(77);
    }
    #[cfg(test)]
    if let Some((point, error)) = FAILURE.get()
        && point == _point
    {
        FAILURE.set(None);
        return Err(error);
    }
    Ok(())
}

fn write_synced(file: &mut File, bytes: &[u8], point: Point) -> Result<()> {
    if bytes.is_empty() || bytes.len() as u64 > MAX_BYTES {
        return Err(Error::Verification);
    }
    let (first, rest) = bytes.split_at(bytes.len() / 2);
    file.write_all(first)?;
    checkpoint(point)?;
    file.write_all(rest)?;
    if point == Point::StageWrite {
        checkpoint(Point::StageSync)?;
    }
    file.sync_all()?;
    Ok(())
}

fn stage(path: &Path, bytes: &[u8], point: Point) -> Result<NamedTempFile> {
    let mut temp = NamedTempFile::new_in(path.parent().ok_or(Error::InvalidPath)?)?;
    write_synced(temp.as_file_mut(), bytes, point)?;
    Ok(temp)
}

fn verify_copy(path: &Path, expected: &[u8], verify: impl FnOnce(&[u8]) -> bool) -> Result<()> {
    let bytes = read(&mut regular(path, false)?)?;
    if bytes != expected || !verify(&bytes) {
        return Err(Error::Verification);
    }
    Ok(())
}

fn publish_new<G>(
    path: &Path,
    bytes: &[u8],
    point: Point,
    guard: impl FnOnce() -> Option<G>,
) -> Result<File> {
    publish_staged(path, bytes, stage(path, bytes, point)?, point, guard)
}

fn publish_staged<G>(
    path: &Path,
    bytes: &[u8],
    temp: NamedTempFile,
    point: Point,
    guard: impl FnOnce() -> Option<G>,
) -> Result<File> {
    verify_copy(temp.path(), bytes, |_| true)?;
    let permit = guard().ok_or(Error::Interrupted)?;
    if point != Point::BackupWrite {
        check_new_vault_destination(path)?;
    }
    let file = temp.persist_noclobber(path).map_err(|e| e.error)?;
    drop(permit);
    if point != Point::BackupWrite {
        sync_parent(path).map_err(|_| Error::Durability)?;
    }
    Ok(file)
}

impl Store {
    pub fn create(path: &Path, bytes: &[u8]) -> Result<Self> {
        Self::create_guarded(path, bytes, || Some(()))
    }

    /// Acquire the revocation guard only for atomic publication. Approval
    /// can be withdrawn during verification without blocking on the disk.
    pub fn create_guarded<G>(
        path: &Path,
        bytes: &[u8],
        guard: impl FnOnce() -> Option<G>,
    ) -> Result<Self> {
        let path = absolute(path)?;
        check_new_vault_destination(&path)?;
        let file = publish_new(&path, bytes, Point::StageWrite, guard)?;
        let revision = Revision::of(&file, bytes)?;
        Ok(Self { path, revision })
    }

    pub fn open(path: &Path) -> Result<(Self, Vec<u8>)> {
        let path = absolute(path)?;
        let (revision, bytes) = read_revision(&path, false)?;
        Ok((Self { path, revision }, bytes))
    }

    pub fn is_managed_snapshot(&self) -> bool {
        is_managed_snapshot(&self.path)
    }

    fn current(&self, writable: bool) -> Result<Vec<u8>> {
        let (revision, bytes) = read_revision(&self.path, writable).map_err(|error| {
            if writable && error == Error::ReadOnly {
                Error::ReadOnly
            } else {
                Error::Conflict
            }
        })?;
        if revision != self.revision {
            return Err(Error::Conflict);
        }
        Ok(bytes)
    }

    /// Publish a portable copy only after reading back the complete revision.
    pub fn export(&self, destination: &Path) -> Result<()> {
        self.export_guarded(destination, || Some(()))
    }

    pub fn export_guarded<G>(
        &self,
        destination: &Path,
        guard: impl FnOnce() -> Option<G>,
    ) -> Result<()> {
        let bytes = self.current(false)?;
        let destination = absolute(destination)?;
        check_new_vault_destination(&destination)?;
        publish_new(&destination, &bytes, Point::ExportWrite, guard)?;
        Ok(())
    }

    /// Publish a separately encoded and verified copy of the open revision.
    /// Coordinate with other Store writers and recheck the source after staging.
    /// Independent external writers may ignore the advisory lock.
    pub fn copy_guarded<G>(
        &self,
        destination: &Path,
        bytes: &[u8],
        guard: impl FnOnce() -> Option<G>,
    ) -> Result<()> {
        let destination = absolute(destination)?;
        if destination == self.path {
            return Err(Error::AlreadyExists);
        }
        let temp = stage(&destination, bytes, Point::StageWrite)?;
        let source = regular(&self.path, false).map_err(|_| Error::Conflict)?;
        let _source = AdvisoryLock::shared(source)?;
        drop(self.current(false)?);
        check_new_vault_destination(&destination)?;
        publish_staged(&destination, bytes, temp, Point::StageWrite, guard)?;
        Ok(())
    }

    pub fn save(&mut self, bytes: &[u8], verify: impl FnOnce(&[u8]) -> bool) -> Result<()> {
        self.save_guarded(bytes, verify, || Some(()))
    }

    pub fn save_guarded<G>(
        &mut self,
        bytes: &[u8],
        verify: impl FnOnce(&[u8]) -> bool,
        guard: impl FnOnce() -> Option<G>,
    ) -> Result<()> {
        if self.is_managed_snapshot() {
            return Err(Error::ReadOnly);
        }
        // Fail fast on competing writers so that a busy vault cannot delay
        // session lock. Hold the old and new inode locks across publication.
        let _current = AdvisoryLock::exclusive(regular(&self.path, true)?)?;
        let previous = self.current(false)?;
        let snapshots = self.backup(&previous)?;
        drop(previous);

        let temp = stage(&self.path, bytes, Point::StageWrite)?;
        verify_copy(temp.path(), bytes, verify)?;
        let next = Revision::of(temp.as_file(), bytes)?;
        let (file, temp) = temp.into_parts();
        let _next = AdvisoryLock::exclusive(file)?;
        // The KDBX verifier can take seconds. Check both paths again.
        verify_copy(&temp, bytes, |_| true)?;
        if self.backups()? != snapshots {
            return Err(Error::Conflict);
        }
        let (_, backup) = Self::open(&snapshots[0]).map_err(|_| Error::Conflict)?;
        if self.current(true)? != backup {
            return Err(Error::Conflict);
        }
        checkpoint(Point::Replace)?;
        let permit = guard().ok_or(Error::Interrupted)?;
        temp.persist(&self.path).map_err(|e| e.error)?;
        drop(permit);
        checkpoint(Point::CommitSync)
            .and_then(|_| sync_parent(&self.path))
            .map_err(|_| Error::Durability)?;
        // Failed saves may leave one extra snapshot. Expiring it earlier
        // could destroy the selected restore source before a successful retry.
        if snapshots.len() > RETAIN {
            if self.backups().map_err(|_| Error::Durability)? != snapshots {
                return Err(Error::Durability);
            }
            for path in &snapshots[RETAIN..] {
                fs::remove_file(path).map_err(|_| Error::Durability)?;
            }
            sync_parent(&snapshots[0]).map_err(|_| Error::Durability)?;
        }
        self.revision = next;
        Ok(())
    }

    /// Return managed snapshots newest first, without creating any files.
    pub fn backups(&self) -> Result<Vec<PathBuf>> {
        let dir = backup_dir(&self.path);
        match dir.symlink_metadata() {
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(vec![]),
            Err(e) => return Err(e.into()),
            Ok(m) if !m.is_dir() || m.mode() & 0o077 != 0 => return Err(Error::InvalidPath),
            _ => {}
        }
        let mut snapshots = Vec::new();
        for entry in fs::read_dir(dir)? {
            let entry = entry?;
            let path = entry.path();
            if version(&path).is_some() && entry.file_type()?.is_file() {
                snapshots.push(path);
            }
        }
        snapshots.sort_unstable_by(|a, b| b.cmp(a));
        Ok(snapshots)
    }

    fn backup(&self, bytes: &[u8]) -> Result<Vec<PathBuf>> {
        let dir = backup_dir(&self.path);
        match DirBuilder::new().mode(0o700).create(&dir) {
            Ok(()) => {}
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {}
            Err(e) => return Err(e.into()),
        }
        let mut paths = self.backups()?;
        // A previous sync failure can leave the directory or snapshot visible.
        // Confirm both entries are durable before replacing the live vault.
        checkpoint(Point::BackupDirectorySync)?;
        sync_parent(&dir)?;
        let latest = paths
            .first()
            .map(|p| read(&mut regular(p, false)?))
            .transpose()?;
        if latest.as_deref() != Some(bytes) {
            let sequence = paths
                .first()
                .and_then(|p| version(p))
                .unwrap_or(0)
                .checked_add(1)
                .ok_or(Error::Io)?;
            let path = dir.join(format!("snapshot-{sequence:020}.kdbx"));
            publish_new(&path, bytes, Point::BackupWrite, || Some(()))?;
            paths.insert(0, path);
        }
        checkpoint(Point::BackupSync)
            .and_then(|_| sync_parent(&paths[0]))
            .map_err(|_| Error::Io)?;
        Ok(paths)
    }

    pub fn restore(&mut self, path: &Path, verify: impl FnOnce(&[u8]) -> bool) -> Result<()> {
        self.restore_guarded(path, verify, || Some(()))
    }

    pub fn restore_guarded<G>(
        &mut self,
        path: &Path,
        verify: impl FnOnce(&[u8]) -> bool,
        guard: impl FnOnce() -> Option<G>,
    ) -> Result<()> {
        if !self.backups()?.iter().any(|p| p == path) {
            return Err(Error::InvalidPath);
        }
        let bytes = read(&mut regular(path, false)?)?;
        self.save_guarded(&bytes, verify, guard)
    }
}

fn version(path: &Path) -> Option<u64> {
    let digits = path
        .file_name()?
        .to_str()?
        .strip_prefix("snapshot-")?
        .strip_suffix(".kdbx")?;
    if digits.len() != 20 || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    digits.parse().ok()
}

#[cfg(test)]
mod tests;
