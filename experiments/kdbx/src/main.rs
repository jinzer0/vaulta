//! Disposable, synthetic interoperability experiment. No user file input.
mod isolated;
use keepassxcr::{
    Credentials, Database, Entry, Group, KdbxFile,
    crypto::{KdfConfig, KeyFile, ProtectedStreamAlgo},
    format::KdbxVersion as Version,
    model::{Attachment, RawElement},
};
use ov_kdbx::model::Database as Snapshot;
use std::{
    fs,
    io::Write,
    path::{Path, PathBuf},
    process::{ExitStatus, Stdio},
};
type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
const PASSWORD: &str = "vaulta-synthetic-only";
const KEY: [u8; 32] = [45; 32];
const OLD: &str = "sample";
const NEW: &str = "changed";
const SECOND_EDIT: &str = "second-edit";
struct Fixture {
    dir: tempfile::TempDir,
    source: PathBuf,
    keys: Credentials,
    composite: bool,
}

impl Fixture {
    fn new(version: Version, composite: bool) -> Result<Self> {
        let dir = tempfile::tempdir()?;
        let source = dir.path().join("base.kdbx");
        let mut builder = Credentials::builder().password(PASSWORD);
        if composite {
            let path = dir.path().join("factor.keyx");
            fs::write(&path, KEY)?;
            builder = builder.key_file(KeyFile::load(&path)?);
        }
        let keys = builder.build();
        let mut database = Database::new("Synthetic".into());
        let mut group = Group::new("Team".into());
        let mut entry = Entry::new("Demo".into());
        entry.set_username(OLD.into());
        entry.set_password("fixture-secret".to_string().into());
        entry.set_url("https://example.invalid".into());
        entry.set_custom_field(
            "otp".into(),
            "otpauth://totp/demo?secret=JBSWY3DPEHPK3PXP".into(),
            true,
        );
        entry.set_custom_field(
            "KPEX_PASSKEY_RELYING_PARTY".into(),
            "example.invalid".into(),
            false,
        );
        entry.set_custom_field(
            "KPEX_PASSKEY_PRIVATE_KEY_PEM".into(),
            "synthetic-marker".into(),
            true,
        );
        entry.set_custom_field("Reference".into(), "{REF:U@T:Demo}".into(), false);
        entry.attachments_mut().push(Attachment::new(
            "hello.txt".into(),
            b"synthetic text".to_vec(),
        ));
        entry
            .attachments_mut()
            .push(Attachment::new("raw.bin".into(), vec![0, 255, 64, 42]));
        entry.extra_mut().push(RawElement::new(
            "CustomData".into(),
            "<CustomData><Item><Key>Scope</Key><Value>example</Value></Item></CustomData>".into(),
        ));
        entry.extra_mut().push(RawElement::new(
            "Vendor".into(),
            r#"<Vendor flag="yes"><Child>retained</Child></Vendor>"#.into(),
        ));
        let mut previous = Entry::with_uuid(entry.uuid(), "Old".into());
        previous.set_username("earlier".into());
        entry.history_mut().push(previous);
        group.entries_mut().push(entry);
        database.root_mut().groups_mut().push(group);
        let mut db = KdbxFile::new(database);
        db.version = version;
        if version == Version::V3_1 {
            db.kdf = KdfConfig::default_aes(true);
            db.protected_stream = ProtectedStreamAlgo::Salsa20;
        } else if version == Version::V4_0 {
            db.kdf = KdfConfig::default_aes(false);
        } else {
            db.cipher = keepassxcr::crypto::CipherId::ChaCha20;
        }
        db.save(&source, &keys)?;
        Ok(Self {
            dir,
            source,
            keys,
            composite,
        })
    }
    fn key(&self) -> ov_kdbx::CompositeKey {
        ov_kdbx::vault::password_credentials(Some(PASSWORD), self.composite.then_some(&KEY[..]))
    }
    fn read(&self, path: &Path) -> Result<Snapshot> {
        Ok(ov_kdbx::read(&fs::read(path)?, &self.key())?)
    }
    fn encode(&self, mut db: Snapshot, username: Option<&str>) -> Result<Vec<u8>> {
        if let Some(value) = username {
            let field = db
                .root
                .groups
                .first_mut()
                .and_then(|g| g.entries.first_mut())
                .and_then(|e| e.strings.iter_mut().find(|s| s.key == "UserName"))
                .ok_or("missing fixture username")?;
            *field.value = value.into();
        }
        Ok(ov_kdbx::write(&db, &self.key())?)
    }
    // Both branches start from the same immutable client output, never the base fixture.
    fn resave(&self, saved: &Snapshot, username: Option<&str>) -> Result<String> {
        let bytes = self.encode(saved.clone(), username)?;
        let reopened = ov_kdbx::read(&bytes, &self.key())?;
        Ok(compare(saved, &reopened, username))
    }
    fn run(&self, candidate: &str, edit: bool, out: &Path) -> Result<()> {
        match candidate {
            "openvireo" => {
                fs::write(
                    out,
                    self.encode(self.read(&self.source)?, edit.then_some(NEW))?,
                )?;
            }
            "keepass" => {
                let key = || -> Result<_> {
                    let k = keepass::DatabaseKey::new().with_password(PASSWORD);
                    Ok(if self.composite {
                        k.with_keyfile(&mut &KEY[..])?
                    } else {
                        k
                    })
                };
                let mut db =
                    keepass::db::Database::open(&mut fs::File::open(&self.source)?, key()?)?;
                if edit {
                    let id = db
                        .iter_all_entries()
                        .find(|e| e.get_title() == Some("Demo"))
                        .ok_or("entry")?
                        .id();
                    db.entry_mut(id)
                        .ok_or("id")?
                        .set_unprotected("UserName", NEW);
                }
                db.save(&mut fs::File::create(out)?, key()?)?;
            }
            "keepassxcr" => {
                let mut db = KdbxFile::open(&self.source, &self.keys)?;
                if edit {
                    db.database
                        .entry_by_path_mut(&["Team"], "Demo")
                        .ok_or("entry")?
                        .set_username(NEW.into());
                }
                db.save(out, &self.keys)?;
            }
            "KeePassXC" => {
                fs::copy(&self.source, out)?;
                let profile = tempfile::tempdir()?;
                let mut c = isolated::isolated_command(
                    &std::env::var_os("KEEPASSXC_CLI").ok_or("CLI missing")?,
                    profile.path(),
                );
                c.args(["edit", "-q", "-u", if edit { NEW } else { OLD }]);
                if self.composite {
                    c.arg("-k").arg(self.dir.path().join("factor.keyx"));
                }
                let mut child = c.arg(out).arg("Team/Demo").stdin(Stdio::piped()).spawn()?;
                let write = writeln!(child.stdin.take().ok_or("stdin")?, "{PASSWORD}");
                check_status(child.wait()?)?;
                write?;
            }
            "MacPassKit" => {
                let profile = tempfile::tempdir()?;
                let mut c = isolated::isolated_command(
                    &std::env::var_os("MACPASS_PROBE").ok_or("probe missing")?,
                    profile.path(),
                );
                c.arg(&self.source)
                    .arg(out)
                    .arg(if edit { NEW } else { OLD });
                if self.composite {
                    c.arg(self.dir.path().join("factor.keyx"));
                }
                check_status(c.status()?)?;
            }
            _ => return Err("unexpected tool".into()),
        }
        Ok(())
    }
}

fn same_attachments(
    a: &Snapshot,
    original: &ov_kdbx::model::Entry,
    b: &Snapshot,
    entry: &ov_kdbx::model::Entry,
) -> bool {
    entry.binaries.len() == original.binaries.len()
        && original.binaries.iter().all(|r| {
            let new = entry
                .binaries
                .iter()
                .find(|x| x.name == r.name)
                .and_then(|x| b.binaries.get(x.index as usize));
            new.is_some_and(|x| Some(&x.data) == a.binaries.get(r.index as usize).map(|x| &x.data))
        })
}

fn compare(a: &Snapshot, b: &Snapshot, username: Option<&str>) -> String {
    let mut changes = vec![];
    if a.header.version != b.header.version {
        changes.push("version");
    }
    if a.header.cipher != b.header.cipher
        || ov_kdbx::vault::kdf_settings(a) != ov_kdbx::vault::kdf_settings(b)
    {
        changes.push("crypto");
    }
    let (Some(parent), Some(group)) = (a.root.groups.first(), b.root.groups.first()) else {
        return "group".into();
    };
    let (Some(original), Some(entry)) = (parent.entries.first(), group.entries.first()) else {
        return "entry".into();
    };
    if a.root.uuid != b.root.uuid
        || group.uuid != parent.uuid
        || group.name != parent.name
        || original.uuid != entry.uuid
        || b.root.groups.len() != a.root.groups.len()
        || group.entries.len() != parent.entries.len()
    {
        changes.push("links");
    }
    let same_fields = original.strings.len() == entry.strings.len()
        && original.strings.iter().all(|s| {
            entry.field(&s.key).is_some_and(|t| {
                t.protected == s.protected
                    && t.value.as_str()
                        == if s.key == "UserName" {
                            username.unwrap_or(s.value.as_str())
                        } else {
                            s.value.as_str()
                        }
            })
        });
    if !same_fields {
        changes.push("fields");
    }
    if entry.history.len() != original.history.len()
        || entry.history.iter().zip(&original.history).any(|(x, y)| {
            x.uuid != y.uuid
                || x.custom_data != y.custom_data
                || x.unknown != y.unknown
                || !same_attachments(a, y, b, x)
                || x.strings.len() != y.strings.len()
                || y.strings.iter().any(|s| x.field(&s.key) != Some(s))
        })
    {
        changes.push("history");
    }
    if original.custom_data != entry.custom_data {
        changes.push("custom");
    }
    if original.unknown != entry.unknown {
        changes.push("xml");
    }
    if !same_attachments(a, original, b, entry) {
        changes.push("attachment");
    }
    if changes.is_empty() {
        "ok".into()
    } else {
        changes.join(",")
    }
}
struct Row {
    version: &'static str,
    composite: bool,
    candidate: &'static str,
    edit: bool,
    result: String,
}
#[derive(Debug)]
struct ProbeExit(ExitStatus);

impl std::fmt::Display for ProbeExit {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self.0.code() {
            Some(code) => write!(f, "exit {code}"),
            None => write!(f, "{}", self.0),
        }
    }
}

impl std::error::Error for ProbeExit {}

fn check_status(status: ExitStatus) -> Result<()> {
    if status.success() {
        Ok(())
    } else {
        Err(ProbeExit(status).into())
    }
}

fn classify(error: &(dyn std::error::Error + 'static)) -> String {
    if let Some(status) = error.downcast_ref::<ProbeExit>() {
        status.to_string()
    } else if let Some(io) = error.downcast_ref::<std::io::Error>() {
        format!("I/O {:?}", io.kind())
    } else if error.is::<keepass::db::DatabaseSaveError>() {
        "save rejected".into()
    } else {
        "read/write rejected".into()
    }
}

fn matrix() -> Result<Vec<Row>> {
    let mut rows = Vec::new();
    for (v, version) in [
        (Version::V3_1, "3.1"),
        (Version::V4_0, "4.0"),
        (Version::V4_1, "4.1"),
    ] {
        for composite in [false, true] {
            let f = Fixture::new(v, composite)?;
            let source_bytes = fs::read(&f.source)?;
            let before = f.read(&f.source)?;
            let item = &before.root.groups[0].entries[0];
            assert_eq!(
                before.header.version.major as u32 * 65536 + before.header.version.minor as u32,
                v.as_u32()
            );
            assert_eq!(
                (
                    item.history.len(),
                    item.unknown.len(),
                    item.binaries.len(),
                    item.custom_data.len()
                ),
                (1, 1, 2, 1)
            );
            let mut candidates = vec!["openvireo", "keepass", "keepassxcr"];
            if !cfg!(test) && std::env::var_os("KEEPASSXC_CLI").is_some() {
                candidates.push("KeePassXC");
            }
            if !cfg!(test) && std::env::var_os("MACPASS_PROBE").is_some() {
                candidates.push("MacPassKit");
            }
            for candidate in candidates {
                let external = matches!(candidate, "KeePassXC" | "MacPassKit");
                for edit in [false, true] {
                    let out = f.dir.path().join(format!("{candidate}-{edit}.kdbx"));
                    let failure = |reason: &str| -> Box<dyn std::error::Error> {
                        format!(
                            "{candidate} input={version} keyfile={composite} edit={edit} {reason}"
                        )
                        .into()
                    };
                    let result = if let Err(error) = f.run(candidate, edit, &out) {
                        let reason = classify(&*error);
                        if external {
                            return Err(failure(&reason));
                        }
                        reason
                    } else {
                        match f.read(&out) {
                            Ok(after) => {
                                if external {
                                    if fs::read(&f.source)? != source_bytes {
                                        return Err(failure("source modified"));
                                    }
                                    if fs::read(&out)? == source_bytes {
                                        return Err(failure("no save"));
                                    }
                                    if after
                                        .root
                                        .groups
                                        .first()
                                        .and_then(|g| g.entries.first())
                                        .is_none_or(|e| {
                                            e.field_text("UserName") != if edit { NEW } else { OLD }
                                        })
                                    {
                                        return Err(failure("username mismatch"));
                                    }
                                    let unchanged = f
                                        .resave(&after, None)
                                        .map_err(|_| failure("unchanged resave failed"))?;
                                    let changed = f
                                        .resave(&after, Some(SECOND_EDIT))
                                        .map_err(|_| failure("edited resave failed"))?;
                                    let saved = &after.header.version;
                                    eprintln!(
                                        "resave {candidate} input={version} saved={}.{} keyfile={composite} edit={edit} unchanged={unchanged} changed={changed}",
                                        saved.major, saved.minor
                                    );
                                    if unchanged != "ok" || changed != "ok" {
                                        return Err("external resave changed fixture data".into());
                                    }
                                }
                                compare(&before, &after, edit.then_some(NEW))
                            }
                            Err(_) if matches!(candidate, "KeePassXC" | "MacPassKit") => {
                                return Err(failure("reopen failed"));
                            }
                            Err(_) => "reopen failed".into(),
                        }
                    };
                    rows.push(Row {
                        version,
                        composite,
                        candidate,
                        edit,
                        result,
                    });
                }
            }
        }
    }
    Ok(rows)
}
fn main() -> Result<()> {
    println!("| KDBX | Key file | Writer | Edit | Differences |\n|---|---|---|---|---|");
    for r in matrix()? {
        println!(
            "| {} | {} | {} | {} | {} |",
            r.version, r.composite, r.candidate, r.edit, r.result
        );
    }
    Ok(())
}

#[test]
fn matrix_includes_composite_keys_and_detects_loss() {
    let results = matrix().unwrap();
    assert_eq!(results.len(), 3 * 2 * 3 * 2);
    for row in results {
        if row.candidate == "openvireo" {
            assert_eq!(
                row.result,
                if row.version == "3.1" {
                    "version"
                } else {
                    "ok"
                }
            );
        }
    }
}

#[test]
fn comparator_rejects_detached_bytes_and_changed_protection() {
    let f = Fixture::new(Version::V4_1, true).unwrap();
    let before = f.read(&f.source).unwrap();
    let mut after = before.clone();
    after.binaries[0].data[0] ^= 1;
    after.root.groups[0].entries[0]
        .strings
        .iter_mut()
        .find(|s| s.key == "otp")
        .unwrap()
        .protected = false;
    let diff = compare(&before, &after, None);
    assert!(diff.contains("attachment") && diff.contains("fields"));
}

#[test]
fn comparator_checks_group_identity_and_archived_metadata() {
    let f = Fixture::new(Version::V4_1, false).unwrap();
    let before = f.read(&f.source).unwrap();
    let mut after = before.clone();
    after.root.uuid = after.root.groups[0].uuid;
    assert_eq!(compare(&before, &after, None), "links");
    for part in ["custom", "xml", "attachment"] {
        let mut after = before.clone();
        let entry = &mut after.root.groups[0].entries[0];
        match part {
            "custom" => entry.history[0].custom_data = entry.custom_data.clone(),
            "xml" => entry.history[0].unknown = entry.unknown.clone(),
            _ => entry.history[0].binaries = entry.binaries.clone(),
        }
        assert_eq!(compare(&before, &after, None), "history", "{part}");
    }
}

#[cfg(target_os = "macos")]
#[test]
fn isolated_probe_cannot_listen_on_loopback() {
    if std::env::var_os("VAULTA_TEST_CHILD").is_some() {
        let error = std::net::TcpListener::bind(("127.0.0.1", 0)).unwrap_err();
        assert_eq!(error.kind(), std::io::ErrorKind::PermissionDenied);
        return;
    }
    let profile = tempfile::tempdir().unwrap();
    let runner = std::env::current_exe().unwrap();
    let mut cmd = isolated::isolated_command(runner.as_os_str(), profile.path());
    assert!(
        cmd.env("VAULTA_TEST_CHILD", "1")
            .args(["--exact", "isolated_probe_cannot_listen_on_loopback"])
            .status()
            .unwrap()
            .success()
    );
}

#[test]
fn resave_uses_the_external_snapshot_and_requires_a_fresh_edit() {
    let f = Fixture::new(Version::V4_1, true).unwrap();
    let path = f.dir.path().join("external.kdbx");
    // The first client may already have stripped a vendor extension.
    let mut first = f.read(&f.source).unwrap();
    first.root.groups[0].entries[0].unknown.clear();
    let bytes = f.encode(first, Some(NEW)).unwrap();
    fs::write(&path, &bytes).unwrap();
    let saved = f.read(&path).unwrap();
    assert_eq!(f.resave(&saved, None).unwrap(), "ok");
    assert_eq!(f.resave(&saved, Some(SECOND_EDIT)).unwrap(), "ok");
    assert_eq!(compare(&saved, &saved, Some(SECOND_EDIT)), "fields");
    assert!(fs::read(path).unwrap() == bytes);
}

#[cfg(unix)]
#[test]
fn probe_has_private_home_config_and_working_directory() {
    let profile = tempfile::tempdir().unwrap();
    let mut cmd = isolated::isolated_command("/bin/sh".as_ref(), profile.path());
    assert!(
        cmd.args([
            "-c",
            r#"
        test "$HOME" = "$1" &&
        test "$CFFIXED_USER_HOME" = "$1" &&
        test "$XDG_CONFIG_HOME" = "$1/.config" &&
        test "$TMPDIR" = "$1" &&
        test "$PWD" -ef "$1"
    "#,
            "probe"
        ])
        .arg(profile.path())
        .status()
        .unwrap()
        .success()
    );
}

#[test]
fn io_error_discloses_only_its_kind() {
    let error = std::io::Error::other("secret");
    assert_eq!(classify(&error), "I/O Other");
}
