use super::*;
use std::os::unix::fs::PermissionsExt;
#[test]
fn authenticated_roundtrip() {
    let temp = tempfile::tempdir().unwrap();
    let dir = temp.path().join("private");
    let server = Server::bind(&dir, |pid, req, reply| {
        assert_eq!(pid, std::process::id() as i32);
        reply.send(req);
    })
    .unwrap();
    assert!(Server::bind(&dir, |_, _, _| {}).is_err());
    assert_eq!(
        call(&dir, json!({"op":"status"})).unwrap(),
        json!({"op":"status"})
    );
    fs::write(dir.join("secret"), [42u8; 32]).unwrap();
    assert!(call(&dir, json!({"op":"status"})).is_err());
    drop(server);
    assert!(call(&dir, json!({})).is_err());
}
#[test]
fn insecure_directory_denied() {
    let temp = tempfile::tempdir().unwrap();
    fs::set_permissions(temp.path(), fs::Permissions::from_mode(0o755)).unwrap();
    assert!(Server::bind(temp.path(), |_, _, _| {}).is_err());
}
#[test]
fn preserve_unrelated_socket_path() {
    let temp = tempfile::tempdir().unwrap();
    fs::set_permissions(temp.path(), fs::Permissions::from_mode(0o700)).unwrap();
    let path = temp.path().join("app.sock");
    fs::write(&path, "unrelated").unwrap();
    let server = Server::bind(temp.path(), |_, _, _| {});
    assert!(server.is_err());
    assert_eq!(fs::read_to_string(path).unwrap(), "unrelated");
}
