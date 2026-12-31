use super::*;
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
            app.broker
                .ask(1, "fixture".into(), false, app.broker.revision())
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
