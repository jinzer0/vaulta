use super::*;
use std::{
    fs,
    io::{ErrorKind, Read},
    os::unix::{fs::PermissionsExt, net::UnixStream},
    path::Path,
    process::{Child, Command, ExitStatus, Stdio},
    sync::atomic::AtomicUsize,
    thread,
    time::Instant,
};

#[test]
fn strict_origin() {
    assert_eq!(
        origin("https://EXAMPLE.org/login"),
        Some("https://example.org".into())
    );
    for url in [
        "http://example.org/",
        "https://example.org@evil.org",
        "data://example.org",
        "not a url",
        "https:example.org",
        "https://exam\nple.org",
        r"https://example.org\login",
    ] {
        assert_eq!(origin(url), None);
    }
}
#[test]
fn ffi_revocation() {
    let dir = tempfile::tempdir().unwrap();
    let service = VaultService::new();
    let call = |r: Value| serde_json::from_str::<Value>(&service.execute(r.to_string())).unwrap();
    let mut handle =
        call(json!({"op":"create","path":dir.path().join("sample.kdbx"),"password":"synthetic"}));
    assert_eq!(handle["ok"], true);
    handle["op"] = json!("lockAll");
    assert_eq!(call(handle.clone())["ok"], true);
    handle["op"] = json!("search");
    assert_eq!(call(handle)["ok"], false);
}

#[test]
fn expiration_cancels_pending_consent() {
    let temp = tempfile::tempdir().unwrap();
    let app = VaultService::new();
    let handle=app.broker.engine.execute(json!({"op":"create","path":temp.path().join("short.kdbx"),"password":"synthetic","timeout":1}));
    assert_eq!(handle["ok"], true);
    std::thread::scope(|scope| {
        let response = scope.spawn(|| {
            let revision = app.broker.revision();
            app.broker
                .ask(1, "fixture".into(), false, ApprovalScope::Any, |_| {
                    app.broker.revision() == revision
                })
        });
        let start = std::time::Instant::now();
        while app.pending_approval().is_empty() {
            assert!(start.elapsed() < Duration::from_secs(2));
            std::thread::sleep(Duration::from_millis(5));
        }
        std::thread::sleep(Duration::from_millis(1100));
        let cancelled = app.pending_approval().is_empty();
        app.revoke_all();
        assert_eq!(response.join().unwrap(), 0);
        assert!(cancelled);
    });
}

#[test]
fn pairing_consent_requires_the_original_vault_to_be_the_only_session() {
    let temp = tempfile::tempdir().unwrap();
    let app = VaultService::new();
    let open = |name| {
        let result = app
            .broker
            .engine
            .execute(json!({"op":"create","path":temp.path().join(name),"password":"synthetic"}));
        assert_eq!(result["ok"], true);
    };

    open("first.kdbx");
    let original = app.broker.engine.sessions().pop().unwrap();
    let deliver = || {
        app.broker
            .engine
            .deliver_only(&original.0, original.1, || ())
    };
    assert_eq!(deliver(), Ok(()));
    open("second.kdbx");
    assert_eq!(deliver(), Err("denied"));

    thread::scope(|scope| {
        let decision = scope.spawn(|| {
            app.broker.ask(
                1,
                "Pair fixture".into(),
                false,
                ApprovalScope::OnlySession(&original),
                |_| true,
            )
        });
        let prompted = wait_for("pairing consent to return", || {
            if app.pending_approval().is_empty() {
                decision.is_finished().then_some(false)
            } else {
                Some(true)
            }
        });
        if prompted {
            app.revoke_all();
        }
        assert_eq!(decision.join().unwrap(), 0);
        assert!(!prompted);
    });
    let locked = app.broker.engine.execute(json!({
        "op":"lock","vault":original.0,"generation":original.1
    }));
    assert_eq!(locked["ok"], true);
    assert_eq!(deliver(), Err("locked"));
}

#[test]
fn disconnected_request_releases_approval() {
    let temp = tempfile::tempdir().unwrap();
    let app = VaultService::new();
    let opened = app.broker.engine.execute(json!({
        "op":"create","path":temp.path().join("fixture.kdbx"),"password":"synthetic"
    }));
    assert_eq!(opened["ok"], true);
    let session = app.broker.engine.sessions().pop().unwrap();

    let request = || {
        let (client, connection) = UnixStream::pair().unwrap();
        connection.set_nonblocking(true).unwrap();
        let broker = app.broker.clone();
        let revision = broker.revision();
        let session = session.clone();
        let (decision, response) = mpsc::channel();
        let worker = thread::spawn(move || {
            let result = broker.ask(
                1,
                "Pair synthetic browser client".into(),
                false,
                ApprovalScope::OnlySession(&session),
                |_| {
                    let mut connection = &connection;
                    broker.revision() == revision
                        && matches!(connection.read(&mut [0]), Err(e) if e.kind() == ErrorKind::WouldBlock)
                },
            );
            let _ = decision.send(result);
        });
        let id = wait_for("browser pairing approval", || {
            let pending = app.pending_approval();
            if pending.is_empty() {
                assert!(!worker.is_finished(), "request returned before prompting");
                return None;
            }
            let pending: Value = serde_json::from_str(&pending).unwrap();
            Some(pending["id"].as_str().unwrap().to_owned())
        });
        (client, id, response)
    };

    let timeout = Duration::from_secs(3);
    let (disconnected, cancelled_id, response) = request();
    drop(disconnected);
    assert_eq!(
        response
            .recv_timeout(timeout)
            .expect("disconnected request remained pending"),
        0
    );
    assert!(app.pending_approval().is_empty());

    let (_connected, fresh_id, response) = request();
    assert_ne!(fresh_id, cancelled_id);
    app.resolve_approval(fresh_id, 1);
    assert_eq!(response.recv_timeout(timeout).unwrap(), 1);
}

#[test]
fn revoked_grants_do_not_survive_a_live_session() {
    use ssh_agent::Backend as _;
    let app = VaultService::new();
    let backend = Backend(app.broker.clone());
    let revision = backend.revision();
    app.revoke_all();
    assert_ne!(revision, backend.revision());
    let revision = backend.revision();
    app.execute(json!({"op":"lockAll"}).to_string());
    assert_ne!(revision, backend.revision());
}

#[test]
fn stale_ssh_request_cannot_open_an_approval_prompt() {
    use ssh_agent::Backend as _;
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("fixture.kdbx");
    let app = VaultService::new();
    let call = |request: Value| {
        let reply = serde_json::from_str::<Value>(&app.execute(request.to_string())).unwrap();
        assert_eq!(reply["ok"], true);
        reply
    };
    let opened = call(json!({"op":"create","path":path,"password":"synthetic"}));
    let session = (
        opened["vault"].as_str().unwrap().to_owned(),
        opened["generation"].as_u64().unwrap(),
    );
    let backend = Backend(app.broker.clone());
    let assert_rejected = |revision| {
        thread::scope(|scope| {
            let result =
                scope.spawn(|| backend.approve(1, "fixture", "Synthetic", &session, revision));
            let prompted = wait_for("stale approval to return", || {
                if !app.pending_approval().is_empty() {
                    Some(true)
                } else {
                    result.is_finished().then_some(false)
                }
            });
            if prompted {
                app.revoke_all();
            }
            assert_eq!(result.join().unwrap(), 0);
            assert!(!prompted);
        });
    };

    let revision = backend.revision();
    app.revoke_all();
    assert_rejected(revision);

    call(json!({"op":"lockAll"}));
    let reopened = call(json!({"op":"unlock","path":path,"password":"synthetic"}));
    assert_ne!(reopened["generation"], opened["generation"]);
    assert_rejected(backend.revision());
}

const SSH_TEST_TIMEOUT: Duration = Duration::from_secs(20);

struct PauseFirstSignatureDelivery {
    backend: Backend,
    deliveries: AtomicUsize,
    reached_delivery: mpsc::Sender<()>,
    release_delivery: Mutex<mpsc::Receiver<()>>,
}

impl ssh_agent::Backend for PauseFirstSignatureDelivery {
    fn sessions(&self) -> Vec<Session> {
        self.backend.sessions()
    }

    fn entries(&self, vault: &str, generation: u64) -> Vec<Value> {
        self.backend.entries(vault, generation)
    }

    fn revision(&self) -> u64 {
        self.backend.revision()
    }

    fn approve(
        &self,
        pid: i32,
        fingerprint: &str,
        title: &str,
        session: &Session,
        revision: u64,
    ) -> u32 {
        self.backend
            .approve(pid, fingerprint, title, session, revision)
    }

    fn deliver(&self, sessions: &[Session], send: impl FnOnce()) {
        // The first ssh-add -T request calls deliver to sign, then again to
        // send the completed response. Pause before taking the backend guard.
        if self.deliveries.fetch_add(1, SeqCst) == 1 {
            self.reached_delivery.send(()).unwrap();
            self.release_delivery
                .lock()
                .unwrap()
                .recv_timeout(SSH_TEST_TIMEOUT)
                .expect("test did not release the signed response");
        }
        self.backend.deliver(sessions, send);
    }
}

struct SshAdd(Child);

impl Drop for SshAdd {
    fn drop(&mut self) {
        if !matches!(self.0.try_wait(), Ok(Some(_))) {
            let _ = self.0.kill();
            let _ = self.0.wait();
        }
    }
}

impl SshAdd {
    fn stderr(&mut self) -> String {
        let mut stderr = String::new();
        self.0
            .stderr
            .take()
            .unwrap()
            .read_to_string(&mut stderr)
            .unwrap();
        stderr
    }
}

fn wait_for<T>(description: &str, mut poll: impl FnMut() -> Option<T>) -> T {
    let deadline = Instant::now() + SSH_TEST_TIMEOUT;
    loop {
        if let Some(value) = poll() {
            return value;
        }
        assert!(
            Instant::now() < deadline,
            "timed out waiting for {description}"
        );
        thread::sleep(Duration::from_millis(10));
    }
}

fn ssh_add_test(
    dir: &Path,
    app: &VaultService,
    fingerprint: &str,
    before_reply: impl FnOnce(),
) -> (ExitStatus, String) {
    let mut child = SshAdd(
        Command::new("/usr/bin/ssh-add")
            .args(["-T", "signer.pub"])
            .current_dir(dir)
            .env_clear()
            .env("HOME", dir)
            .env("LC_ALL", "C")
            .env("SSH_AUTH_SOCK", dir.join("agent.sock"))
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn()
            .expect("start ssh-add -T"),
    );
    let pending = wait_for("SSH signing approval", || {
        let pending = app.pending_approval();
        if pending.is_empty() {
            assert!(
                child.0.try_wait().unwrap().is_none(),
                "ssh-add exited before requesting approval: {}",
                child.stderr()
            );
            return None;
        }
        Some(serde_json::from_str::<Value>(&pending).unwrap())
    });
    assert_eq!(pending["ssh"], true);
    assert!(pending["summary"].as_str().unwrap().contains(fingerprint));
    app.resolve_approval(pending["id"].as_str().unwrap().to_owned(), 1);
    before_reply();

    let status = wait_for("ssh-add -T to exit", || child.0.try_wait().unwrap());
    (status, child.stderr())
}

#[test]
fn signed_ssh_response_is_refused_after_lock_and_reopen() {
    let temp = tempfile::Builder::new()
        .permissions(fs::Permissions::from_mode(0o700))
        .tempdir_in("/tmp")
        .unwrap();
    let dir = temp.path();
    let app = VaultService::new();
    let call = |request: Value| {
        let response = serde_json::from_str::<Value>(&app.execute(request.to_string())).unwrap();
        assert_eq!(
            response["ok"], true,
            "vault operation {} failed",
            request["op"]
        );
        response
    };
    let path = dir.join("fixture.kdbx");
    let session = call(json!({"op":"create","path":path,"password":"synthetic"}));
    let key = call(json!({"op":"sshGenerate","algorithm":"ed25519",
        "vault":session["vault"],"generation":session["generation"]}));
    call(
        json!({"op":"upsert","vault":session["vault"],"generation":session["generation"],
        "entry":{"kind":"ssh","title":"Synthetic signer","password":key["privateKey"],
            "fields":[{"name":"Vaulta.agent","value":"true","protected":true,"kind":"concealed"}]}}),
    );
    fs::write(dir.join("signer.pub"), key["publicKey"].as_str().unwrap()).unwrap();
    let fingerprint = key["fingerprint"].as_str().unwrap();

    let (reached_delivery, at_delivery) = mpsc::channel();
    let (release, release_delivery) = mpsc::channel();
    let _agent = ssh_agent::Agent::bind(
        &dir.join("agent.sock"),
        PauseFirstSignatureDelivery {
            backend: Backend(app.broker.clone()),
            deliveries: AtomicUsize::new(0),
            reached_delivery,
            release_delivery: Mutex::new(release_delivery),
        },
    )
    .expect("bind isolated SSH agent socket");

    let (status, stderr) = ssh_add_test(dir, &app, fingerprint, || {
        at_delivery
            .recv_timeout(SSH_TEST_TIMEOUT)
            .expect("signature did not reach final delivery");
        call(json!({"op":"lockAll"}));
        let reopened = call(json!({"op":"unlock","path":path,"password":"synthetic"}));
        assert_ne!(reopened["generation"], session["generation"]);
        release.send(()).unwrap();
    });
    assert_eq!(status.code(), Some(1), "ssh-add -T: {stderr}");
    assert!(
        stderr.contains("agent refused operation"),
        "ssh-add -T: {stderr}"
    );

    let (status, stderr) = ssh_add_test(dir, &app, fingerprint, || {});
    assert!(status.success(), "fresh ssh-add -T: {status}: {stderr}");
}
