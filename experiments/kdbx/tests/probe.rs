#![cfg(unix)]
use std::{fs, os::unix::fs::PermissionsExt, process::Command};

#[test]
fn failed_probe_stops_matrix_and_redacts_both_streams() {
    let dir = tempfile::tempdir().unwrap();
    let tool = dir.path().join("probe");
    fs::write(
        &tool,
        r#"#!/bin/sh
echo private-marker
echo private-marker >&2
exit 42
"#,
    )
    .unwrap();
    fs::set_permissions(&tool, fs::Permissions::from_mode(0o700)).unwrap();
    let run = Command::new(env!("CARGO_BIN_EXE_kdbx-matrix"))
        .env("KEEPASSXC_CLI", &tool)
        .env_remove("MACPASS_PROBE")
        .output()
        .unwrap();
    assert!(!run.status.success());
    assert!(!String::from_utf8_lossy(&run.stdout).contains("private-marker"));
    let diagnostic = String::from_utf8_lossy(&run.stderr);
    assert!(!diagnostic.contains("private-marker"));
    assert!(diagnostic.contains("KeePassXC input=3.1 keyfile=false edit=false exit 42"));
}

#[test]
fn successful_exit_without_a_save_is_rejected_before_resave() {
    let dir = tempfile::tempdir().unwrap();
    let tool = dir.path().join("probe");
    fs::write(&tool, "#!/bin/sh\ncat >/dev/null\n").unwrap();
    fs::set_permissions(&tool, fs::Permissions::from_mode(0o700)).unwrap();
    let run = Command::new(env!("CARGO_BIN_EXE_kdbx-matrix"))
        .env("KEEPASSXC_CLI", &tool)
        .env_remove("MACPASS_PROBE")
        .output()
        .unwrap();
    assert!(!run.status.success());
    let diagnostic = String::from_utf8_lossy(&run.stderr);
    assert!(diagnostic.contains("KeePassXC input=3.1 keyfile=false edit=false no save"));
}

#[test]
fn version_check_rejects_unrecognized_output_without_echoing_it() {
    let dir = tempfile::tempdir().unwrap();
    let tool = dir.path().join("probe");
    fs::write(&tool, "#!/bin/sh\necho private-marker\n").unwrap();
    fs::set_permissions(&tool, fs::Permissions::from_mode(0o700)).unwrap();
    std::os::unix::fs::symlink("/usr/bin/true", dir.path().join("cargo")).unwrap();
    let run = Command::new("../../scripts/compatibility.sh")
        .env_clear()
        .env("PATH", format!("{}:/usr/bin:/bin", dir.path().display()))
        .env("KEEPASSXC_CLI", &tool)
        .output()
        .unwrap();
    assert!(!run.status.success());
    assert!(!String::from_utf8_lossy(&run.stdout).contains("private-marker"));
    let diagnostic = String::from_utf8_lossy(&run.stderr);
    assert!(!diagnostic.contains("private-marker"));
    assert!(diagnostic.contains("Unrecognized KeePassXC version"));
}
