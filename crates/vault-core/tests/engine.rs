use serde_json::{Value, json};
use std::{cell::Cell, fs, path::Path};
use tempfile::tempdir;
use vault_core::Engine;

fn ok(v: Value) -> Value {
    assert_eq!(v["ok"], true, "error: {}", v["error"]);
    v
}
fn open(e: &Engine, p: &Path, op: &str) -> Value {
    ok(e.execute(json!({"op":op,"path":p,"password":"master"})))
}
fn call(e: &Engine, h: &Value, mut r: Value) -> Value {
    r["vault"] = h["vault"].clone();
    r["generation"] = h["generation"].clone();
    e.execute(r)
}

#[test]
fn offline_session_reopen_and_secret_boundaries() {
    let tmp = tempdir().unwrap();
    let p = tmp.path().join("demo.kdbx");
    let e = Engine::new();
    let h = open(&e, &p, "create");
    let secret = "unique-secret-c1";
    let fields = json!([{"name":"api","value":secret,"kind":"concealed","protected":true}]);
    let otp = "otpauth://totp/Test?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&digits=8";
    let id = &ok(call(
        &e,
        &h,
        json!({"op":"upsert","entry":{"title":"Work","password":secret,"otp":otp,"fields":fields,"urls":["https://example.org"],"tags":["Team"]}}),
    ))["id"];
    assert!(
        !fs::read(&p)
            .unwrap()
            .windows(secret.len())
            .any(|x| x == secret.as_bytes())
    );
    assert_eq!(
        call(&e, &h, json!({"op":"otp","id":id,"unix":59}))["code"],
        "94287082"
    );
    let results = ok(call(
        &e,
        &h,
        json!({"op":"search","query":"EXAMPLE","tag":"Team"}),
    ));
    assert_eq!(results["entries"][0]["id"], *id);
    assert!(!results.to_string().contains(secret));
    assert_eq!(
        call(&e, &h, json!({"op":"search","query":secret}))["entries"],
        json!([])
    );
    ok(call(&e, &h, json!({"op":"lock"})));
    assert_eq!(call(&e, &h, json!({"op":"get","id":id}))["error"], "locked");
    assert!(!e.active(
        h["vault"].as_str().unwrap(),
        h["generation"].as_u64().unwrap()
    ));
    assert_eq!(
        e.execute(json!({"op":"unlock","path":p,"password":"bad"}))["ok"],
        false
    );
    let ro = ok(e.execute(json!({"op":"unlock","path":p,"password":"master","readOnly":true})));
    assert_eq!(
        call(&e, &ro, json!({"op":"trash","id":id}))["error"],
        "readOnly"
    );
    assert_eq!(
        call(&e, &ro, json!({"op":"get","id":id}))["entry"]["fields"],
        fields
    );
    assert_eq!(
        call(&e, &h, json!({"op":"copy","field":"password","id":id}))["error"],
        "locked"
    );
    ok(e.execute(json!({"op":"sleep"})));
    assert!(e.sessions().is_empty());
    let e = Engine::new();
    let h = open(&e, &p, "unlock");
    assert_eq!(
        call(&e, &h, json!({"op":"copy","field":"password","id":id}))["value"],
        secret
    );
}

#[test]
fn group_inheritance_trash_and_failed_save() {
    let tmp = tempdir().unwrap();
    let p = tmp.path().join("demo.kdbx");
    let e = Engine::new();
    let h = open(&e, &p, "create");
    let run = |r| call(&e, &h, r);
    ok(run(
        json!({"op":"setGroup","path":"Private","search":false,"autoType":false}),
    ));
    let id = &ok(run(
        json!({"op":"upsert","entry":{"title":"Initial","group":"A/B"}}),
    ))["id"];
    ok(run(json!({"op":"moveGroup","from":"A","to":"Private/A"})));
    assert!(
        e.entries(
            h["vault"].as_str().unwrap(),
            h["generation"].as_u64().unwrap()
        )
        .is_empty()
    );
    assert_eq!(
        run(json!({"op":"search","query":"Initial"}))["entries"],
        json!([])
    );
    assert_eq!(
        run(json!({"op":"search","group":"Private/A/B"}))["entries"][0]["autoType"],
        false
    );
    assert_eq!(
        run(json!({"op":"delete","id":id,"confirm":true}))["ok"],
        false
    );
    ok(run(json!({"op":"trash","id":id})));
    assert_eq!(run(json!({"op":"delete","id":id}))["ok"], false);
    ok(run(json!({"op":"restoreEntry","id":id})));
    fs::write(&p, b"other client").unwrap();
    assert_eq!(
        run(json!({"op":"upsert","entry":{"id":id,"title":"Uncommitted"}}))["ok"],
        false
    );
    assert_eq!(
        run(json!({"op":"get","id":id}))["entry"]["title"],
        "Initial"
    );
    assert_eq!(fs::read(&p).unwrap(), b"other client");
}

#[test]
fn managed_backup_unlock_is_read_only() {
    let tmp = tempdir().unwrap();
    let path = tmp.path().join("demo.kdbx");
    let e = Engine::new();
    let live = open(&e, &path, "create");
    let id = ok(call(
        &e,
        &live,
        json!({"op":"upsert","entry":{"title":"Before edit"}}),
    ))["id"]
        .clone();
    let before_edit = fs::read(&path).unwrap();
    ok(call(
        &e,
        &live,
        json!({"op":"upsert","entry":{"id":id,"title":"After edit"}}),
    ));

    let backups = ok(call(&e, &live, json!({"op":"backups"})));
    let snapshot = Path::new(backups["paths"][0].as_str().unwrap());
    assert_eq!(fs::read(snapshot).unwrap(), before_edit);
    let backup = open(&e, snapshot, "unlock");
    assert_eq!(
        ok(call(&e, &backup, json!({"op":"get","id":id})))["entry"]["title"],
        "Before edit"
    );
    assert_eq!(backup["readOnly"], true);
    assert_eq!(
        ok(call(&e, &backup, json!({"op":"status"})))["readOnly"],
        true
    );
    assert_eq!(
        call(
            &e,
            &backup,
            json!({"op":"upsert","entry":{"id":id,"title":"Snapshot edit"}}),
        )["error"],
        "readOnly"
    );

    let copy = tmp.path().join("copy.kdbx");
    ok(call(&e, &backup, json!({"op":"export","path":copy})));
    assert_eq!(fs::read(&copy).unwrap(), before_edit);
    assert_eq!(open(&e, &copy, "unlock")["readOnly"], false);
    assert_eq!(fs::read(snapshot).unwrap(), before_edit);
}

#[test]
fn rotate_restore_and_composite_factor() {
    let tmp = tempdir().unwrap();
    let p = tmp.path().join("demo.kdbx");
    let key = tmp.path().join("key");
    fs::write(&key, [42u8; 32]).unwrap();
    let e = Engine::new();
    let h = open(&e, &p, "create");
    ok(call(
        &e,
        &h,
        json!({"op":"upsert","entry":{"title":"Sample"}}),
    ));
    let backup = &ok(call(&e, &h, json!({"op":"backups"})))["paths"][0];
    let new = ok(call(&e, &h, json!({"op":"restore","path":backup})));
    assert_eq!(call(&e, &h, json!({"op":"search"}))["error"], "locked");
    assert_eq!(call(&e, &new, json!({"op":"search"}))["entries"], json!([]));
    let rotated = ok(call(
        &e,
        &new,
        json!({"op":"rotate","password":"next","keyfile":key}),
    ));
    ok(call(&e, &rotated, json!({"op":"lock"})));
    for pw in ["master", "next"] {
        assert_eq!(
            e.execute(json!({"op":"unlock","path":p,"password":pw}))["ok"],
            false
        );
    }
    let wrong = tmp.path().join("wrong");
    fs::write(&wrong, [21u8; 32]).unwrap();
    assert_eq!(
        e.execute(json!({"op":"unlock","path":p,"password":"next","keyfile":wrong}))["ok"],
        false
    );
    assert!(e.sessions().is_empty());
    ok(e.execute(json!({"op":"unlock","path":p,"password":"next","keyfile":key})));
}

#[test]
fn stale_client_delivery_is_revoked_across_vaults() {
    let tmp = tempdir().unwrap();
    let e = Engine::new();
    let a = open(&e, &tmp.path().join("a.kdbx"), "create");
    let b = open(&e, &tmp.path().join("b.kdbx"), "create");
    let pending = e.sessions();
    let id = &ok(call(
        &e,
        &a,
        json!({"op":"upsert","entry":{"title":"Key","password":"private","kind":"ssh"}}),
    ))["id"];
    let vault = a["vault"].as_str().unwrap();
    let generation = a["generation"].as_u64().unwrap();
    assert_eq!(e.ssh_entries(vault, generation).len(), 1);
    std::thread::scope(|scope| {
        let (notify, ready) = std::sync::mpsc::channel();
        let (release, gate) = std::sync::mpsc::channel();
        let engine = &e;
        scope.spawn(move || {
            let reply = engine.ssh_entries(vault, generation);
            assert!(!reply.is_empty());
            notify.send(()).unwrap();
            gate.recv().unwrap();
            assert!(
                engine
                    .deliver(vault, generation, || panic!("stale delivery"))
                    .is_none()
            );
            assert!(
                engine
                    .deliver_many(&pending, || panic!("stale list"))
                    .is_none()
            );
        });
        ready.recv().unwrap();
        ok(call(&e, &a, json!({"op":"lock"})));
        release.send(()).unwrap();
    });
    assert_eq!(call(&e, &a, json!({"op":"get","id":id}))["error"], "locked");
    assert_eq!(call(&e, &b, json!({"op":"search"}))["entries"], json!([]));
    for op in ["systemLock", "quit", "timeout"] {
        ok(e.execute(json!({"op":op})));
        assert!(e.sessions().is_empty());
        open(&e, &tmp.path().join("b.kdbx"), "unlock");
    }
}

#[test]
fn cancelled_lock_request_leaves_the_vault_open() {
    let tmp = tempdir().unwrap();
    let e = Engine::new();
    let handle = open(&e, &tmp.path().join("demo.kdbx"), "create");
    let request = json!({"op":"lock","vault":handle["vault"],"generation":handle["generation"]});
    // Permit dispatch, then revoke approval before the lock can remove the session.
    let permitted = Cell::new(true);
    assert_eq!(
        e.execute_if(request.clone(), || permitted.replace(false))["error"],
        "locked"
    );
    ok(call(&e, &handle, json!({"op":"status"})));
    ok(e.execute(request));
    assert!(e.sessions().is_empty());
}

#[test]
fn background_polls_cannot_keep_secrets_unlocked() {
    let tmp = tempdir().unwrap();
    let e = Engine::new();
    let path = tmp.path().join("idle.kdbx");
    let h = open(&e, &path, "create");
    let id = &ok(call(
        &e,
        &h,
        json!({"op":"upsert","entry":{"otp":"GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"}}),
    ))["id"];
    ok(call(&e, &h, json!({"op":"lock"})));
    let h = ok(e.execute(json!({"op":"unlock","path":path,"password":"master","timeout":1})));
    for _ in 0..4 {
        std::thread::sleep(std::time::Duration::from_millis(275));
        let _ = call(&e, &h, json!({"op":"status"}));
        let _ = call(&e, &h, json!({"op":"otp","id":id}));
        let _ = call(
            &e,
            &h,
            json!({"op":"passkeyList","origin":"https://example.com","options":{}}),
        );
    }
    assert_eq!(call(&e, &h, json!({"op":"get","id":id}))["error"], "locked");
}

#[test]
fn encrypted_export_import_and_merge_preserve_attachments_and_permissions() {
    let tmp = tempdir().unwrap();
    let e = Engine::new();
    let a = open(&e, &tmp.path().join("a.kdbx"), "create");
    let b = open(&e, &tmp.path().join("b.kdbx"), "create");
    let out = tmp.path().join("backup.kdbx");
    ok(call(
        &e,
        &a,
        json!({"op":"setGroup","path":"Private","search":false,"autoType":false}),
    ));
    let id = &ok(call(
        &e,
        &a,
        json!({"op":"upsert","entry":{"title":"Sample","password":"short","group":"Private"}}),
    ))["id"];
    ok(call(
        &e,
        &a,
        json!({"op":"addAttachment","id":id,"name":"data.bin","data":"AAECA/8="}),
    ));
    ok(call(&e, &a, json!({"op":"export","path":out})));
    let fresh = Engine::new();
    let recovered = open(&fresh, &out, "unlock");
    assert_eq!(
        ok(call(
            &fresh,
            &recovered,
            json!({"op":"attachment","id":id,"name":"data.bin"})
        ))["data"],
        "AAECA/8="
    );
    let run = |r| call(&e, &b, r);
    let merge = json!({"op":"merge","path":out,"password":"master"});
    assert_eq!(ok(run(merge.clone()))["count"], 1);
    assert_eq!(ok(run(merge.clone()))["count"], 0);
    assert_eq!(
        ok(run(json!({"op":"get","id":id})))["entry"]["autoType"],
        false
    );
    assert_eq!(
        ok(run(json!({"op":"attachment","id":id,"name":"data.bin"})))["data"],
        "AAECA/8="
    );
    assert_eq!(
        ok(run(json!({"op":"import","path":out,"password":"master"})))["count"],
        1
    );
    assert_eq!(ok(run(json!({"op":"analyze"})))["reused"], 2);
    ok(run(
        json!({"op":"removeAttachment","id":id,"name":"data.bin"}),
    ));
    assert_eq!(run(merge)["error"], "conflict");
    ok(run(json!({"op":"trash","id":id})));
    ok(run(json!({"op":"delete","id":id,"confirm":true})));
    assert_eq!(run(json!({"op":"get","id":id}))["error"], "notFound");
}

#[test]
fn passkeys_are_opaque_and_require_fresh_approval() {
    let tmp = tempdir().unwrap();
    let p = tmp.path().join("auth.kdbx");
    let e = Engine::new();
    let h = open(&e, &p, "create");
    let run = |r| call(&e, &h, r);
    let origin = "https://login.example.com";
    let mut create = json!({"op":"passkeyCreate","origin":origin,"options":{"rp":{"name":"Example","id":"example.com"},"user":{"id":"AQ","name":"ada","displayName":"Ada"},"pubKeyCredParams":[{"type":"public-key","alg":-7}],"challenge":"AAECAwQFBgcICQoLDA0ODw"}});
    assert_eq!(run(create.clone())["ok"], false);
    create["approved"] = json!(true);
    let credential = ok(run(create.clone()))["credential"]["id"].clone();
    assert!(credential.is_string());
    create["options"]["excludeCredentials"] = json!([{"type":"public-key","id":credential}]);
    assert_eq!(run(create)["error"], "excluded");
    let options = json!({"rpId":"example.com","challenge":"AAECAwQFBgcICQoLDA0ODw"});
    let id = ok(run(
        json!({"op":"passkeyList","origin":origin,"options":options}),
    ))["entries"][0]["id"]
        .clone();
    assert!(id.is_string());
    assert_eq!(
        ok(run(json!({"op":"get","id":id})))["entry"]["password"],
        ""
    );
    assert_eq!(
        run(json!({"op":"copy","id":id,"field":"password"}))["ok"],
        false
    );
    assert_eq!(
        run(json!({"op":"upsert","entry":{"id":id,"kind":"login"}}))["ok"],
        false
    );
    assert!(
        e.entries(
            h["vault"].as_str().unwrap(),
            h["generation"].as_u64().unwrap()
        )
        .is_empty()
    );
    ok(run(json!({"op":"lock"})));
    let h = open(&e, &p, "unlock");
    let mut get = json!({"op":"passkeyGet","origin":origin,"options":options,"id":id});
    assert_eq!(call(&e, &h, get.clone())["ok"], false);
    get["approved"] = json!(true);
    assert_eq!(
        ok(call(&e, &h, get.clone()))["credential"]["id"],
        credential
    );
    let backup = tmp.path().join("before-delete.kdbx");
    ok(call(&e, &h, json!({"op":"export","path":backup})));
    ok(call(&e, &h, json!({"op":"trash","id":id})));
    assert_eq!(call(&e, &h, get.clone())["ok"], false);
    ok(call(&e, &h, json!({"op":"restoreEntry","id":id})));
    assert_eq!(
        ok(call(&e, &h, get.clone()))["credential"]["id"],
        credential
    );
    ok(call(&e, &h, json!({"op":"trash","id":id})));
    ok(call(&e, &h, json!({"op":"delete","id":id,"confirm":true})));
    assert_eq!(call(&e, &h, get.clone())["ok"], false);
    let h = open(&e, &backup, "unlock");
    assert_eq!(
        ok(call(&e, &h, get.clone()))["credential"]["id"],
        credential
    );
    get["origin"] = json!("https://unrelated.example");
    assert_eq!(call(&e, &h, get)["ok"], false);
}

#[test]
fn concurrent_partial_edits_and_protected_kinds() {
    let tmp = tempdir().unwrap();
    let path = tmp.path().join("edits.kdbx");
    let e = Engine::new();
    let h = open(&e, &path, "create");
    let run = |r| call(&e, &h, r);
    let id = ok(run(
        json!({"op":"upsert","entry":{"title":"Old","kind":"ssh","password":"synthetic private"}}),
    ))["id"]
        .clone();
    std::thread::scope(|scope| {
        scope.spawn(|| {
            ok(run(
                json!({"op":"upsert","entry":{"id":id,"title":"Changed"}}),
            ))
        });
        scope.spawn(|| {
            ok(run(
                json!({"op":"upsert","entry":{"id":id,"favorite":true}}),
            ))
        });
    });
    let entry = ok(run(json!({"op":"get","id":id})))["entry"].clone();
    assert_eq!(entry["title"], "Changed");
    assert_eq!(entry["favorite"], true);
    assert_eq!(entry["password"], "synthetic private");
    assert_eq!(
        run(json!({"op":"upsert","entry":{"id":id,"kind":"login"}}))["ok"],
        false
    );
    assert!(
        e.entries(
            h["vault"].as_str().unwrap(),
            h["generation"].as_u64().unwrap()
        )
        .is_empty()
    );
    ok(run(json!({"op":"lock"})));
    let h = open(&e, &path, "unlock");
    assert_eq!(
        ok(call(&e, &h, json!({"op":"get","id":id})))["entry"]["kind"],
        "ssh"
    );
}

#[test]
fn revoked_dispatch_cannot_open_publish_or_deliver() {
    use std::cell::Cell;
    let e = Engine::new();
    let tmp = tempdir().unwrap();
    let p = tmp.path().join("guarded.kdbx");
    let mut request = json!({"op":"create","path":p,"password":"master"});
    let permitted = Cell::new(true);
    let revoke = || permitted.replace(false);
    assert_eq!(e.execute_if(request.clone(), revoke)["error"], "locked");
    assert!(!p.exists());
    let h = ok(e.execute(request.clone()));
    let original = fs::read(&p).unwrap();
    permitted.set(true);
    let mut edit = h.clone();
    edit["op"] = json!("upsert");
    edit["entry"] = json!({"title":"discard"});
    assert_eq!(e.execute_if(edit, revoke)["error"], "locked");
    assert!(fs::read(&p).unwrap() == original);
    assert_eq!(
        ok(call(&e, &h, json!({"op":"search"})))["entries"],
        json!([])
    );
    ok(call(&e, &h, json!({"op":"lock"})));
    request["op"] = json!("unlock");
    permitted.set(true);
    assert_eq!(e.execute_if(request, revoke)["error"], "locked");
    assert!(e.sessions().is_empty());
}

#[test]
fn connectors_receive_only_required_fields() {
    let e = Engine::new();
    let tmp = tempdir().unwrap();
    let h = open(&e, &tmp.path().join("scoped.kdbx"), "create");
    for kind in ["login", "ssh"] {
        ok(call(
            &e,
            &h,
            json!({"op":"upsert","entry":{
                "kind":kind,"title":"Demo","username":"owner","password":"synthetic",
                "notes":"private note","vendor":"private metadata","otp":"GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                "fields":[{"name":"Vaulta.agent","value":"true"},{"name":"Vaulta.recovery","value":"private recovery"},{"name":"team","value":"Engineering"}],
                "attachments":[{"name":"secret.bin","data":"AQID"}]
            }}),
        ));
    }
    let (vault, generation) = e.sessions().pop().unwrap();
    let login = e.entries(&vault, generation).remove(0);
    let key = e.ssh_entries(&vault, generation).remove(0);
    for entry in [&login, &key] {
        for name in ["notes", "vendor", "otp", "attachments"] {
            assert!(entry.get(name).is_none(), "{name}");
        }
        assert_eq!(entry["fields"].as_array().unwrap().len(), 1);
    }
    assert_eq!(login["fields"][0]["name"], "team");
    assert_eq!(login["hasOtp"], true);
    assert!(key.get("username").is_none());
    assert_eq!(key["fields"][0]["name"], "Vaulta.agent");
}

#[test]
fn rotation_cannot_use_a_vault_as_its_own_key_file() {
    let e = Engine::new();
    let tmp = tempdir().unwrap();
    let p = tmp.path().join("factor.kdbx");
    let h = open(&e, &p, "create");
    let original = fs::read(&p).unwrap();
    let result = call(&e, &h, json!({"op":"rotate","password":"next","keyfile":p}));
    assert_eq!(result["error"], "keyfile");
    assert!(fs::read(&p).unwrap() == original);
    ok(call(&e, &h, json!({"op":"lock"})));
    open(&e, &p, "unlock");
}

#[test]
fn a_backup_from_another_vault_cannot_replace_the_open_vault() {
    let e = Engine::new();
    let tmp = tempdir().unwrap();
    let p = tmp.path().join("one.kdbx");
    let q = tmp.path().join("two.kdbx");
    let a = open(&e, &p, "create");
    let b = open(&e, &q, "create");
    ok(call(&e, &a, json!({"op":"upsert","entry":{"title":"one"}})));
    ok(call(&e, &b, json!({"op":"upsert","entry":{"title":"two"}})));
    let path = ok(call(&e, &a, json!({"op":"backups"})))["paths"][0].clone();
    fs::copy(&q, path.as_str().unwrap()).unwrap();
    let original = fs::read(&p).unwrap();
    let result = call(&e, &a, json!({"op":"restore","path":path}));
    assert_eq!(result["error"], "verification");
    assert!(fs::read(&p).unwrap() == original);
    assert_eq!(
        ok(call(&e, &a, json!({"op":"search"})))["entries"][0]["title"],
        "one"
    );
    assert_eq!(
        ok(call(&e, &b, json!({"op":"search"})))["entries"][0]["title"],
        "two"
    );
}

#[test]
fn a_stale_editor_cannot_overwrite_a_newer_password_or_attachment() {
    let e = Engine::new();
    let tmp = tempdir().unwrap();
    let path = tmp.path().join("edits.kdbx");
    let h = open(&e, &path, "create");
    let run = |request| call(&e, &h, request);
    let id = ok(run(
        json!({"op":"upsert","entry":{"title":"Demo","password":"old"}}),
    ))["id"]
        .clone();
    let mut draft = ok(run(json!({"op":"get","id":id})))["entry"].clone();
    draft["title"] = json!("Draft");
    let (vault, generation) = e.sessions().pop().unwrap();
    let selected = e.entries(&vault, generation).remove(0);
    ok(run(
        json!({"op":"upsert","entry":{"id":id,"password":"new"}}),
    ));
    ok(run(
        json!({"op":"addAttachment","id":id,"name":"memo.bin","data":"AQID"}),
    ));
    assert_eq!(
        run(json!({"op":"upsert","entry":draft}))["error"],
        "conflict"
    );
    assert_eq!(
        run(
            json!({"op":"upsert","entry":{"id":id,"password":"stale","editVersion":selected["editVersion"]}})
        )["error"],
        "conflict"
    );
    let mut fresh = ok(run(json!({"op":"get","id":id})))["entry"].clone();
    assert_eq!(fresh["title"], "Demo");
    assert_eq!(fresh["password"], "new");
    assert_eq!(fresh["attachments"][0]["data"], "AQID");
    assert!(fresh["editVersion"].is_string());
    fresh["title"] = json!("Saved");
    ok(run(json!({"op":"upsert","entry":fresh})));
    let bytes = fs::read(&path).unwrap();
    let db = vault_kdbx::Database::open(&bytes, "master", None).unwrap();
    let saved = db.entries().unwrap().remove(0);
    assert_eq!(saved["title"], "Saved");
    assert!(saved.get("editVersion").is_none());
}

#[test]
fn search_projection_tracks_changes_and_dies_with_the_session() {
    let e = Engine::new();
    let tmp = tempdir().unwrap();
    let path = tmp.path().join("search.kdbx");
    let h = open(&e, &path, "create");
    let run = |request| call(&e, &h, request);
    let id = ok(run(json!({"op":"upsert","entry":{
        "title":"Before","urls":["https://one.example","https://two.example"],
        "notes":"hidden","password":"hidden",
        "fields":[{"name":"hidden","value":"hidden","protected":true}],
        "attachments":[{"name":"hidden.bin","data":"AQID"}]
    }})))["id"]
        .clone();
    let search = |query: &str| run(json!({"op":"search","query":query}));
    assert_eq!(ok(search("hidden"))["entries"], json!([]));
    assert_eq!(ok(search("two.example"))["entries"][0]["id"], id);
    ok(run(
        json!({"op":"upsert","entry":{"id":id,"title":"After","urls":[]}}),
    ));
    assert_eq!(ok(search("two.example"))["entries"], json!([]));
    assert_eq!(ok(search("Before"))["entries"], json!([]));
    assert_eq!(ok(search("After"))["entries"][0]["id"], id);
    ok(run(json!({"op":"lock"})));
    open(&e, &path, "unlock");
    assert_eq!(search("After")["error"], "locked");
}

#[test]
fn duplicate_unlock_is_denied_before_credentials_are_processed() {
    let e = Engine::new();
    let tmp = tempdir().unwrap();
    let path = tmp.path().join("one.kdbx");
    let other = tmp.path().join("two.kdbx");
    let h = open(&e, &path, "create");
    let b = open(&e, &other, "create");
    // A duplicate unlock must never wait inside key-file loading or KDF
    // until after the original session was explicitly locked.
    let request = json!({"op":"unlock","path":tmp.path().join("./one.kdbx"),"password":"master","keyfile":tmp.path().join("missing")});
    assert_eq!(e.execute(request.clone())["error"], "alreadyOpen");
    ok(call(&e, &h, json!({"op":"lock"})));
    assert_eq!(e.execute(request)["error"], "keyfile");
    let next = open(&e, &path, "unlock");
    assert_ne!(next["vault"], h["vault"]);
    assert_eq!(
        ok(call(&e, &b, json!({"op":"search"})))["entries"],
        json!([])
    );
}

#[test]
fn each_saved_edit_returns_its_current_revision() {
    let e = Engine::new();
    let tmp = tempdir().unwrap();
    let h = open(&e, &tmp.path().join("version.kdbx"), "create");
    let run = |r| call(&e, &h, r);
    let first = ok(run(json!({"op":"upsert","entry":{"title":"first"}})));
    assert!(first["editVersion"].is_string());
    let second = ok(run(
        json!({"op":"upsert","entry":{"title":"second","id":first["id"],"editVersion":first["editVersion"]}}),
    ));
    assert_ne!(first["editVersion"], second["editVersion"]);
    assert_eq!(
        ok(run(json!({"op":"get","id":first["id"]})))["entry"]["editVersion"],
        second["editVersion"]
    );
}

#[test]
fn unsupported_cipher_and_kdf_leave_source_untouched() {
    use std::os::unix::fs::MetadataExt;
    let dir = tempdir().unwrap();
    let path = dir.path().join("input.kdbx");
    let e = Engine::new();
    let h = open(&e, &path, "create");
    ok(call(&e, &h, json!({"op":"lock"})));
    let valid = fs::read(&path).unwrap();
    // C02: saved and reopened with KeepassXCR 0.3.1 (experiments/kdbx).
    // KdbxFile::new(Database::new("Synthetic".into())), V4_1, CipherId::Twofish,
    // default Argon2id, password "master" only. The other cases alter headers only.
    for input in [
        include_bytes!("fixtures/twofish-4.1.kdbx.bin").to_vec(),
        unsupported_header(&valid, true, false),
        unsupported_header(&valid, false, true),
        unsupported_header(&valid, true, true),
    ] {
        fs::write(&path, &input).unwrap();
        let before = fs::metadata(&path).unwrap();
        let result = e.execute(json!({"op":"unlock","path":path,"password":"master"}));
        assert_eq!(result["ok"], false);
        assert_eq!(result["error"], "unsupported");
        assert!(e.sessions().is_empty());
        let after = fs::metadata(&path).unwrap();
        assert_eq!(after.ino(), before.ino());
        assert_eq!(after.modified().unwrap(), before.modified().unwrap());
        assert!(fs::read(&path).unwrap() == input);
        // Backups would create a sibling directory beside the source.
        assert_eq!(fs::read_dir(dir.path()).unwrap().count(), 1);
    }
}

#[test]
fn encrypted_export_preserves_every_shared_and_same_name_attachment() {
    let dir = tempdir().unwrap();
    let output = tempdir().unwrap();
    let path = dir.path().join("input.kdbx");
    let copy = output.path().join("export.kdbx");
    let e = Engine::new();
    let h = open(&e, &path, "create");
    let mut expected = vec![];
    for (group, files) in [
        (
            "Team/A",
            json!([
                {"name":"same.bin","mime":"application/octet-stream","data":"AP8Q"},
                {"name":"common.txt","mime":"text/plain","data":"SGVsbG8="},
                {"name":"empty.txt","mime":"text/plain","data":""}
            ]),
        ),
        (
            "Team/B",
            json!([
                {"name":"same.bin","mime":"application/octet-stream","data":"BAUGBw=="},
                {"name":"공유.bin","mime":"application/octet-stream","data":"SGVsbG8="}
            ]),
        ),
        (
            "Team/C",
            json!([
                {"name":"same.bin","mime":"application/octet-stream","data":"AP8Q"},
                {"name":"common.txt","mime":"text/plain","data":"SGVsbG8="}
            ]),
        ),
    ] {
        let id = ok(call(
            &e,
            &h,
            json!({"op":"upsert","entry":{"title":"Demo","group":group,"attachments":files}}),
        ))["id"]
            .clone();
        expected.push((id, group, files));
    }
    ok(call(&e, &h, json!({"op":"trash","id":expected[2].0})));
    ok(call(&e, &h, json!({"op":"export","path":copy})));
    assert!(fs::read(&path).unwrap() == fs::read(&copy).unwrap());
    drop(e);
    drop(dir);
    let recovered = Engine::new();
    let h = open(&recovered, &copy, "unlock");
    let run = |r| ok(call(&recovered, &h, r));
    assert_eq!(
        run(json!({"op":"search"}))["entries"]
            .as_array()
            .unwrap()
            .len(),
        2
    );
    let trash = run(json!({"op":"search","trash":true}));
    assert_eq!(trash["entries"].as_array().unwrap().len(), 1);
    assert_eq!(trash["entries"][0]["id"], expected[2].0);
    for (id, group, files) in expected {
        let entry = run(json!({"op":"get","id":id}))["entry"].clone();
        assert_eq!(entry["id"], id);
        assert_eq!(entry["group"], group);
        assert_eq!(entry["attachments"], files);
        for file in files.as_array().unwrap() {
            let restored = run(json!({"op":"attachment","id":id,"name":file["name"]}));
            assert_eq!(restored["mime"], file["mime"]);
            // Exact canonical Base64 equality also checks the byte count and contents.
            assert_eq!(restored["data"], file["data"]);
        }
    }
}

#[test]
fn killed_composite_rotation_recovers_previous_backup() {
    if let Ok(boundary) = std::env::var("VAULTA_TEST_ROTATE_BOUNDARY") {
        rotate_until_boundary(&boundary);
        panic!("rotation checkpoint was not reached");
    }
    for boundary in ["before", "after"] {
        let dir = tempdir().unwrap();
        let path = dir.path().join("rotation.kdbx");
        let old = dir.path().join("old.key");
        let new = dir.path().join("new.key");
        fs::write(&old, [31u8; 32]).unwrap();
        fs::write(&new, [32u8; 32]).unwrap();
        let e = Engine::new();
        let h =
            ok(e.execute(json!({"op":"create","path":path,"password":"previous","keyfile":old})));
        let id = ok(call(
            &e,
            &h,
            json!({"op":"upsert","entry":{"title":"Before","password":"fixture"}}),
        ))["id"]
            .clone();
        drop(e);
        let prior = fs::read(&path).unwrap();
        kill_rotating_child(dir.path(), boundary);
        let was_replaced = boundary == "after";
        assert_eq!(fs::read(&path).unwrap() != prior, was_replaced);
        let e = Engine::new();
        let unlock = |password: &str, key: &Path| {
            e.execute(json!({"op":"unlock","path":path,"password":password,"keyfile":key}))
        };
        let (good_pw, good_key, bad_pw, bad_key) = if was_replaced {
            ("next", &new, "previous", &old)
        } else {
            ("previous", &old, "next", &new)
        };
        for request in [
            unlock(bad_pw, bad_key),
            unlock(bad_pw, good_key),
            unlock(good_pw, bad_key),
        ] {
            assert_eq!(request["ok"], false);
        }
        let current = ok(unlock(good_pw, good_key));
        assert_eq!(
            ok(call(&e, &current, json!({"op":"get","id":id})))["entry"]["title"],
            "Before"
        );
        let backup = ok(call(&e, &current, json!({"op":"backups"})))["paths"][0].clone();
        assert!(fs::read(backup.as_str().unwrap()).unwrap() == prior);
        let recovered = if was_replaced {
            // A post-rename backup is an independent vault under its old factors.
            let copy = dir.path().join("recovered.kdbx");
            fs::copy(backup.as_str().unwrap(), &copy).unwrap();
            ok(e.execute(json!({"op":"unlock","path":copy,"password":"previous","keyfile":old})))
        } else {
            ok(call(
                &e,
                &current,
                json!({"op":"upsert","entry":{"id":id,"title":"Later"}}),
            ));
            let restored = ok(call(&e, &current, json!({"op":"restore","path":backup})));
            assert!(fs::read(&path).unwrap() == prior);
            restored
        };
        let entry = ok(call(&e, &recovered, json!({"op":"get","id":id})))["entry"].clone();
        assert_eq!(entry["title"], "Before");
        assert_eq!(entry["password"], "fixture");
    }
}

fn unsupported_header(valid: &[u8], cipher: bool, kdf: bool) -> Vec<u8> {
    const AES: u128 = 0x31c1f2e6_bf71_4350_be58_05216afc5aff;
    const TWOFISH: u128 = 0xad68f29f_576f_4bb9_a36a_d47af965346c;
    const ARGON2ID: u128 = 0x9e298b19_56db_4773_b23d_fc3ec6f0a1e6;
    let mut bytes = valid.to_vec();
    for (enabled, source, target) in [(cipher, AES, TWOFISH), (kdf, ARGON2ID, u128::MAX)] {
        if enabled {
            let start = bytes
                .windows(16)
                .position(|w| w == source.to_be_bytes())
                .unwrap();
            bytes[start..start + 16].copy_from_slice(&target.to_be_bytes());
        }
    }
    assert!(bytes != valid);
    bytes
}

fn rotate_until_boundary(boundary: &str) {
    use std::os::unix::fs::MetadataExt;
    assert!(matches!(boundary, "before" | "after"));
    let token = std::env::var("VAULTA_TEST_ROTATE_RUN").unwrap();
    assert_eq!(fs::read_to_string("run-id").unwrap(), token);
    let path = Path::new("rotation.kdbx");
    let inode = path.metadata().unwrap().ino();
    let e = Engine::new();
    let h =
        ok(e.execute(json!({"op":"unlock","path":path,"password":"previous","keyfile":"old.key"})));
    let request = json!({"op":"rotate","password":"next","keyfile":"new.key","vault":h["vault"],"generation":h["generation"]});
    let store = vault_store::Store::open(path).unwrap().0;
    let count = store.backups().unwrap().len();
    // The guarded publication predicate runs once before rename and again
    // before returning a new generation. Freeze only the disposable child.
    e.execute_if(request, || {
        let published = path.metadata().unwrap().ino() != inode;
        if published == (boundary == "after") && store.backups().unwrap().len() > count {
            fs::File::create_new("ready").unwrap();
            std::thread::sleep(std::time::Duration::from_secs(30));
            std::process::exit(77);
        }
        true
    });
}

fn kill_rotating_child(dir: &Path, boundary: &str) {
    use std::{
        os::unix::process::ExitStatusExt,
        process::{Command, Stdio},
        time::{Duration, Instant},
    };
    let token = uuid::Uuid::new_v4().to_string();
    fs::write(dir.join("run-id"), &token).unwrap();
    let mut child = Command::new(std::env::current_exe().unwrap())
        .args([
            "--exact",
            "killed_composite_rotation_recovers_previous_backup",
        ])
        .env("VAULTA_TEST_ROTATE_BOUNDARY", boundary)
        .env("VAULTA_TEST_ROTATE_RUN", token)
        .current_dir(dir)
        .stdout(Stdio::null())
        .spawn()
        .unwrap();
    let deadline = Instant::now() + Duration::from_secs(20);
    while !dir.join("ready").is_file() {
        assert!(
            child.try_wait().unwrap().is_none(),
            "child exited before checkpoint {boundary}"
        );
        if Instant::now() >= deadline {
            let _ = child.kill();
            let _ = child.wait();
            panic!("rotation timeout {boundary}");
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    child.kill().unwrap();
    assert_eq!(child.wait().unwrap().signal(), Some(9));
}

#[test]
fn editable_copy_is_unavailable_for_native_files_and_revoked_sessions() {
    let tmp = tempdir().unwrap();
    let path = tmp.path().join("native.kdbx");
    let dest = tmp.path().join("copy.kdbx");
    let e = Engine::new();
    let h = open(&e, &path, "create");
    let copy = json!({"op":"createEditableCopy","path":dest});
    assert_eq!(h["canCreateEditableCopy"], false);
    assert_eq!(call(&e, &h, copy.clone())["error"], "readOnly");
    ok(call(&e, &h, json!({"op":"lock"})));
    let ro = ok(e.execute(json!({"op":"unlock","path":path,"password":"master","readOnly":true})));
    assert_eq!(ro["canCreateEditableCopy"], false);
    assert_eq!(call(&e, &ro, copy.clone())["error"], "readOnly");
    assert_eq!(call(&e, &h, copy)["error"], "locked");
    assert!(!dest.exists());
}
