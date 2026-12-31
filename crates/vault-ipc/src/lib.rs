//! One request per local connection. A private, rotating key authenticates both
//! endpoints. The desktop still prompts for each disclosure: a same-user
//! process can read this key, and PID alone is never proof of code identity.
use hmac::{Hmac, Mac};
use serde_json::{Value, json};
use sha2::Sha256;
use std::{
    fs::{self, File, OpenOptions},
    io::{self, Read, Write},
    os::fd::AsRawFd,
    os::unix::{
        fs::{DirBuilderExt, FileTypeExt, MetadataExt, OpenOptionsExt, PermissionsExt},
        net::{UnixListener, UnixStream},
    },
    path::{Path, PathBuf},
    sync::{
        Arc,
        atomic::{AtomicBool, AtomicUsize, Ordering},
    },
    thread,
    time::Duration,
};
use zeroize::Zeroizing;

pub const CHROMIUM: &str = "nogghgfkkepcmjpkgckkhjnofnnknmpg";
pub const FIREFOX: &str = "vaulta@vaulta.local";
const MAX: usize = 16 * 1024 * 1024;
const TIMEOUT: Duration = Duration::from_secs(3);
type Key = [u8; 32];

pub fn runtime_dir() -> io::Result<PathBuf> {
    let path = std::env::var_os("VAULTA_RUNTIME_DIR")
        .map(PathBuf::from)
        .or_else(|| std::env::home_dir().map(|home| home.join(".vaulta")))
        .ok_or_else(deny)?;
    if !path.is_absolute() {
        return Err(deny());
    }
    Ok(path)
}

fn deny() -> io::Error {
    io::ErrorKind::PermissionDenied.into()
}
fn check(dir: &Path) -> io::Result<()> {
    let m = dir.symlink_metadata()?;
    if !m.is_dir() || m.uid() != unsafe { libc::geteuid() } || m.mode() & 0o077 != 0 {
        return Err(deny());
    }
    Ok(())
}

fn peer(stream: &UnixStream) -> io::Result<i32> {
    #[cfg(target_os = "macos")]
    unsafe {
        let mut uid = 0;
        let mut gid = 0;
        let mut pid = 0i32;
        let mut size = size_of::<i32>() as libc::socklen_t;
        if libc::getpeereid(stream.as_raw_fd(), &mut uid, &mut gid) == 0
            && uid == libc::geteuid()
            && libc::getsockopt(
                stream.as_raw_fd(),
                libc::SOL_LOCAL,
                libc::LOCAL_PEERPID,
                (&raw mut pid).cast(),
                &mut size,
            ) == 0
            && pid > 0
        {
            return Ok(pid);
        }
    }
    #[cfg(target_os = "linux")]
    unsafe {
        let mut cred: libc::ucred = std::mem::zeroed();
        let mut size = size_of::<libc::ucred>() as libc::socklen_t;
        if libc::getsockopt(
            stream.as_raw_fd(),
            libc::SOL_SOCKET,
            libc::SO_PEERCRED,
            (&raw mut cred).cast(),
            &mut size,
        ) == 0
            && cred.uid == libc::geteuid()
            && cred.pid > 0
        {
            return Ok(cred.pid);
        }
    }
    Err(deny())
}

fn random() -> io::Result<Key> {
    let mut bytes = [0; 32];
    getrandom::fill(&mut bytes).map_err(|_| deny())?;
    Ok(bytes)
}
fn mac(key: &Key, label: &[u8], a: &Key, b: &Key, data: &[u8]) -> Hmac<Sha256> {
    let mut h = Hmac::<Sha256>::new_from_slice(key).expect("fixed key size");
    for part in [label, a, b, data] {
        h.update(part)
    }
    h
}
fn read_key(s: &mut impl Read) -> io::Result<Key> {
    let mut bytes = [0; 32];
    s.read_exact(&mut bytes)?;
    Ok(bytes)
}
fn frame(s: &mut UnixStream) -> io::Result<Zeroizing<Vec<u8>>> {
    let mut prefix = [0; 4];
    s.read_exact(&mut prefix)?;
    let len = u32::from_be_bytes(prefix) as usize;
    if len > MAX {
        return Err(deny());
    }
    let mut buf = Zeroizing::new(vec![0; len]);
    s.read_exact(&mut buf)?;
    Ok(buf)
}
fn write_frame(s: &mut UnixStream, data: &[u8]) -> io::Result<()> {
    if data.len() > MAX {
        return Err(deny());
    }
    s.write_all(&(data.len() as u32).to_be_bytes())?;
    s.write_all(data)
}

pub fn request(req: Value) -> Value {
    runtime_dir()
        .and_then(|dir| call(&dir, req))
        .unwrap_or_else(|_| json!({"ok":false,"error":"unavailable"}))
}
fn call(dir: &Path, req: Value) -> io::Result<Value> {
    check(dir)?;
    let mut file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(dir.join("secret"))?;
    let m = file.metadata()?;
    if !m.is_file()
        || m.len() != 32
        || m.mode() & 0o077 != 0
        || m.uid() != unsafe { libc::geteuid() }
    {
        return Err(deny());
    }
    let key = Zeroizing::new(read_key(&mut file)?);
    let mut s = UnixStream::connect(dir.join("app.sock"))?;
    peer(&s)?;
    s.set_read_timeout(Some(TIMEOUT))?;
    s.set_write_timeout(Some(TIMEOUT))?;
    let a = random()?;
    s.write_all(&a)?;
    let b = read_key(&mut s)?;
    mac(&key, b"server", &a, &b, &[])
        .verify_slice(&read_key(&mut s)?)
        .map_err(|_| deny())?;
    let data = Zeroizing::new(serde_json::to_vec(&req)?);
    // A fast response can close the peer before a later timeout update.
    s.set_read_timeout(Some(Duration::from_secs(65)))?;
    s.write_all(&mac(&key, b"client", &a, &b, &data).finalize().into_bytes())?;
    write_frame(&mut s, &data)?;
    Ok(serde_json::from_slice(&frame(&mut s)?)?)
}

pub struct Reply(Option<UnixStream>);
impl Reply {
    pub fn send(&mut self, value: Value) {
        if let Some(mut s) = self.0.take() {
            let data = Zeroizing::new(value.to_string().into_bytes());
            let _ = write_frame(&mut s, &data);
        }
    }
    pub fn connected(&self) -> bool {
        self.0.as_ref().is_some_and(|s| {
            let mut buf = [0u8];
            // Any more input violates the single-request protocol.
            unsafe {
                libc::recv(
                    s.as_raw_fd(),
                    buf.as_mut_ptr().cast(),
                    1,
                    libc::MSG_PEEK | libc::MSG_DONTWAIT,
                ) < 0
                    && io::Error::last_os_error().kind() == io::ErrorKind::WouldBlock
            }
        })
    }
}
type Handler = dyn Fn(i32, Value, &mut Reply) + Send + Sync;
fn serve(mut s: UnixStream, key: &Key, handler: &Handler) -> io::Result<()> {
    let pid = peer(&s)?;
    s.set_read_timeout(Some(TIMEOUT))?;
    s.set_write_timeout(Some(TIMEOUT))?;
    let a = read_key(&mut s)?;
    let b = random()?;
    s.write_all(&b)?;
    s.write_all(&mac(key, b"server", &a, &b, &[]).finalize().into_bytes())?;
    let tag = read_key(&mut s)?;
    let data = frame(&mut s)?;
    mac(key, b"client", &a, &b, &data)
        .verify_slice(&tag)
        .map_err(|_| deny())?;
    let req = serde_json::from_slice(&data)?;
    s.set_write_timeout(Some(Duration::from_millis(250)))?;
    handler(pid, req, &mut Reply(Some(s)));
    Ok(())
}

pub struct Server {
    stop: Arc<AtomicBool>,
    dir: PathBuf,
    socket_inode: u64,
    secret_inode: u64,
    _lock: File,
}
impl Server {
    pub fn bind(
        dir: &Path,
        handler: impl Fn(i32, Value, &mut Reply) + Send + Sync + 'static,
    ) -> io::Result<Self> {
        if !dir.try_exists()? {
            fs::DirBuilder::new().mode(0o700).create(dir)?
        }
        check(dir)?;
        let lock = OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(false)
            .mode(0o600)
            .custom_flags(libc::O_NOFOLLOW)
            .open(dir.join("server.lock"))?;
        lock.try_lock()?;
        let path = dir.join("app.sock");
        let secret = dir.join("secret");
        if let Ok(m) = path.symlink_metadata() {
            if !m.file_type().is_socket()
                || m.uid() != unsafe { libc::geteuid() }
                || !matches!(UnixStream::connect(&path),Err(e) if e.kind()==io::ErrorKind::ConnectionRefused)
            {
                return Err(deny());
            }
            fs::remove_file(&path)?;
        }
        if let Ok(m) = secret.symlink_metadata() {
            if !m.is_file()
                || m.uid() != unsafe { libc::geteuid() }
                || m.mode() & 0o077 != 0
                || m.len() != 32
            {
                return Err(deny());
            }
            fs::remove_file(&secret)?;
        }
        let listener = UnixListener::bind(&path)?;
        fs::set_permissions(&path, fs::Permissions::from_mode(0o600))?;
        let key = Arc::new(Zeroizing::new(random()?));
        OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&secret)?
            .write_all(key.as_slice())?;
        let stop = Arc::new(AtomicBool::new(false));
        let server = Self {
            stop: stop.clone(),
            dir: dir.into(),
            socket_inode: path.symlink_metadata()?.ino(),
            secret_inode: secret.symlink_metadata()?.ino(),
            _lock: lock,
        };
        let handler = Arc::new(handler);
        thread::Builder::new().spawn(move || {
            let count = Arc::new(AtomicUsize::new(0));
            for stream in listener.incoming() {
                if stop.load(Ordering::Acquire) {
                    break;
                }
                let Ok(s) = stream else { break };
                if count.load(Ordering::Relaxed) >= 8 {
                    continue;
                }
                let (key, handler, count) = (key.clone(), handler.clone(), count.clone());
                count.fetch_add(1, Ordering::Relaxed);
                thread::spawn(move || {
                    let _ = serve(s, &key, handler.as_ref());
                    count.fetch_sub(1, Ordering::Relaxed);
                });
            }
        })?;
        Ok(server)
    }
}
impl Drop for Server {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Release);
        let path = self.dir.join("app.sock");
        if path
            .symlink_metadata()
            .is_ok_and(|m| m.ino() == self.socket_inode)
        {
            let _ = UnixStream::connect(&path);
            let _ = fs::remove_file(path);
        }
        let secret = self.dir.join("secret");
        if secret
            .symlink_metadata()
            .is_ok_and(|m| m.ino() == self.secret_inode)
        {
            let _ = fs::remove_file(secret);
        }
    }
}

#[cfg(test)]
mod tests;
