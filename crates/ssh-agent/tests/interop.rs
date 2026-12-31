use serde_json::{Value, json};
use ssh_agent::{Agent, Backend, dispatch};
use std::{
    fs,
    os::unix::fs::PermissionsExt,
    path::Path,
    process::Command,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering::SeqCst},
    },
};

#[derive(Clone, Copy, PartialEq)]
enum Decision {
    Once,
    Deny,
    LockDuringApproval,
    LockAtDelivery,
}

struct Fixture {
    key: Value,
    locked: Arc<AtomicBool>,
    decision: Decision,
}
impl Backend for Fixture {
    fn revision(&self) -> u64 {
        0
    }
    fn sessions(&self) -> Vec<(String, u64)> {
        vec![("test".into(), 7)]
    }
    fn entries(&self, _: &str, _: u64) -> Vec<Value> {
        if self.locked.load(SeqCst) {
            return vec![];
        }
        vec![
            json!({"kind":"ssh","id":"1","title":"fixture","password":self.key["privateKey"],
            "fields":[{"name":"Vaulta.agent","value":"true"},{"name":"Vaulta.certificate","value":self.key["certificate"]}]}),
        ]
    }
    fn approve(&self, pid: i32, _: &str, _: &str, _: &(String, u64), _: u64) -> u32 {
        assert!(pid > 0);
        if self.decision == Decision::Deny {
            return 0;
        }
        if self.decision == Decision::LockDuringApproval {
            self.locked.store(true, SeqCst)
        }
        1
    }
    fn deliver(&self, _: &[(String, u64)], send: impl FnOnce()) {
        if self.decision == Decision::LockAtDelivery {
            self.locked.store(true, SeqCst)
        }
        if !self.locked.load(SeqCst) {
            send()
        }
    }
}

fn temp() -> tempfile::TempDir {
    let dir = tempfile::tempdir_in("/tmp").unwrap();
    fs::set_permissions(dir.path(), fs::Permissions::from_mode(0o700)).unwrap();
    dir
}
fn run_output(dir: &Path, program: &str, args: &[&str]) -> std::process::Output {
    Command::new(program)
        .current_dir(dir)
        .env_clear()
        .env("PATH", "/usr/bin:/bin")
        .env("HOME", dir)
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .env("SSH_AUTH_SOCK", dir.join("socket"))
        .args(args)
        .output()
        .unwrap()
}

fn run(dir: &Path, program: &str, args: &[&str], success: bool) -> String {
    let result = run_output(dir, program, args);
    assert_eq!(
        result.status.success(),
        success,
        "{program} {args:?} {}",
        String::from_utf8_lossy(&result.stderr)
    );
    String::from_utf8(result.stdout).unwrap()
}
#[test]
fn openssh_keys_and_git() {
    for algorithm in ["ed25519", "ecdsa", "rsa"] {
        let temp = temp();
        let dir = temp.path();
        let key = dispatch(&json!({"op":"sshGenerate","algorithm":algorithm}), None).unwrap();
        let imported = dispatch(
            &json!({"op":"sshImport","privateKey":key["privateKey"]}),
            None,
        )
        .unwrap();
        assert_eq!(key["publicKey"], imported["publicKey"]);
        let public = key["publicKey"].as_str().unwrap();
        fs::write(dir.join("test.pub"), public).unwrap();
        assert!(
            run(dir, "ssh-keygen", &["-lf", "test.pub"], true)
                .contains(key["fingerprint"].as_str().unwrap())
        );
        let locked = Arc::new(AtomicBool::new(false));
        let _agent = Agent::bind(
            &dir.join("socket"),
            Fixture {
                key: key.clone(),
                locked: locked.clone(),
                decision: Decision::Once,
            },
        )
        .unwrap();
        assert!(run(dir, "ssh-add", &["-L"], true).contains(public.trim()));
        run(dir, "ssh-add", &["-T", "test.pub"], true);
        fs::write(dir.join("allowed"), format!("fixture@test {public}\n")).unwrap();
        let git = |args: &[&str]| run(dir, "git", args, true);
        git(&["init", "-q"]);
        git(&[
            "-c",
            "user.name=fixture",
            "-c",
            "user.email=fixture@test",
            "-c",
            "gpg.format=ssh",
            "-c",
            "user.signingkey=test.pub",
            "commit",
            "--allow-empty",
            "-S",
            "-m",
            "synthetic",
        ]);
        git(&[
            "-c",
            "gpg.ssh.allowedSignersFile=allowed",
            "verify-commit",
            "HEAD",
        ]);
        locked.store(true, SeqCst);
        run(dir, "ssh-add", &["-T", "test.pub"], false);
        run(dir, "ssh-add", &["-L"], false);
    }
}

#[test]
fn denial_and_revocation() {
    let temp = temp();
    let dir = temp.path();
    let key = dispatch(&json!({"op":"sshGenerate","algorithm":"ed25519"}), None).unwrap();
    fs::write(dir.join("test.pub"), key["publicKey"].as_str().unwrap()).unwrap();
    for decision in [
        Decision::Deny,
        Decision::LockDuringApproval,
        Decision::LockAtDelivery,
    ] {
        let locked = Arc::new(AtomicBool::new(false));
        let _agent = Agent::bind(
            &dir.join("socket"),
            Fixture {
                key: key.clone(),
                locked: locked.clone(),
                decision,
            },
        )
        .unwrap();
        run(dir, "ssh-add", &["-T", "test.pub"], false);
        assert_eq!(locked.load(SeqCst), decision != Decision::Deny);
    }
}

fn certified(dir: &Path, validity: &str) -> Value {
    let key = dispatch(&json!({"op":"sshGenerate","algorithm":"ed25519"}), None).unwrap();
    fs::write(dir.join("user.pub"), key["publicKey"].as_str().unwrap()).unwrap();
    run(
        dir,
        "ssh-keygen",
        &[
            "-q", "-s", "ca", "-I", "fixture", "-n", "fixture", "-V", validity, "user.pub",
        ],
        true,
    );
    let certificate = fs::read_to_string(dir.join("user-cert.pub")).unwrap();
    let result = dispatch(
        &json!({"op":"sshImport","privateKey":key["privateKey"],"certificate":certificate}),
        None,
    )
    .unwrap();
    assert!(!result["validAfter"].as_str().unwrap().is_empty());
    assert!(!result["validBefore"].as_str().unwrap().is_empty());
    result
}

#[test]
fn certificates() {
    let temp = temp();
    let dir = temp.path();
    run(
        dir,
        "ssh-keygen",
        &["-q", "-t", "ed25519", "-N", "", "-f", "ca"],
        true,
    );
    for (validity, active) in [("-1h:+1h", true), ("-2h:-1h", false), ("+1h:+2h", false)] {
        let key = certified(dir, validity);
        let _agent = Agent::bind(
            &dir.join("socket"),
            Fixture {
                key,
                locked: Arc::new(AtomicBool::new(false)),
                decision: Decision::Once,
            },
        )
        .unwrap();
        let listed = run(dir, "ssh-add", &["-L"], active);
        if active {
            assert!(listed.contains("ssh-ed25519-cert-v01@openssh.com"))
        }
        run(dir, "ssh-add", &["-T", "user-cert.pub"], active);
    }
}

#[test]
#[ignore = "set VAULTA_TEST_PYTHON to an absolute Python executable with asyncssh installed"]
fn git_remote() {
    let python = std::env::var("VAULTA_TEST_PYTHON").unwrap();
    let temp = temp();
    let dir = temp.path();
    run(dir, "git", &["init", "-q"], true);
    run(
        dir,
        "git",
        &[
            "-c",
            "user.name=fixture",
            "-c",
            "user.email=fixture@test",
            "commit",
            "--allow-empty",
            "-m",
            "fixture",
        ],
        true,
    );
    run(
        dir,
        "ssh-keygen",
        &["-q", "-t", "ed25519", "-N", "", "-f", "ca"],
        true,
    );
    fs::write(
        dir.join("authorized"),
        format!(
            "cert-authority {}",
            fs::read_to_string(dir.join("ca.pub")).unwrap()
        ),
    )
    .unwrap();
    fs::write(dir.join("remote.py"), include_str!("remote.py")).unwrap();
    for (validity, active) in [("-1h:+1h", true), ("-2h:-1h", false)] {
        let key = certified(dir, validity);
        let locked = Arc::new(AtomicBool::new(false));
        let _agent = Agent::bind(
            &dir.join("socket"),
            Fixture {
                key,
                locked: locked.clone(),
                decision: Decision::Once,
            },
        )
        .unwrap();
        if active {
            let refs = run(dir, &python, &["remote.py"], true);
            assert!(refs.contains("HEAD"));
            locked.store(true, SeqCst);
        }
        // remote.py reserves 10 for a completed OpenSSH authentication denial.
        let refusal = run_output(dir, &python, &["remote.py"]);
        assert_eq!(refusal.status.code(), Some(10));
        assert!(refusal.stdout.is_empty());
    }
}

#[test]
fn encrypted_openssh_import() {
    let temp = temp();
    let dir = temp.path();
    run(
        dir,
        "ssh-keygen",
        &[
            "-q",
            "-t",
            "ed25519",
            "-a",
            "1",
            "-N",
            "synthetic",
            "-C",
            "fixture",
            "-f",
            "encrypted",
        ],
        true,
    );
    let mut request = json!({"op":"sshImport","privateKey":fs::read_to_string(dir.join("encrypted")).unwrap(),"passphrase":"wrong"});
    assert!(dispatch(&request, None).is_err());
    request["passphrase"] = json!("synthetic");
    let key = dispatch(&request, None).unwrap();
    assert_eq!(
        key["publicKey"],
        fs::read_to_string(dir.join("encrypted.pub"))
            .unwrap()
            .trim()
    );
    assert!(
        run(dir, "ssh-keygen", &["-lf", "encrypted.pub"], true)
            .contains(key["fingerprint"].as_str().unwrap())
    );
}

#[test]
fn stale_socket_recovery_preserves_existing_files() {
    use std::os::unix::net::UnixListener;
    let temp = temp();
    let dir = temp.path();
    let path = dir.join("socket");
    let bind = || {
        Agent::bind(
            &path,
            Fixture {
                key: Value::Null,
                locked: Arc::new(AtomicBool::new(true)),
                decision: Decision::Deny,
            },
        )
    };
    fs::write(&path, b"unrelated").unwrap();
    assert!(bind().is_err());
    assert_eq!(fs::read(&path).unwrap(), b"unrelated");
    fs::remove_file(&path).unwrap();
    drop(UnixListener::bind(&path).unwrap());
    let agent = bind().unwrap();
    assert!(bind().is_err());
    assert_eq!(
        fs::metadata(&path).unwrap().permissions().mode() & 0o777,
        0o600
    );
    drop(agent);
    assert!(!path.exists());
    fs::set_permissions(dir, fs::Permissions::from_mode(0o755)).unwrap();
    assert!(bind().is_err());
}

#[test]
fn connector_scopes_socket_and_reports_failure() {
    let temp = temp();
    let dir = temp.path();
    let private = dir.join(".vaulta");
    fs::create_dir(&private).unwrap();
    fs::set_permissions(&private, fs::Permissions::from_mode(0o700)).unwrap();
    let tool = concat!(env!("CARGO_MANIFEST_DIR"), "/bin/vaulta-ssh-env");
    run(dir, tool, &["--status"], false);
    run(dir, tool, &["--", "true"], false);
    let agent = Agent::bind(
        &private.join("agent.sock"),
        Fixture {
            key: Value::Null,
            locked: Arc::new(AtomicBool::new(true)),
            decision: Decision::Deny,
        },
    )
    .unwrap();
    assert!(run(dir, tool, &["--status"], true).contains("connected"));
    for code in [0, 42] {
        let script = format!(
            r#"
            original="$SSH_AUTH_SOCK"
            "$1" -- sh -c 'test "$SSH_AUTH_SOCK" = "$HOME/.vaulta/agent.sock" || exit 90; exit {code}'
            test "$?" = {code} && test "$SSH_AUTH_SOCK" = "$original"
        "#
        );
        run(dir, "sh", &["-c", &script, "sh", tool], true);
    }
    drop(agent);
    run(dir, tool, &["--status"], false);
}
