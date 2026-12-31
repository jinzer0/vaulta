//! The service lives only in this test host. The CLI child can reach it only
//! over authenticated IPC and never links vault-core or any storage driver.
use serde_json::{Value, json};
use std::{
    env,
    io::Write,
    process::{Command, Output, Stdio},
    thread,
    time::{Duration, Instant},
};
use vault_ffi::VaultService;

fn command(service: &VaultService, args: &[&str], input: &[u8], lock_pending: bool) -> Output {
    run_child(
        service,
        Command::new(env!("CARGO_BIN_EXE_vaulta")).args(args),
        input,
        lock_pending,
    )
}

fn run_child(
    service: &VaultService,
    cmd: &mut Command,
    input: &[u8],
    lock_pending: bool,
) -> Output {
    let mut child = cmd
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    child.stdin.take().unwrap().write_all(input).unwrap();
    let start = Instant::now();
    while child.try_wait().unwrap().is_none() {
        assert!(
            start.elapsed() < Duration::from_secs(40),
            "timeout on {}",
            cmd.get_program().to_string_lossy()
        );
        let pending = service.pending_approval();
        if !pending.is_empty() {
            let prompt: Value = serde_json::from_str(&pending).unwrap();
            assert!(!pending.contains("synthetic-password"));
            let id = prompt["id"].as_str().unwrap().to_owned();
            if lock_pending {
                service.execute(json!({"op":"lockAll"}).to_string());
            }
            service.resolve_approval(id, 1);
        }
        thread::sleep(Duration::from_millis(5));
    }
    child.wait_with_output().unwrap()
}

fn isolated(name: &str, test: impl FnOnce(&VaultService)) {
    // Isolate runtime, home, and configuration without mutating the test
    // runner's process environment. No real app socket or user files.
    if env::var_os("VAULTA_WORKFLOW_CHILD").is_none() {
        let temp = tempfile::tempdir().unwrap();
        let status = Command::new(env::current_exe().unwrap())
            .args(["--exact", name, "--nocapture"])
            .env_clear()
            .env("VAULTA_WORKFLOW_CHILD", "1")
            .env(
                "VAULTA_RUNTIME_DIR",
                temp.path().canonicalize().unwrap().join("ipc"),
            )
            .env("HOME", temp.path())
            .current_dir(temp.path())
            .status()
            .unwrap();
        assert!(status.success());
        return;
    }
    let runtime = env::current_dir().unwrap().join("ipc");
    assert_eq!(env::var_os("VAULTA_RUNTIME_DIR").unwrap(), runtime);
    assert!(!runtime.exists());
    let app = VaultService::new();
    let started: Value = serde_json::from_str(&app.start_connectors()).unwrap();
    assert_eq!(started["ipc"], true);
    test(&app);
}

#[test]
fn interactive_terminal() {
    isolated("interactive_terminal", |app| {
        let output = run_child(
            app,
            Command::new("/usr/bin/python3").args([
                "-I",
                "-c",
                include_str!("terminal.py"),
                env!("CARGO_BIN_EXE_vaulta"),
            ]),
            b"",
            false,
        );
        assert!(
            output.status.success(),
            "{}",
            String::from_utf8_lossy(&output.stderr)
        );
        assert!(output.stdout.is_empty());
    });
}

#[test]
fn approved_workflow() {
    isolated("approved_workflow", workflow);
}

fn workflow(app: &VaultService) {
    let ok = |args: &[&str], input: &[u8]| {
        let output = command(app, args, input, false);
        assert!(
            output.status.success(),
            "{} {:?} {}",
            args[0],
            output.status.code(),
            String::from_utf8_lossy(&output.stderr)
        );
        serde_json::from_slice::<Value>(&output.stdout).unwrap()
    };
    let password = b"synthetic-password\n";
    let create = ok(&["create", "test.kdbx", "--password-stdin"], password);
    assert!(create["vault"].is_string());
    ok(&["set-group", "Team", "--search", "true"], b"");
    assert!(
        ok(&["groups"], b"")["groups"]
            .as_array()
            .unwrap()
            .iter()
            .any(|g| g["path"] == "Team")
    );
    let created=ok(&["add"],br#"{"title":"demo","kind":"login","group":"Team","username":"alice","password":"synthetic-password","otp":"JBSWY3DPEHPK3PXP"}"#);
    let id = created["id"].as_str().unwrap();
    ok(&["edit", id], br#"{"username":"bob"}"#);
    assert_eq!(ok(&["search", "demo"], b"")["entries"][0]["id"], id);
    let safe = ok(&["get", id], b"");
    assert_eq!(safe["username"], "bob");
    assert!(safe.get("password").is_none());
    assert_eq!(
        ok(&["get", id, "--fields", "password"], b""),
        json!({"password":"synthetic-password"})
    );
    assert_eq!(ok(&["otp", id], b"")["code"].as_str().unwrap().len(), 6);
    assert_eq!(
        ok(&["generate", "pin", "--length", "8"], b"")["value"]
            .as_str()
            .unwrap()
            .len(),
        8
    );
    ok(&["attach", id, "test.bin"], b"\x00\xffdemo");
    assert_eq!(
        command(app, &["attachment", id, "test.bin"], b"", false).stdout,
        b"\x00\xffdemo"
    );
    ok(&["remove-attachment", id, "test.bin"], b"");
    ok(&["export", "copy.kdbx"], b"");
    for args in [
        vec!["export", "copy.kdbx"],
        vec!["merge", "copy.kdbx", "--password-stdin"],
        vec!["import", "copy.kdbx", "--password-stdin"],
    ] {
        let fail = command(
            app,
            &args,
            if args[0] == "export" {
                b""
            } else {
                b"wrong-password\n"
            },
            false,
        );
        assert_eq!(fail.status.code(), Some(6));
        assert!(fail.stdout.is_empty());
    }
    let copy = std::fs::read("copy.kdbx").unwrap();
    assert!(!copy.windows(18).any(|s| s == b"synthetic-password"));
    assert_eq!(
        ok(&["merge", "copy.kdbx", "--password-stdin"], password)["count"],
        0
    );
    assert_eq!(
        ok(&["import", "copy.kdbx", "--password-stdin"], password)["count"],
        1
    );
    assert_eq!(
        ok(&["analyze"], b""),
        json!({"total":2,"weak":0,"reused":2})
    );
    ok(&["trash", id], b"");
    ok(&["restore-entry", id], b"");
    ok(&["trash", id], b"");
    ok(&["delete", id, "--confirm"], b"");
    let backups = ok(&["backups"], b"");
    let backup = backups["paths"][0].as_str().unwrap();
    let restored = ok(&["restore", backup], b"");
    assert_ne!(restored["generation"], create["generation"]);
    ok(&["lock"], b"");
    assert_eq!(ok(&["status"], b"")["locked"], true);
    for args in [
        vec!["otp", id],
        vec!["get", id],
        vec!["search"],
        vec!["generate"],
    ] {
        let result = command(app, &args, b"", false);
        assert_eq!(result.status.code(), Some(3));
        assert!(result.stdout.is_empty());
    }
    let wrong = command(
        app,
        &["unlock", "test.kdbx", "--password-stdin"],
        b"wrong-password\n",
        false,
    );
    assert!(!wrong.status.success() && wrong.stdout.is_empty());
    assert_eq!(ok(&["status"], b"")["locked"], true);
    let new = ok(&["reauth", "test.kdbx", "--password-stdin"], password);
    assert_ne!(new["vault"], create["vault"]);
    let cancelled = command(app, &["get", id, "--fields", "password"], b"", true);
    assert_eq!(cancelled.status.code(), Some(4));
    assert!(cancelled.stdout.is_empty());
    assert_eq!(
        cancelled.stderr,
        b"vaulta: request declined or disallowed\n"
    );
    assert!(app.pending_approval().is_empty());
    assert_eq!(ok(&["status"], b"")["locked"], true);
    let reopened = ok(&["reauth", "test.kdbx", "--password-stdin"], password);
    assert_ne!(reopened["vault"], new["vault"]);
    assert!(app.pending_approval().is_empty());
    ok(&["lock"], b"");
}
