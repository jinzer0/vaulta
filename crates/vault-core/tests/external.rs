//! Product compatibility and write guards. External tools are opt-in. Files are temporary.
#[path = "../../../experiments/kdbx/src/isolated.rs"]
mod isolated;
use ov_kdbx::{
    entries::set_field,
    model::{Database, Entry, XmlElement},
};
use serde_json::{Value, json};
use std::{env, fs, io::Write, path::Path, process::Stdio};
use vault_core::Engine;

const PASSWORD: &str = "vaulta-synthetic-only";
const OTP: &str = "otpauth://totp/demo?secret=JBSWY3DPEHPK3PXP";

fn team_entry(db: &Database) -> &Entry {
    &db.root
        .groups
        .iter()
        .find(|g| g.name == "Team")
        .unwrap()
        .entries[0]
}

fn fields() -> Value {
    // Synthetic field representations only. No passkey operation or reference resolution.
    json!([
        {"name":"Reference","kind":"text","protected":false,"value":"{REF:U@T:Demo}"},
        {"name":"Recovery","kind":"concealed","protected":true,"value":"fixture-code"},
        {"name":"Enabled","kind":"boolean","protected":false,"value":"true"},
        {"name":"Profile","kind":"link","protected":false,"value":"https://example.invalid/profile"},
        {"name":"KPEX_PASSKEY_RELYING_PARTY","kind":"text","protected":false,"value":"example.invalid"},
        {"name":"KPEX_PASSKEY_PRIVATE_KEY_PEM","kind":"concealed","protected":true,"value":"synthetic-marker"}
    ])
}

fn attachments() -> Value {
    json!([
        {"name":"raw.bin","mime":"application/octet-stream","data":"AP9AKg=="},
        {"name":"note.txt","mime":"text/plain","data":"SGVsbG8="}
    ])
}

fn assert_fixture(entry: &Value, username: &str) {
    assert_eq!(entry["group"], "Team");
    assert_eq!(entry["username"], username);
    assert_eq!(entry["password"], "fixture-secret");
    assert_eq!(entry["otp"], OTP);
    // External clients may sort custom fields and attachment references.
    for (key, expected) in [("fields", fields()), ("attachments", attachments())] {
        let actual = entry[key].as_array().unwrap();
        let expected = expected.as_array().unwrap();
        assert_eq!(actual.len(), expected.len());
        for item in expected {
            assert!(actual.contains(item), "{key} mismatch for {}", item["name"]);
        }
    }
}

// Compare decoded files directly, independently of the product's projection,
// editable_copy() and receipt implementation.
fn assert_copy(mut incoming: Database, mut copy: Database) {
    const RECEIPT: &str = "Vaulta.Document.v1";
    assert_eq!(copy.meta.generator, "Vaulta/1");
    incoming.meta.generator = copy.meta.generator.clone();
    let count = copy.meta.custom_data.len();
    for db in [&mut incoming, &mut copy] {
        db.meta.custom_data.retain(|item| item.key != RECEIPT);
    }
    assert_eq!(copy.meta.custom_data.len() + 1, count);
    assert!(
        incoming == copy,
        "editable copy changed the external document"
    );
}

#[test]
#[ignore = "requires KEEPASSXC_CLI or MACPASS_PROBE, run scripts/compatibility.sh"]
fn external_edit_is_readable_and_never_overwritten() {
    let xc = env::var_os("KEEPASSXC_CLI");
    let kit = env::var_os("MACPASS_PROBE");
    assert!(xc.is_some() || kit.is_some());
    for (is_xc, tool) in [(true, xc), (false, kit)] {
        let Some(tool) = tool else { continue };
        for composite in [false, true] {
            let temp = tempfile::tempdir().unwrap();
            let key = temp.path().join("factor.keyx");
            fs::write(&key, [45; 32]).unwrap();
            let path = temp.path().join("source.kdbx");
            let edited = temp.path().join("edited.kdbx");
            let mut open = json!({"op":"create","path":path,"password":PASSWORD});
            if composite {
                open["keyfile"] = json!(key);
            }
            let core = Engine::new();
            let handle = core.execute(open.clone());
            assert_eq!(handle["ok"], true);
            let request = |h: &Value, mut r: Value| {
                r["vault"] = h["vault"].clone();
                r["generation"] = h["generation"].clone();
                core.execute(r)
            };
            let add = request(
                &handle,
                json!({"op":"upsert","entry":{
                    "kind":"login","group":"Team","title":"Demo","username":"sample","password":"fixture-secret",
                    "otp":OTP, "fields":fields(), "attachments":attachments()
                }}),
            );
            assert_eq!(add["ok"], true);
            assert_eq!(request(&handle, json!({"op":"lock"}))["ok"], true);
            let credentials = ov_kdbx::vault::password_credentials(
                Some(PASSWORD),
                composite.then_some(&[45; 32]),
            );
            let decode =
                |file: &Path| ov_kdbx::read(&fs::read(file).unwrap(), &credentials).unwrap();
            let edit = |input: &Path, output: &Path, username: &str| {
                let profile = tempfile::tempdir().unwrap();
                let mut cmd = isolated::isolated_command(&tool, profile.path());
                if is_xc {
                    fs::copy(input, output).unwrap();
                    cmd.args(["edit", "-q", "-u", username]);
                    if composite {
                        cmd.arg("-k").arg(&key);
                    }
                    let mut child = cmd
                        .arg(output)
                        .arg("Team/Demo")
                        .stdin(Stdio::piped())
                        .spawn()
                        .unwrap();
                    writeln!(child.stdin.take().unwrap(), "{PASSWORD}").unwrap();
                    assert!(child.wait().unwrap().success());
                } else {
                    cmd.arg(input).arg(output).arg(username);
                    if composite {
                        cmd.arg(&key);
                    }
                    assert!(cmd.status().unwrap().success());
                }
            };
            let source = decode(&path);
            assert_eq!(source.header.version.major, 4);
            assert_eq!(source.header.version.minor, 1);
            edit(&path, &edited, "changed");
            let incoming = decode(&edited);
            assert_eq!(team_entry(&incoming).uuid, team_entry(&source).uuid);
            assert!(team_entry(&incoming).field("otp").unwrap().protected);
            if is_xc {
                assert!(
                    team_entry(&incoming)
                        .history
                        .iter()
                        .any(|h| h.field_text("UserName") == "sample")
                );
            }
            let original = fs::read(&edited).unwrap();
            open["op"] = json!("unlock");
            open["path"] = json!(edited);
            let new = core.execute(open.clone());
            assert_eq!(
                new["ok"], true,
                "tool XC = {is_xc}, key = {composite}, error = {}",
                new["error"]
            );
            assert_eq!(new["readOnly"], true);
            let detail = request(&new, json!({"op":"get","id":add["id"]}));
            assert_fixture(&detail["entry"], "changed");
            assert_eq!(
                request(&new, json!({"op":"trash","id":add["id"]}))["ok"],
                false
            );
            assert_eq!(
                new["canCreateEditableCopy"], true,
                "XC = {is_xc}, key = {composite}"
            );
            let dest = temp.path().join("copy.kdbx");
            let copy = json!({"op":"createEditableCopy","path":dest});
            assert_eq!(
                request(&new, json!({"op":"createEditableCopy","path":edited}))["error"],
                "alreadyExists"
            );
            // Revoke approval at the guarded publication, after dispatch and
            // encoding have succeeded. No file or implicit session may survive.
            let checks = std::cell::Cell::new(0);
            let mut revoked = copy.clone();
            revoked["vault"] = new["vault"].clone();
            revoked["generation"] = new["generation"].clone();
            let result = core.execute_if(revoked, || {
                checks.set(checks.get() + 1);
                checks.get() <= 3
            });
            assert_eq!(result["error"], "locked");
            assert!(!dest.exists());
            assert_eq!(core.sessions().len(), 1);
            let result = request(&new, copy);
            assert_eq!(
                result["ok"], true,
                "XC = {is_xc}, key = {composite}, error = {}",
                result["error"]
            );
            assert_eq!(core.sessions().len(), 1);
            assert_copy(incoming.clone(), decode(&dest));
            let mut reopen = open.clone();
            reopen["path"] = json!(dest);
            if composite {
                let mut missing = reopen.clone();
                missing["keyfile"] = Value::Null;
                assert_eq!(core.execute(missing)["ok"], false);
            }
            let writable = core.execute(reopen.clone());
            assert_eq!(writable["readOnly"], false);
            assert_eq!(writable["canCreateEditableCopy"], false);
            let get = json!({"op":"get","id":add["id"]});
            let from_copy = request(&writable, get.clone());
            assert_fixture(&from_copy["entry"], "changed");
            let change = json!({"op":"upsert","entry":{"id":add["id"],"username":"copy-only"}});
            assert_eq!(request(&writable, change.clone())["ok"], true);
            assert_eq!(request(&writable, json!({"op":"lock"}))["ok"], true);
            let reopened = core.execute(reopen);
            let saved = request(&reopened, get.clone());
            assert_fixture(&saved["entry"], "copy-only");
            // Same root UUID and credentials, but the external revision has no
            // write permission. Restoring it must not retain native privileges.
            let snapshots = request(&reopened, json!({"op":"backups"}));
            let snapshot = snapshots["paths"][0].as_str().unwrap();
            let native = fs::read(snapshot).unwrap();
            let before = fs::read(&dest).unwrap();
            fs::write(snapshot, &original).unwrap();
            let restore = json!({"op":"restore","path":snapshot});
            assert_eq!(request(&reopened, restore.clone())["error"], "verification");
            assert!(fs::read(&dest).unwrap() == before);
            let unchanged = request(&reopened, get.clone());
            assert_eq!(unchanged["entry"]["username"], "copy-only");
            assert_eq!(
                unchanged["entry"]["editVersion"],
                saved["entry"]["editVersion"]
            );
            fs::write(snapshot, native).unwrap();
            // Exercise the external reader and writer again using the edited copy.
            let returned = temp.path().join("returned.kdbx");
            let saved_model = decode(&dest);
            assert!(team_entry(&saved_model).history == team_entry(&incoming).history);
            assert!(team_entry(&saved_model).field("otp").unwrap().protected);
            edit(&dest, &returned, "returned");
            let returned_model = decode(&returned);
            let returned_entry = team_entry(&returned_model);
            assert!(returned_entry.field("otp").unwrap().protected);
            if is_xc {
                for name in ["sample", "copy-only"] {
                    assert!(
                        returned_entry
                            .history
                            .iter()
                            .any(|h| h.field_text("UserName") == name)
                    );
                }
            }
            let mut round_trip = open.clone();
            round_trip["path"] = json!(returned);
            let external = core.execute(round_trip);
            assert_eq!(external["readOnly"], true);
            let imported = request(&external, get.clone());
            assert_fixture(&imported["entry"], "returned");
            let restored = request(&reopened, restore);
            assert_eq!(restored["readOnly"], false);
            assert_eq!(restored["canCreateEditableCopy"], false);
            assert_eq!(request(&reopened, get.clone())["error"], "locked");
            assert_eq!(
                request(&restored, get.clone())["entry"]["username"],
                "changed"
            );
            assert_eq!(request(&new, change)["error"], "readOnly");
            assert_eq!(request(&new, get)["entry"]["username"], "changed");
            assert!(fs::read(&edited).unwrap() == original);
            assert_eq!(request(&new, json!({"op":"lock"}))["ok"], true);
            let blocked = temp.path().join("blocked.kdbx");
            let denied = json!({"op":"createEditableCopy","path":blocked});
            assert_eq!(request(&new, denied.clone())["error"], "locked");
            open["readOnly"] = json!(true);
            let restricted = core.execute(open.clone());
            assert_eq!(restricted["canCreateEditableCopy"], false);
            assert_eq!(request(&restricted, denied)["error"], "readOnly");
            assert!(!blocked.exists());
            assert!(fs::read(&edited).unwrap() == original);

            // Neither tool reliably emits unknown XML. Add a supported extension
            // and an archived entry to a separate derivative of each real save.
            // This deliberately invalidates any receipt retained by the client.
            let mut augmented = incoming;
            let item = &mut augmented
                .root
                .groups
                .iter_mut()
                .find(|g| g.name == "Team")
                .unwrap()
                .entries[0];
            let mut older = item.clone();
            older.history.clear();
            set_field(&mut older, "UserName", "archived", false);
            item.history.insert(0, older);
            item.unknown.push(XmlElement {
                name: "FixtureExtension".into(),
                attributes: vec![("format".into(), "one".into())],
                text: "synthetic".into(),
                children: vec![],
            });
            let derivative = temp.path().join("extended.kdbx");
            let extension_copy = temp.path().join("extension-copy.kdbx");
            let bytes = ov_kdbx::write(&augmented, &credentials).unwrap();
            fs::write(&derivative, &bytes).unwrap();
            open["path"] = json!(derivative);
            open["readOnly"] = json!(false);
            let extended = core.execute(open.clone());
            assert_eq!(extended["readOnly"], true);
            assert_eq!(
                request(
                    &extended,
                    json!({"op":"createEditableCopy","path":extension_copy})
                )["ok"],
                true
            );
            assert_copy(augmented.clone(), decode(&extension_copy));
            open["path"] = json!(extension_copy);
            let ext_handle = core.execute(open);
            assert_eq!(
                request(
                    &ext_handle,
                    json!({"op":"upsert","entry":{"id":add["id"],"username":"extended"}})
                )["ok"],
                true
            );
            let modified = decode(&extension_copy);
            assert!(team_entry(&modified).unknown == team_entry(&augmented).unknown);
            assert!(team_entry(&modified).history == team_entry(&augmented).history);
            assert!(fs::read(&derivative).unwrap() == bytes);
            let final_path = temp.path().join("extension-returned.kdbx");
            edit(&extension_copy, &final_path, "final");
            let final_model = decode(&final_path);
            let archived = team_entry(&final_model)
                .history
                .iter()
                .find(|h| h.field_text("UserName") == "archived")
                .unwrap();
            assert_eq!(archived.field_text("otp"), OTP);
            assert!(archived.field("Recovery").unwrap().protected);
            assert_eq!(archived.binaries.len(), 2);
            for attachment in &archived.binaries {
                let expected: &[u8] = match attachment.name.as_str() {
                    "raw.bin" => &[0, 255, 64, 42],
                    "note.txt" => b"Hello",
                    _ => panic!("unexpected archived attachment"),
                };
                assert_eq!(
                    final_model.binaries[attachment.index as usize]
                        .data
                        .as_slice(),
                    expected
                );
            }
            assert!(fs::read(&edited).unwrap() == original);
        }
    }
}

// A known XML container with an unmodelled attribute cannot be rewritten
// losslessly. Unlike the external-client probe, this runs in ordinary CI.
#[test]
fn lossy_history_attribute_blocks_publication() {
    let temp = tempfile::tempdir().unwrap();
    let path = temp.path().join("source.kdbx");
    let dest = temp.path().join("blocked.kdbx");
    let mut db = ov_kdbx::vault::create_kdbx("Synthetic", 1234).unwrap();
    db.header.kdf = ov_kdbx::vault::aes_kdf(1000).unwrap();
    let mut entry = Entry::new(uuid::Uuid::new_v4(), 1234);
    entry.unknown.push(XmlElement {
        name: "History".into(),
        attributes: vec![("vendor".into(), "preserve".into())],
        ..Default::default()
    });
    db.root.entries.push(entry);
    let credentials = ov_kdbx::vault::password_credentials(Some(PASSWORD), None);
    let bytes = ov_kdbx::write(&db, &credentials).unwrap();
    fs::write(&path, &bytes).unwrap();
    let core = Engine::new();
    let opened = core.execute(json!({"op":"unlock","path":path,"password":PASSWORD}));
    assert_eq!(opened["readOnly"], true);
    assert_eq!(opened["canCreateEditableCopy"], false);
    for mut op in [
        json!({"op":"createEditableCopy","path":dest}),
        json!({"op":"upsert","entry":{"title":"blocked"}}),
    ] {
        op["vault"] = opened["vault"].clone();
        op["generation"] = opened["generation"].clone();
        assert_eq!(core.execute(op)["error"], "readOnly");
    }
    assert!(!dest.exists());
    assert!(fs::read(&path).unwrap() == bytes);
}
