//! The production VaultService owns both sockets. Only its consent UI is
//! replaced here. Git and OpenSSH get the public key and agent socket only.
use serde_json::{Value, json};
use std::{
    env, fs,
    io::Write,
    process::{Command, Output, Stdio},
    thread,
    time::{Duration, Instant},
};
use vault_ffi::VaultService;

const CLI: &str = env!("CARGO_BIN_EXE_vaulta");
// The loopback fixture reserves this status for confirmed authentication denial.
const REMOTE_AUTH_DENIED: i32 = 10;
const COMMIT: &[&str] = &[
    "-c",
    "user.name=fixture",
    "-c",
    "user.email=fixture@test",
    "-c",
    "gpg.format=ssh",
    "-c",
    "user.signingkey=key.pub",
    "commit",
    "--allow-empty",
    "-S",
    "-m",
    "synthetic",
];

#[test]
fn vault_signing_and_lock() {
    if isolated("vault_signing_and_lock", false) {
        return;
    }
    let host = Host::new();
    let listed = host.run("ssh-add", &["-L"], Approval::None, true);
    // Only the key should match. The agent intentionally hides the original
    // key comment and the vault title from unauthenticated enumeration.
    let public = host.public.rsplit_once(' ').unwrap().0;
    assert_eq!(
        String::from_utf8(listed.stdout).unwrap().trim(),
        format!("{public} Vaulta")
    );
    // This operation reaches a real SSH signing prompt, then loses the
    // session. Neither an unsigned commit nor a signature may escape.
    host.run("git", COMMIT, Approval::Lock, false);
    host.run(
        "git",
        &["rev-parse", "--verify", "HEAD"],
        Approval::None,
        false,
    );
    host.run("ssh-add", &["-L"], Approval::None, false);
    host.run("ssh-add", &["-T", "key.pub"], Approval::None, false);
    assert_eq!(host.cli(&["status"])["locked"], true);
    host.reopen();
    host.run(
        "git",
        &["rev-parse", "--verify", "HEAD"],
        Approval::None,
        false,
    );
    host.sign_and_verify();
}

#[test]
#[ignore = "set VAULTA_TEST_PYTHON to an absolute Python executable with asyncssh installed"]
fn vault_git_remote() {
    if isolated("vault_git_remote", true) {
        return;
    }
    eprintln!("Vaulta Git fixture phase: setup");
    let host = Host::new();
    let python = env::var("VAULTA_TEST_PYTHON").unwrap();
    fs::write("remote.py", include_str!("../../ssh-agent/tests/remote.py")).unwrap();
    fs::write("authorized", format!("{}\n", host.public)).unwrap();
    eprintln!("Vaulta Git fixture phase: commit signing");
    host.sign_and_verify();
    let remote = |decision, success| host.run(&python, &["remote.py"], decision, success);
    eprintln!("Vaulta Git fixture phase: read HEAD");
    let head = host.run("git", &["rev-parse", "HEAD"], Approval::None, true);
    eprintln!("Vaulta Git fixture phase: approved remote");
    let refs = remote(Approval::Sign, true);
    assert_eq!(
        refs.stdout.split(|c| *c == b'\t').next(),
        head.stdout.split(|c| *c == b'\n').next()
    );
    eprintln!("Vaulta Git fixture phase: lock during approval");
    assert_remote_denied(remote(Approval::Lock, false));
    eprintln!("Vaulta Git fixture phase: locked remote");
    assert_remote_denied(remote(Approval::None, false));
    eprintln!("Vaulta Git fixture phase: reopen vault");
    host.reopen();
    eprintln!("Vaulta Git fixture phase: reopened remote");
    assert_eq!(remote(Approval::Sign, true).stdout, refs.stdout);
}

#[test]
#[ignore = "set VAULTA_TEST_PYTHON to an absolute Python executable with asyncssh installed"]
fn vault_certificate_after_reopen() {
    if isolated("vault_certificate_after_reopen", true) {
        return;
    }
    eprintln!("Vaulta Git fixture phase: setup");
    let host = Host::new();
    let python = env::var("VAULTA_TEST_PYTHON").unwrap();
    eprintln!("Vaulta Git fixture phase: commit signing");
    host.sign_and_verify();
    eprintln!("Vaulta Git fixture phase: certificate authority");
    fs::write("remote.py", include_str!("../../ssh-agent/tests/remote.py")).unwrap();
    host.run(
        "ssh-keygen",
        &["-q", "-t", "ed25519", "-N", "", "-f", "ca"],
        Approval::None,
        true,
    );
    fs::write(
        "authorized",
        format!("cert-authority {}", fs::read_to_string("ca.pub").unwrap()),
    )
    .unwrap();

    // The same key under a different, expired certificate must not silently
    // fall back to an uncertified identity or to the previous certificate.
    for (validity, active) in [("-1h:+1h", true), ("-2h:-1h", false)] {
        let state = if active { "valid" } else { "expired" };
        eprintln!("Vaulta Git fixture phase: {state} certificate import");
        let imported = host.attach_certificate(validity);
        eprintln!("Vaulta Git fixture phase: {state} certificate reopen");
        host.cli(&["lock"]);
        let fields = host.reopen();
        eprintln!("Vaulta Git fixture phase: {state} certificate metadata");
        for key in ["certificate", "validAfter", "validBefore"] {
            let name = format!("Vaulta.{key}");
            assert!(fields.iter().any(|f| f["name"] == name
                && f["protected"] == true
                && f["value"] == imported[key]));
        }
        let seconds = |name: &str| imported[name].as_str().unwrap().parse::<u64>().unwrap();
        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_secs();
        assert!(seconds("validAfter") < now);
        assert_eq!(now < seconds("validBefore"), active);
        eprintln!("Vaulta Git fixture phase: {state} certificate list");
        let listed = host.run("ssh-add", &["-L"], Approval::None, active);
        if active {
            assert!(
                listed
                    .stdout
                    .starts_with(b"ssh-ed25519-cert-v01@openssh.com ")
            );
        } else {
            let empty = b"The agent has no identities.\n";
            assert_eq!(listed.status.code(), Some(1));
            assert!(listed.stdout == empty || listed.stderr == empty);
        }
        let decision = if active {
            Approval::Sign
        } else {
            Approval::None
        };
        eprintln!("Vaulta Git fixture phase: {state} certificate remote");
        let refs = host.run(&python, &["remote.py"], decision, active);
        if active {
            assert!(refs.stdout.ends_with(b"\tHEAD\n"));
        } else {
            assert_remote_denied(refs);
        }
    }
}

fn assert_remote_denied(output: Output) {
    assert_eq!(output.status.code(), Some(REMOTE_AUTH_DENIED));
    assert!(output.stdout.is_empty());
}

// Re-exec rather than changing the test runner's environment. Never inherit
// an agent, signing key, Git config, real HOME, or browser/CLI runtime.
fn isolated(name: &str, ignored: bool) -> bool {
    if env::var("VAULTA_SSH_TEST").as_deref() == Ok(name) {
        let root = env::current_dir().unwrap();
        assert_eq!(env::var_os("HOME").unwrap(), root);
        assert_eq!(env::var_os("VAULTA_RUNTIME_DIR").unwrap(), root.join("ipc"));
        assert_eq!(
            env::var_os("SSH_AUTH_SOCK").unwrap(),
            root.join("ipc/agent.sock")
        );
        assert!(root.read_dir().unwrap().next().is_none());
        return false;
    }
    let temp = tempfile::tempdir_in("/tmp").unwrap();
    let root = temp.path().canonicalize().unwrap();
    let mut child = Command::new(env::current_exe().unwrap());
    child
        .args(["--exact", name, "--nocapture"])
        .current_dir(&root)
        .env_clear()
        .env("VAULTA_SSH_TEST", name)
        .env("VAULTA_RUNTIME_DIR", root.join("ipc"))
        .env("SSH_AUTH_SOCK", root.join("ipc/agent.sock"))
        .env("HOME", &root)
        .env("PATH", "/usr/bin:/bin")
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .env("GIT_CONFIG_GLOBAL", "/dev/null");
    if ignored {
        let python = env::var("VAULTA_TEST_PYTHON").unwrap();
        assert!(std::path::Path::new(&python).is_absolute());
        child.arg("--ignored").env("VAULTA_TEST_PYTHON", python);
    }
    // Keep the child runner's report inside the parent test's failure output.
    // Writing it directly would interleave two libtest reports.
    let output = child.output().unwrap();
    assert!(
        output.status.success(),
        "isolated SSH test failed ({}):\n    stdout:\n        {}\n    stderr:\n        {}",
        output.status,
        String::from_utf8_lossy(&output.stdout).replace('\n', "\n        "),
        String::from_utf8_lossy(&output.stderr).replace('\n', "\n        ")
    );
    true
}

#[derive(Clone, Copy, PartialEq)]
enum Approval {
    None,
    Cli,
    Sign,
    Lock,
}

struct Host {
    service: std::sync::Arc<VaultService>,
    public: String,
    fingerprint: String,
    entry: Value,
    cancelled: std::cell::RefCell<Option<String>>,
}
impl Host {
    fn new() -> Self {
        let mut host = Self {
            service: VaultService::new(),
            public: String::new(),
            fingerprint: String::new(),
            entry: Value::Null,
            cancelled: Default::default(),
        };
        let started: Value = serde_json::from_str(&host.service.start_connectors()).unwrap();
        assert_eq!(started, json!({"ssh":true,"ipc":true}));
        let session = host.cli(&["create", "test.kdbx", "--password-stdin"]);
        host.run(
            "ssh-keygen",
            &[
                "-q", "-t", "ed25519", "-N", "", "-C", "fixture", "-f", "key",
            ],
            Approval::None,
            true,
        );
        let private = zeroize::Zeroizing::new(fs::read_to_string("key").unwrap());
        fs::remove_file("key").unwrap();
        let key = host.desktop(
            json!({"op":"sshImport","privateKey":private.as_str()}),
            &session,
        );
        host.public = key["publicKey"].as_str().unwrap().to_owned();
        host.fingerprint = key["fingerprint"].as_str().unwrap().to_owned();
        assert_eq!(host.public, fs::read_to_string("key.pub").unwrap().trim());
        let fingerprint = host.run("ssh-keygen", &["-lf", "key.pub"], Approval::None, true);
        assert!(
            String::from_utf8(fingerprint.stdout)
                .unwrap()
                .contains(&host.fingerprint)
        );
        let saved = host.desktop(json!({"op":"upsert","entry":{
            "kind":"ssh","title":"Sole test signer","password":key["privateKey"],
            "fields":[
                {"name":"Vaulta.agent","value":"true","protected":true,"kind":"concealed"},
                {"name":"Vaulta.public","value":host.public,"protected":true,"kind":"concealed"},
                {"name":"Vaulta.fingerprint","value":host.fingerprint,"protected":true,"kind":"concealed"}
            ]
        }}), &session);
        host.entry = saved["id"].clone();
        let denied = host.run(
            CLI,
            &["get", host.entry.as_str().unwrap(), "--fields", "password"],
            Approval::Cli,
            false,
        );
        assert_eq!(denied.status.code(), Some(4));
        assert!(denied.stdout.is_empty());
        host.cli(&["lock"]);
        host.reopen();
        host.run("git", &["init", "-q"], Approval::None, true);
        fs::write("allowed", format!("fixture@test {}\n", host.public)).unwrap();
        host
    }

    fn desktop(&self, mut request: Value, session: &Value) -> Value {
        request["vault"] = session["vault"].clone();
        request["generation"] = session["generation"].clone();
        let reply: Value =
            serde_json::from_str(&self.service.execute(request.to_string())).unwrap();
        assert_eq!(reply["ok"], true);
        reply
    }

    fn attach_certificate(&self, validity: &str) -> Value {
        self.run(
            "ssh-keygen",
            &[
                "-q", "-s", "ca", "-I", "fixture", "-n", "fixture", "-V", validity, "key.pub",
            ],
            Approval::None,
            true,
        );
        let certificate = fs::read_to_string("key-cert.pub").unwrap();
        fs::remove_file("key-cert.pub").unwrap();
        let session = &self.cli(&["status"])["vaults"][0];
        let mut current = self.desktop(json!({"op":"get","id":self.entry}), session);
        let entry = &mut current["entry"];
        let imported = self.desktop(
            json!({
                "op":"sshImport","privateKey":entry["password"],"certificate":certificate
            }),
            session,
        );
        assert_eq!(imported["certificate"], certificate.trim());
        assert_eq!(imported["fingerprint"], self.fingerprint);
        let fields = entry["fields"].as_array_mut().unwrap();
        for key in ["certificate", "validAfter", "validBefore"] {
            let name = format!("Vaulta.{key}");
            fields.retain(|f| f["name"] != name);
            fields.push(
                json!({"name":name,"value":imported[key],"protected":true,"kind":"concealed"}),
            );
        }
        self.desktop(
            json!({"op":"upsert","entry":{
                "id":self.entry,"editVersion":entry["editVersion"],"fields":entry["fields"]
            }}),
            session,
        );
        json!({"certificate": imported["certificate"], "validAfter": imported["validAfter"],
            "validBefore": imported["validBefore"]})
    }

    fn reopen(&self) -> Vec<Value> {
        let session = self.cli(&["reauth", "test.kdbx", "--password-stdin"]);
        let mut entry = self.desktop(json!({"op":"get","id":self.entry}), &session);
        let fields = entry["entry"]["fields"].as_array_mut().unwrap();
        for (name, expected) in [
            ("Vaulta.public", &self.public),
            ("Vaulta.fingerprint", &self.fingerprint),
        ] {
            assert!(
                fields
                    .iter()
                    .any(|f| f["name"] == name && f["value"] == *expected)
            );
        }
        assert!(self.service.pending_approval().is_empty());
        std::mem::take(fields)
    }

    fn sign_and_verify(&self) {
        self.run("git", COMMIT, Approval::Sign, true);
        self.run(
            "git",
            &[
                "-c",
                "gpg.ssh.allowedSignersFile=allowed",
                "verify-commit",
                "HEAD",
            ],
            Approval::None,
            true,
        );
    }

    fn cli(&self, args: &[&str]) -> Value {
        let approval = if args[0] == "status" {
            Approval::None
        } else {
            Approval::Cli
        };
        serde_json::from_slice(&self.run(CLI, args, approval, true).stdout).unwrap()
    }

    fn run(&self, tool: &str, args: &[&str], approval: Approval, success: bool) -> Output {
        let mut child = Command::new(tool)
            .args(args)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let mut input = child.stdin.take().unwrap();
        if tool == CLI && args.contains(&"--password-stdin") {
            input.write_all(b"synthetic-password\n").unwrap();
        }
        drop(input);
        let start = Instant::now();
        let mut prompted = false;
        while child.try_wait().unwrap().is_none() {
            if start.elapsed() > Duration::from_secs(25) {
                let _ = child.kill();
                let _ = child.wait();
                panic!("Vaulta Git fixture reason: child timeout\ntimeout waiting for {tool}");
            }
            let pending = self.service.pending_approval();
            if !pending.is_empty() {
                assert!(
                    !prompted && approval != Approval::None,
                    "Vaulta Git fixture reason: unexpected approval\nunexpected approval for {tool}"
                );
                prompted = true;
                let request: Value = serde_json::from_str(&pending).unwrap();
                let id = request["id"].as_str().unwrap().to_owned();
                assert_eq!(request["ssh"], approval != Approval::Cli);
                if approval != Approval::Cli {
                    assert!(
                        pending.contains("Sole test signer") && pending.contains(&self.fingerprint)
                    );
                    if let Some(stale) = self.cancelled.borrow_mut().take() {
                        assert_ne!(stale, id);
                        self.service.resolve_approval(stale, 1);
                        assert_eq!(self.service.pending_approval(), pending);
                    }
                }
                if approval == Approval::Lock {
                    self.service.execute(json!({"op":"lockAll"}).to_string());
                    assert!(self.service.pending_approval().is_empty());
                    self.cancelled.replace(Some(id.clone()));
                }
                self.service.resolve_approval(id, 1);
            }
            thread::sleep(Duration::from_millis(5));
        }
        let output = child.wait_with_output().unwrap();
        assert_eq!(
            prompted,
            approval != Approval::None,
            "Vaulta Git fixture reason: approval mismatch\nmissing prompt for {tool}"
        );
        assert_eq!(
            output.status.success(),
            success,
            "Vaulta Git fixture reason: child exit mismatch\n{tool} {:?}",
            output.status.code()
        );
        output
    }
}
