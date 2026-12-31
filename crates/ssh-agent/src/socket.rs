use super::{Backend, Identity, sign};
use std::{
    fs,
    io::{self, Read, Write},
    os::{
        fd::AsRawFd,
        unix::{
            fs::{FileTypeExt, MetadataExt, PermissionsExt},
            net::{UnixListener, UnixStream},
        },
    },
    path::{Path, PathBuf},
    sync::{
        Arc,
        atomic::{AtomicBool, AtomicUsize, Ordering::SeqCst},
    },
    thread,
    time::{Duration, Instant},
};

const MAX_FRAME: usize = 256 * 1024;
const TTL: Duration = Duration::from_secs(300);
pub struct Agent {
    path: PathBuf,
    inode: u64,
    stop: Arc<AtomicBool>,
    thread: Option<thread::JoinHandle<()>>,
}

impl Drop for Agent {
    fn drop(&mut self) {
        self.stop.store(true, SeqCst);
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
        if fs::symlink_metadata(&self.path).is_ok_and(|m| m.ino() == self.inode) {
            let _ = fs::remove_file(&self.path);
        }
    }
}
impl Agent {
    pub fn bind(path: &Path, backend: impl Backend) -> io::Result<Self> {
        let dir = fs::symlink_metadata(path.parent().ok_or(io::ErrorKind::InvalidInput)?)?;
        // SAFETY: geteuid takes no arguments and has no preconditions.
        let uid = unsafe { libc::geteuid() };
        if !dir.is_dir() || dir.uid() != uid || dir.mode() & 0o077 != 0 {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
        if let Ok(m) = fs::symlink_metadata(path) {
            if !m.file_type().is_socket()
                || m.uid() != uid
                || !matches!(UnixStream::connect(path),Err(e) if e.kind()==io::ErrorKind::ConnectionRefused)
            {
                return Err(io::ErrorKind::AddrInUse.into());
            }
            fs::remove_file(path)?;
        }
        let listener = UnixListener::bind(path)?;
        fs::set_permissions(path, fs::Permissions::from_mode(0o600))?;
        let inode = fs::symlink_metadata(path)?.ino();
        listener.set_nonblocking(true)?;
        let stop = Arc::new(AtomicBool::new(false));
        let stopped = stop.clone();
        let backend = Arc::new(backend);
        let thread = thread::Builder::new().spawn(move || {
            let count = Arc::new(AtomicUsize::new(0));
            while !stopped.load(SeqCst) {
                match listener.accept() {
                    Ok((socket, _)) if count.load(SeqCst) < 16 => {
                        let Some(pid) = peer(&socket, uid) else {
                            continue;
                        };
                        let backend = backend.clone();
                        let stopped = stopped.clone();
                        let active = count.clone();
                        count.fetch_add(1, SeqCst);
                        if thread::Builder::new()
                            .spawn(move || {
                                let _ = serve(socket, pid, &*backend, &stopped);
                                active.fetch_sub(1, SeqCst);
                            })
                            .is_err()
                        {
                            count.fetch_sub(1, SeqCst);
                        }
                    }
                    Ok(_) => (),
                    Err(_) => thread::sleep(Duration::from_millis(15)),
                }
            }
        })?;
        Ok(Self {
            path: path.into(),
            inode,
            thread: Some(thread),
            stop,
        })
    }
}
#[cfg(target_os = "macos")]
fn peer(socket: &UnixStream, uid: u32) -> Option<i32> {
    let (mut user, mut group, mut pid) = (0u32, 0u32, 0i32);
    let mut len = size_of_val(&pid) as libc::socklen_t;
    let fd = socket.as_raw_fd();
    // SAFETY: socket owns fd during both queries and output sizes match the Darwin ABI.
    unsafe {
        if libc::getpeereid(fd, &mut user, &mut group) != 0
            || user != uid
            || libc::getsockopt(
                fd,
                libc::SOL_LOCAL,
                libc::LOCAL_PEERPID,
                (&raw mut pid).cast(),
                &mut len,
            ) != 0
        {
            return None;
        }
    }
    (pid > 0).then_some(pid)
}
#[cfg(target_os = "linux")]
fn peer(socket: &UnixStream, uid: u32) -> Option<i32> {
    let mut credentials = libc::ucred {
        pid: 0,
        uid: 0,
        gid: 0,
    };
    let mut len = size_of_val(&credentials) as libc::socklen_t;
    // SAFETY: fd is live and len matches the allocated ucred.
    let rc = unsafe {
        libc::getsockopt(
            socket.as_raw_fd(),
            libc::SOL_SOCKET,
            libc::SO_PEERCRED,
            (&raw mut credentials).cast(),
            &mut len,
        )
    };
    (rc == 0 && credentials.uid == uid && credentials.pid > 0).then_some(credentials.pid)
}

fn string(out: &mut Vec<u8>, bytes: &[u8]) {
    out.extend((bytes.len() as u32).to_be_bytes());
    out.extend(bytes);
}
fn take(input: &mut &[u8]) -> Option<Vec<u8>> {
    let n = u32::from_be_bytes(input.split_off(..4)?.try_into().ok()?) as usize;
    Some(input.split_off(..n)?.to_vec())
}

fn identities(backend: &impl Backend) -> Vec<Identity> {
    let mut ids = Vec::new();
    for session in backend.sessions() {
        for mut entry in backend.entries(&session.0, session.1) {
            if let Some((id, _)) = Identity::parse(&session, &mut entry) {
                ids.push(id)
            }
        }
    }
    ids
}
struct Grant(Identity, Instant, u64);
impl Grant {
    fn valid(&self, id: &Identity, revision: u64) -> bool {
        self.2 == revision && self.0 == *id && self.1.elapsed() < TTL
    }
}
fn request(
    mut input: &[u8],
    pid: i32,
    backend: &impl Backend,
    grant: &mut Option<Grant>,
    revision: u64,
    stop: &AtomicBool,
) -> Option<(Vec<Identity>, Vec<u8>)> {
    match input.split_off_first()? {
        11 if input.is_empty() => {
            let ids = identities(backend);
            let mut out = vec![12];
            out.extend((ids.len() as u32).to_be_bytes());
            for id in &ids {
                string(&mut out, &id.blob);
                string(&mut out, b"Vaulta");
                if out.len() > MAX_FRAME {
                    return None;
                }
            }
            Some((ids, out))
        }
        13 => {
            let blob = take(&mut input)?;
            let data = take(&mut input)?;
            let flags = u32::from_be_bytes(input.try_into().ok()?);
            // Keep only public metadata while the user decides. Never resume under a new generation.
            let id = identities(backend).into_iter().find(|id| id.blob == blob)?;
            let reused = grant.as_ref().is_some_and(|g| g.valid(&id, revision));
            if !reused {
                match backend.approve(pid, &id.fingerprint, &id.title, &id.session, revision) {
                    1 => (),
                    2 => *grant = Some(Grant(id.clone(), Instant::now(), revision)),
                    _ => return None,
                }
            }
            if stop.load(SeqCst) || backend.revision() != revision {
                return None;
            }
            let mut signature = None;
            for mut entry in backend.entries(&id.session.0, id.session.1) {
                if let Some((current, key)) = Identity::parse(&id.session, &mut entry)
                    && current == id
                {
                    // Parsing the key can outlive the session. Serialize signing
                    // itself with revocation, then check again at socket delivery.
                    backend.deliver(std::slice::from_ref(&id.session), || {
                        if !stop.load(SeqCst)
                            && backend.revision() == revision
                            && id.active()
                            && (!reused || grant.as_ref().is_some_and(|g| g.valid(&id, revision)))
                        {
                            signature = sign(&key, &data, flags);
                        }
                    });
                    break;
                }
            }
            let signature = signature?;
            let mut sig = Vec::new();
            string(&mut sig, signature.algorithm().as_str().as_bytes());
            string(&mut sig, signature.as_bytes());
            let mut out = vec![14];
            string(&mut out, &sig);
            Some((vec![id], out))
        }
        _ => None,
    }
}
fn serve(
    mut socket: UnixStream,
    pid: i32,
    backend: &impl Backend,
    stop: &AtomicBool,
) -> io::Result<()> {
    socket.set_nonblocking(false)?;
    socket.set_write_timeout(Some(Duration::from_millis(200)))?;
    socket.set_read_timeout(Some(Duration::from_secs(60)))?;
    let mut grant = None;
    while !stop.load(SeqCst) {
        let mut prefix = [0; 4];
        socket.read_exact(&mut prefix)?;
        let len = u32::from_be_bytes(prefix) as usize;
        if !(1..=MAX_FRAME).contains(&len) {
            break;
        }
        let mut bytes = vec![0; len];
        socket.read_exact(&mut bytes)?;
        if stop.load(SeqCst) {
            break;
        }
        let revision = backend.revision();
        if let Some((ids, out)) = request(&bytes, pid, backend, &mut grant, revision, stop) {
            let sessions = ids.iter().map(|id| id.session.clone()).collect::<Vec<_>>();
            let mut frame = Vec::new();
            string(&mut frame, &out);
            let mut result = None;
            backend.deliver(&sessions, || {
                if !stop.load(SeqCst)
                    && backend.revision() == revision
                    && ids.iter().all(Identity::active)
                {
                    result = Some(socket.write_all(&frame));
                }
            });
            if let Some(written) = result {
                written?;
                continue;
            }
        }
        socket.write_all(&[0, 0, 0, 1, 5])?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{Value, json};
    use ssh_key::PublicKey;
    struct Scope {
        approvals: AtomicUsize,
        generation: u64,
        revision: u64,
        locked: bool,
        key: Value,
        fields: Value,
    }
    impl Backend for Scope {
        fn revision(&self) -> u64 {
            self.revision
        }
        fn sessions(&self) -> Vec<(String, u64)> {
            vec![("vault".into(), self.generation)]
        }
        fn entries(&self, _: &str, _: u64) -> Vec<Value> {
            vec![
                json!({"id":"entry","kind":"ssh","title":"fixture","password":self.key["privateKey"],"fields":self.fields}),
            ]
        }
        fn approve(&self, _: i32, _: &str, _: &str, session: &(String, u64), revision: u64) -> u32 {
            assert_eq!(session, &self.sessions()[0]);
            assert_eq!(revision, self.revision());
            self.approvals.fetch_add(1, SeqCst);
            2
        }
        fn deliver(&self, _: &[(String, u64)], send: impl FnOnce()) {
            if !self.locked {
                send()
            }
        }
    }
    #[test]
    fn approval_scope() {
        let mut backend = Scope {
            approvals: AtomicUsize::new(0),
            generation: 1,
            revision: 0,
            locked: false,
            key: crate::dispatch(&json!({"op":"sshGenerate","algorithm":"ed25519"}), None).unwrap(),
            fields: json!([{"name":"Vaulta.agent","value":"true"}]),
        };
        let mut packet = vec![13];
        let public = PublicKey::from_openssh(backend.key["publicKey"].as_str().unwrap()).unwrap();
        string(&mut packet, &public.to_bytes().unwrap());
        string(&mut packet, b"payload");
        packet.extend(0u32.to_be_bytes());
        let mut grant = None;
        let stopped = AtomicBool::new(false);
        let check = |backend: &Scope, grant: &mut Option<Grant>, count| {
            assert!(request(&packet, 1, backend, grant, backend.revision(), &stopped).is_some());
            assert_eq!(backend.approvals.load(SeqCst), count);
        };
        check(&backend, &mut grant, 1);
        check(&backend, &mut grant, 1);
        check(&backend, &mut None, 2);
        grant.as_mut().unwrap().1 -= TTL;
        check(&backend, &mut grant, 3);
        backend.generation += 1;
        check(&backend, &mut grant, 4);
        backend.revision += 1;
        check(&backend, &mut grant, 5);
        backend.locked = true;
        assert!(
            request(
                &packet,
                1,
                &backend,
                &mut grant,
                backend.revision(),
                &stopped
            )
            .is_none()
        );
        backend.locked = false;
        backend.fields = json!([]);
        assert!(
            request(
                &packet,
                1,
                &backend,
                &mut grant,
                backend.revision(),
                &stopped
            )
            .is_none()
        );
        backend.fields =
            json!([{"name":"Vaulta.agent","value":"true"},{"name":"Vaulta.agent","value":"false"}]);
        assert!(
            request(
                &packet,
                1,
                &backend,
                &mut grant,
                backend.revision(),
                &stopped
            )
            .is_none()
        );
    }
}
