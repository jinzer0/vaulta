//! Exercise the installed command boundary, including authenticated IPC, stdout,
//! stderr, process exit status and an untrusted app error string.
use serde_json::{Value, json};
use std::{
    io::Write,
    path::Path,
    process::{Command, Output, Stdio},
    sync::atomic::{AtomicUsize, Ordering},
};
use vault_ipc::Server;

fn run(dir: &Path, args: &[&str], input: &[u8]) -> Output {
    let mut child = Command::new(env!("CARGO_BIN_EXE_vaulta"))
        .env_clear()
        .env("HOME", dir)
        .env("VAULTA_RUNTIME_DIR", dir)
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    child.stdin.take().unwrap().write_all(input).unwrap();
    child.wait_with_output().unwrap()
}
fn success(output: Output) -> Value {
    assert_eq!(
        output.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    serde_json::from_slice(&output.stdout).unwrap()
}
fn failure(output: Output, status: i32) {
    assert_eq!(output.status.code(), Some(status));
    assert!(output.stdout.is_empty());
    let message = String::from_utf8(output.stderr).unwrap();
    assert!(!message.is_empty() && !message.contains("fixture-secret"));
}

#[test]
fn diagnostics_are_redacted_and_app_is_required() {
    let temp = tempfile::tempdir().unwrap();
    let dir = &temp.path().join("run");
    failure(
        run(
            dir,
            &["unlock", "junk", "--password", "fixture-secret"],
            b"",
        ),
        2,
    );
    failure(run(dir, &["status"], b""), 5);
    let _server = Server::bind(dir, |_, req, reply| {
        reply.send(match req["op"].as_str().unwrap() {
            "status" => json!({"ok":true,"vaults":[{"vault":"app","generation":1}]}),
            "get" => json!({"ok":false,"error":"denied","detail":"fixture-secret"}),
            _ => json!({"ok":false,"error":"fixture-secret"}),
        })
    })
    .unwrap();
    failure(run(dir, &["get", "x", "--fields", "password"], b""), 4);
    failure(
        run(
            dir,
            &["unlock", "test", "--password-stdin"],
            b"fixture-secret\n",
        ),
        6,
    );
    failure(run(dir, &["add"], b"{fixture-secret"), 2);
    failure(run(dir, &["delete", "x"], b""), 2);
    failure(run(dir, &["--vault", "old", "get", "x"], b""), 3);
}

#[test]
fn selected_fields_and_configuration_cross_process_boundary() {
    let temp = tempfile::tempdir().unwrap();
    let dir = &temp.path().join("run");
    let _server = Server::bind(dir, |_, req, reply| {
        let session = json!({"ok":true,"vault":"app","generation":1});
        reply.send(match req["op"].as_str().unwrap() {
            "status" if req["vault"].is_null() => {
                json!({"ok":true,"vaults":[session,{"vault":"other","generation":12}]})
            }
            "status" => session,
            "get" if req["vault"] == "app" && req["fields"] == json!(["username"]) => {
                json!({"ok":true,"entry":{"username":"sam","password":"fixture-secret"}})
            }
            _ => json!({"ok":false,"error":"denied"}),
        });
    })
    .unwrap();
    failure(run(dir, &["get", "x"], b""), 2);
    assert!(
        run(dir, &["--vault", "app", "configure"], b"")
            .status
            .success()
    );
    assert_eq!(
        success(run(dir, &["get", "x", "--fields", "username"], b"")),
        json!({"username":"sam"})
    );
    let result = run(
        dir,
        &[
            "get",
            "x",
            "--fields",
            "username",
            "--template",
            "actor={{username}}",
        ],
        b"",
    );
    assert!(result.status.success());
    assert_eq!(result.stdout, b"actor=sam\n");
}

#[test]
fn lock_during_attachment_stream_stops_subsequent_chunks() {
    let temp = tempfile::tempdir().unwrap();
    let dir = &temp.path().join("run");
    let checks = AtomicUsize::new(0);
    let _server = Server::bind(dir, move |_, req, reply| {
        let session = json!({"ok":true,"vault":"app","generation":1});
        reply.send(match req["op"].as_str().unwrap() {
            "status" if req["vault"].is_null() => json!({"ok":true,"vaults":[session]}),
            "status" if checks.fetch_add(1, Ordering::SeqCst) == 0 => session,
            "attachment" => json!({"ok":true,"data":"QUFB".repeat(8192)}),
            _ => json!({"ok":false,"error":"locked"}),
        });
    })
    .unwrap();
    let result = run(dir, &["attachment", "x", "fixture"], b"");
    assert_eq!(result.status.code(), Some(3));
    assert_eq!(result.stdout, vec![b'A'; 4096]);
}

#[test]
fn flag_environment_and_config_precedence() {
    let temp = tempfile::tempdir().unwrap();
    let dir = &temp.path().join("run");
    let _server=Server::bind(dir,|_,_,reply|{
        reply.send(json!({"ok":true,"vaults":[{"vault":"first","generation":1},{"vault":"second","generation":2}]}));
    }).unwrap();
    let config = temp.path().join("cli.json");
    std::fs::write(&config, r#"{"vault":"first"}"#).unwrap();
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_vaulta"));
    cmd.env_clear()
        .env("HOME", dir)
        .env("VAULTA_RUNTIME_DIR", dir)
        .env("VAULTA_CONFIG", &config)
        .arg("status");
    assert_eq!(success(cmd.output().unwrap())["vault"], "first");
    cmd.env("VAULTA_VAULT", "second");
    assert_eq!(success(cmd.output().unwrap())["vault"], "second");
    cmd.args(["--vault", "first"]);
    assert_eq!(success(cmd.output().unwrap())["vault"], "first");
    assert_eq!(
        success(run(dir, &["--vault", "stale", "status", "--all"], b""))["vaults"]
            .as_array()
            .unwrap()
            .len(),
        2
    );
}
