use serde_json::{Value, json};
use std::{
    io::Write,
    path::Path,
    process::{Child, Command, Stdio},
    thread,
    time::{Duration, Instant},
};
use vault_ffi::VaultService;
use vault_ipc::CHROMIUM;

fn begin_native(dir: &Path, request: Value) -> Child {
    let mut child = Command::new(env!("CARGO_BIN_EXE_native-host"))
        .env("VAULTA_RUNTIME_DIR", dir)
        .arg(format!("chrome-extension://{CHROMIUM}/"))
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    let input = child.stdin.as_mut().unwrap();
    let data = request.to_string();
    input.write_all(&(data.len() as u32).to_ne_bytes()).unwrap();
    input.write_all(data.as_bytes()).unwrap();
    child
}
fn native(dir: &Path, request: Value) -> Value {
    let mut child = begin_native(dir, request);
    drop(child.stdin.take());
    let out = child.wait_with_output().unwrap();
    assert!(out.status.success());
    serde_json::from_slice(&out.stdout[4..]).unwrap()
}

#[test]
fn closing_a_lifetime_port_cancels_native_save() {
    let temp = tempfile::tempdir().unwrap();
    let dir = temp.path().join("ipc");
    let path = temp.path().join("fixture.kdbx");
    let app = VaultService::new();
    let _listener = app.bind_ipc(&dir).unwrap();
    let opened = app.execute(json!({"op":"create","path":path,"password":"synthetic"}).to_string());
    assert_eq!(serde_json::from_str::<Value>(&opened).unwrap()["ok"], true);
    let before = std::fs::read(&path).unwrap();
    let token = approved(&app, &dir, json!({"op":"pair"}))["token"].clone();
    assert!(token.is_string());
    let request = json!({
        "op":"save", "token":token, "url":"https://example.org/", "username":"fixture",
        "password":"synthetic", "lifetime":true
    });

    let mut child = begin_native(&dir, request.clone());
    let canceled = pending(&app);
    drop(child.stdin.take());
    let deadline = Instant::now() + Duration::from_secs(3);
    while child.try_wait().unwrap().is_none() {
        if Instant::now() >= deadline {
            child.kill().unwrap();
            child.wait().unwrap();
            panic!("native host remained connected after port closed");
        }
        thread::sleep(Duration::from_millis(10));
    }
    let output = child.wait_with_output().unwrap();
    assert!(output.status.success() && output.stdout.is_empty());
    while !app.pending_approval().is_empty() {
        assert!(
            Instant::now() < deadline,
            "approval remained after port closed"
        );
        thread::sleep(Duration::from_millis(10));
    }
    app.resolve_approval(canceled, 1);
    assert_eq!(std::fs::read(&path).unwrap(), before);

    let mut fresh = begin_native(&dir, request);
    let input = fresh.stdin.take().unwrap();
    app.resolve_approval(pending(&app), 1);
    let output = fresh.wait_with_output().unwrap();
    drop(input);
    assert!(output.status.success());
    assert_eq!(
        serde_json::from_slice::<Value>(&output.stdout[4..]).unwrap()["ok"],
        true
    );
    assert_ne!(std::fs::read(&path).unwrap(), before);
}
fn pending(app: &VaultService) -> String {
    let deadline = Instant::now() + Duration::from_secs(4);
    loop {
        let text = app.pending_approval();
        if !text.is_empty() {
            return serde_json::from_str::<Value>(&text).unwrap()["id"]
                .as_str()
                .unwrap()
                .to_string();
        }
        assert!(Instant::now() < deadline, "missing app prompt");
        thread::sleep(Duration::from_millis(5));
    }
}
fn approved(app: &VaultService, dir: &Path, req: Value) -> Value {
    thread::scope(|scope| {
        let response = scope.spawn(|| native(dir, req));
        app.resolve_approval(pending(app), 1);
        response.join().unwrap()
    })
}

#[test]
fn pairing_rechecks_the_vault_selection_before_resolving_consent() {
    let temp = tempfile::tempdir().unwrap();
    let dir = temp.path().join("ipc");
    let app = VaultService::new();
    let _listener = app.bind_ipc(&dir).unwrap();
    let call =
        |request: Value| serde_json::from_str::<Value>(&app.execute(request.to_string())).unwrap();
    let open = |name| {
        let opened = call(json!({
            "op":"create","path":temp.path().join(name),"password":"synthetic"
        }));
        assert_eq!(opened["ok"], true);
        opened
    };
    open("first.kdbx");
    let pair = || json!({"op":"pair"});
    let second = thread::scope(|scope| {
        let response = scope.spawn(|| native(&dir, pair()));
        let consent = pending(&app);
        let second = open("second.kdbx");
        app.resolve_approval(consent, 1);
        let response = response.join().unwrap();
        assert_eq!(response["error"], "denied");
        assert!(response.get("token").is_none());
        second
    });
    assert_eq!(native(&dir, pair())["error"], "chooseVault");
    assert!(app.pending_approval().is_empty());
    assert_eq!(
        call(json!({"op":"lock","vault":second["vault"],"generation":second["generation"]}))["ok"],
        true
    );
    assert!(approved(&app, &dir, pair())["token"].is_string());
}

#[test]
fn browser_approval_and_revocation() {
    let temp = tempfile::tempdir().unwrap();
    let dir = temp.path().join("ipc");
    let app = VaultService::new();
    let _listener = app.bind_ipc(&dir).unwrap();
    let call =
        |request: Value| serde_json::from_str::<Value>(&app.execute(request.to_string())).unwrap();
    let vault =
        call(json!({"op":"create","path":temp.path().join("test.kdbx"),"password":"synthetic"}));
    assert_eq!(vault["ok"], true);
    let approve = |req: Value| approved(&app, &dir, req);
    let site = "https://example.org/";
    assert_eq!(
        native(&dir, json!({"op":"fill","url":site,"approved":true}))["error"],
        "unpaired"
    );
    let token = approve(json!({"op":"pair"}))["token"].clone();
    assert!(token.is_string());
    let saved = approve(
        json!({"op":"save","url":site,"token":token,"username":"fixture","password":"synthetic"}),
    );
    assert_eq!(saved["ok"], true);
    let edited = call(json!({
        "op":"upsert","vault":vault["vault"],"generation":vault["generation"],
        "entry":{"id":saved["id"],"fields":[
            {"name":"Vaulta.Recovery","value":"private fixture","protected":true},
            {"name":"customer","value":"synthetic"}
        ]}
    }));
    assert_eq!(edited["ok"], true);
    let otp_added = call(json!({
        "op":"upsert","vault":vault["vault"],"generation":vault["generation"],
        "entry":{"id":saved["id"],"otp":"JBSWY3DPEHPK3PXP"}
    }));
    assert_eq!(otp_added["ok"], true);
    let search = approve(json!({"op":"search","token":token,"url":site}));
    assert_eq!(search["entries"][0]["fieldNames"], json!(["customer"]));
    assert_eq!(search["entries"][0]["hasOtp"], true);
    let restricted = approve(
        json!({"op":"fill","token":token,"url":site,"id":saved["id"],"fields":["Vaulta.Recovery"]}),
    );
    assert_eq!(restricted["error"], "denied");
    assert!(restricted.get("fields").is_none());
    let mut fill =
        json!({"op":"fill","url":site,"token":token,"id":saved["id"],"fields":["password"]});
    assert_eq!(
        approve(fill.clone())["fields"],
        json!({"password":"synthetic"})
    );
    fill["url"] = json!("https://example.org.evil.test");
    assert_eq!(approve(fill.clone())["ok"], false);
    fill["url"] = json!("http://example.org");
    assert_eq!(native(&dir, fill.clone())["ok"], false);
    fill["url"] = json!(site);
    let passkey = json!({"op":"passkeyCreate","token":token,"origin":"https://example.org","options":{},"approved":true});
    thread::scope(|scope| {
        let result = scope.spawn(|| native(&dir, passkey));
        app.resolve_approval(pending(&app), 0);
        assert_eq!(result.join().unwrap()["error"], "denied");
    });
    let origin = "https://login.example.com";
    let challenge = "AAECAwQFBgcICQoLDA0ODw";
    let create = json!({"op":"passkeyCreate","token":token,"origin":origin,"options":{
        "rp":{"name":"Example","id":"example.com"},"user":{"id":"AQ","name":"ada","displayName":"Ada"},
        "pubKeyCredParams":[{"type":"public-key","alg":-7}],"challenge":challenge}});
    let credential = approve(create.clone())["credential"]["id"].clone();
    assert!(credential.is_string());
    let request = json!({"op":"passkeyGet","token":token,"origin":origin,"options":{"rpId":"example.com","challenge":challenge}});
    thread::scope(|scope| {
        let response = scope.spawn(|| native(&dir, request.clone()));
        let id = pending(&app);
        let displayed = app.pending_approval().contains("ada");
        app.resolve_approval(id, 1);
        assert_eq!(response.join().unwrap()["credential"]["id"], credential);
        assert!(displayed);
    });
    let mut ambiguous = request.clone();
    ambiguous["options"]["rp"] = json!({"id":"not-the-requested-rp.test"});
    thread::scope(|scope| {
        let response = scope.spawn(|| native(&dir, ambiguous));
        let id = pending(&app);
        let prompt = app.pending_approval();
        app.resolve_approval(id, 0);
        assert_eq!(response.join().unwrap()["ok"], false);
        assert!(prompt.contains("example.com") && !prompt.contains("not-the-requested-rp.test"));
    });
    assert_eq!(approve(create)["ok"], true);
    assert_eq!(native(&dir, request)["error"], "chooseAccount");
    thread::scope(|scope| {
        let result = scope.spawn(|| native(&dir, fill.clone()));
        let id = pending(&app);
        assert_eq!(
            native(&dir, json!({"op":"unpair", "token":token}))["ok"],
            true
        );
        app.resolve_approval(id, 1);
        assert_eq!(result.join().unwrap()["ok"], false);
    });
    assert_eq!(native(&dir, fill.clone())["error"], "unpaired");
    let next = approve(json!({"op":"pair"}))["token"].clone();
    assert!(next.is_string() && next != token);
    assert_eq!(native(&dir, fill.clone())["error"], "unpaired");
    fill["token"] = next;
    thread::scope(|scope| {
        let result = scope.spawn(|| native(&dir, fill.clone()));
        let id = pending(&app);
        call(json!({"op":"lockAll"}));
        app.resolve_approval(id, 1);
        assert_eq!(result.join().unwrap()["ok"], false);
    });
    assert_eq!(native(&dir, fill.clone())["error"], "locked");
    app.revoke_all();
    assert_eq!(native(&dir, fill)["error"], "unpaired");
}

#[test]
fn browser_update_requires_current_search_version() {
    let temp = tempfile::tempdir().unwrap();
    let dir = temp.path().join("ipc");
    let app = VaultService::new();
    let _listener = app.bind_ipc(&dir).unwrap();
    let call =
        |request: Value| serde_json::from_str::<Value>(&app.execute(request.to_string())).unwrap();
    let vault =
        call(json!({"op":"create","path":temp.path().join("test.kdbx"),"password":"synthetic"}));
    let approve = |req: Value| approved(&app, &dir, req);
    let site = "https://example.org/";
    let token = approve(json!({"op":"pair"}))["token"].clone();
    let created = approve(
        json!({"op":"save","url":site,"token":token,"username":"fixture","password":"first"}),
    );
    let id = &created["id"];
    let search = || approve(json!({"op":"search","token":token,"url":site}))["entries"][0].clone();
    let selected = search();
    let mut update = json!({"op":"save","url":site,"token":token,"id":id,"username":"fixture","password":"browser"});
    assert_eq!(approve(update.clone())["error"], "conflict");
    update["editVersion"] = json!("");
    assert_eq!(approve(update.clone())["error"], "conflict");
    assert!(
        selected["editVersion"]
            .as_str()
            .is_some_and(|v| !v.is_empty())
    );
    update["editVersion"] = selected["editVersion"].clone();
    thread::scope(|scope| {
        let response = scope.spawn(|| native(&dir, update.clone()));
        let approval = pending(&app);
        let desktop = call(json!({
            "op":"upsert","vault":vault["vault"],"generation":vault["generation"],
            "entry":{"id":id,"password":"desktop","notes":"preserved"}
        }));
        app.resolve_approval(approval, 1);
        assert_eq!(desktop["ok"], true);
        assert_eq!(response.join().unwrap()["error"], "conflict");
    });
    let get = || {
        call(json!({"op":"get","vault":vault["vault"],"generation":vault["generation"],"id":id}))["entry"].clone()
    };
    assert_eq!(get()["password"], "desktop");
    update["editVersion"] = search()["editVersion"].clone();
    assert_ne!(update["editVersion"], selected["editVersion"]);
    let saved = approve(update.clone());
    assert_eq!(saved["ok"], true);
    assert_ne!(saved["editVersion"], update["editVersion"]);
    assert_eq!(saved["editVersion"], search()["editVersion"]);
    assert_eq!(get()["password"], "browser");
    assert_eq!(get()["notes"], "preserved");
    assert_eq!(approve(update)["error"], "conflict");
}
