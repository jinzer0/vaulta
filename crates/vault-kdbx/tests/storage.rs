use ov_kdbx::{CompositeKey, model::*};
use serde_json::json;
use vault_kdbx::{Database, Error};

#[test]
fn native_round_trip_and_rekey() {
    let mut db = Database::create().unwrap();
    let entry = json!({
        "id": "0c77ccaa-cafe-4a11-baba-0c77ccaa1234",
        "kind": "login",
        "title": "테스트",
        "username": "alice",
        "password": "secret-fixture",
        "urls": [
            "https://example.org",
            "https://login.example.org"
        ],
        "otp": "otpauth://totp/test?secret=AA",
        "notes": "\n<xml>",
        "tags": [
            "test",
            "dev"
        ],
        "favorite": true,
        "group": "A/B",
        "lastUsed": 123,
        "trashed": false,
        "vendor": {
            "foo": 1
        },
        "fields": [
            {
                "name": "f",
                "kind": "text",
                "value": "plain",
                "protected": false
            },
            {
                "name": "g",
                "kind": "boolean",
                "value": "true",
                "protected": false
            },
            {
                "name": "h",
                "kind": "link",
                "value": "https://example.org",
                "protected": true
            },
            {
                "name": "i",
                "kind": "concealed",
                "value": "secret-fixture",
                "protected": true
            }
        ],
        "attachments": [
            {
                "name": "한글.txt",
                "mime": "text/plain",
                "data": "c2VjcmV0LWZpeHR1cmU="
            },
            {
                "name": "other.bin",
                "mime": "application/octet-stream",
                "data": "AAEC/w=="
            }
        ]
    });
    db.upsert(entry.clone()).unwrap();
    let key = Some(&[42u8; 32][..]);
    let bytes = db.encode("pass", key).unwrap();
    assert!(!bytes.windows(14).any(|s| s == b"secret-fixture"));
    for (pw, k) in [("pass", None), ("no", key), ("pass", Some(&[43u8; 32][..]))] {
        assert!(matches!(Database::open(&bytes, pw, k), Err(Error::Unlock)));
    }
    assert!(Database::open(&bytes, "pass", key).unwrap() == db);
    let mut db = Database::open(&bytes, "pass", key).unwrap();
    assert_eq!(db.entries().unwrap(), vec![entry.clone()]);
    let rotated = db.encode("new", None).unwrap();
    assert!(Database::open(&rotated, "pass", key).is_err());
    let doc = ov_kdbx::read(&rotated, &CompositeKey::new().with_password("new")).unwrap();
    assert_eq!(doc.header.version, KdbxVersion { major: 4, minor: 1 });
    let item = &doc.root.groups[0].groups[0].entries[0];
    assert_eq!(item.binaries.len(), 2);
    assert_eq!(
        &**doc.binaries[item.binaries[1].index as usize].data,
        &[0, 1, 2, 255]
    );
    assert_eq!(item.field_text("Password"), "secret-fixture");
    assert!(item.field("i").unwrap().protected);
    let mut broken = rotated;
    let p = broken.len() - 40;
    broken[p] ^= 1;
    assert!(Database::open(&broken, "new", None).is_err());
}
#[test]
fn groups_trash_and_deletion() {
    let mut db = Database::create().unwrap();
    db.set_group("Team/Sub", Some(false), None).unwrap();
    db.upsert(json!({"title":"x","group":"Team/Sub"})).unwrap();
    db.move_group("Team", "New/Path").unwrap();
    assert!(db.move_group("New", "New/Path/New").is_err());
    assert!(
        db.groups()
            .unwrap()
            .contains(&json!({"path":"New/Path/Sub","search":false,"autoType":null}))
    );
    let mut item = db.entries().unwrap().remove(0);
    assert_eq!(item["group"], "New/Path/Sub");
    item["trashed"] = json!(true);
    db.upsert(item.clone()).unwrap();
    assert_eq!(db.entries().unwrap(), vec![item.clone()]);
    item["trashed"] = json!(false);
    db.upsert(item.clone()).unwrap();
    assert_eq!(db.entries().unwrap(), vec![item.clone()]);
    db.remove(item["id"].as_str().unwrap()).unwrap();
    assert!(db.entries().unwrap().is_empty());
}

#[test]
fn reject_ambiguous_or_unsafe_input() {
    let mut db = Database::create().unwrap();
    for entry in [
        json!({"fields":[{"name":"Password","value":"fake"}]}),
        json!({"attachments":[{"name":"../file","data":"AA=="}]}),
        json!({"group":"a//b"}),
        json!({"attachments":[{"name":"f","data":"?"}]}),
        json!({"tags":["a,b"]}),
        json!({"title":"\u{0}"}),
    ] {
        assert_eq!(db.upsert(entry), Err(Error::Invalid));
    }
    assert!(db.entries().unwrap().is_empty());
    assert!(db.groups().unwrap().is_empty());
}

#[test]
fn shared_binary_survives_edit_and_delete_and_stale_digest_blocks_read() {
    let mut db = Database::create().unwrap();
    let mut a =
        json!({"title":"a","attachments":[{"name":"a.txt","mime":"text/plain","data":"AQID"}]});
    db.upsert(a.clone()).unwrap();
    a["title"] = json!("b");
    db.upsert(a).unwrap();
    let mut first = db.entries().unwrap().remove(0);
    first["title"] = json!("edited");
    db.upsert(first.clone()).unwrap();
    assert_eq!(db.entries().unwrap()[0], first);
    db.remove(first["id"].as_str().unwrap()).unwrap();
    let bytes = db.encode("pass", None).unwrap();
    let key = CompositeKey::new().with_password("pass");
    let mut doc = ov_kdbx::read(&bytes, &key).unwrap();
    assert_eq!(doc.binaries.len(), 1);
    assert_eq!(&**doc.binaries[0].data, &[1, 2, 3]);
    doc.binaries[0].data[0] = 9;
    let stale = ov_kdbx::write(&doc, &key).unwrap();
    assert!(matches!(
        Database::open(&stale, "pass", None),
        Err(Error::Corrupt)
    ));
}

#[test]
fn external_changes_even_when_generator_is_unchanged_block_writes() {
    let mut db = Database::create().unwrap();
    db.upsert(json!({"title":"x","password":"synthetic"}))
        .unwrap();
    let key = CompositeKey::new().with_password("fixture");
    let bytes = db.encode("fixture", None).unwrap();
    let doc = ov_kdbx::read(&bytes, &key).unwrap();
    for mode in 0..4 {
        let mut changed = doc.clone();
        match mode {
            0 => changed.meta.custom_data.clear(),
            1 => ov_kdbx::entries::set_field(
                &mut changed.root.entries[0],
                "Password",
                "external",
                true,
            ),
            2 => changed.root.entries[0].unknown.push(XmlElement {
                name: "Extension".into(),
                text: "test".into(),
                ..Default::default()
            }),
            _ => changed.header.cipher = Cipher::ChaCha20,
        }
        let bytes = ov_kdbx::write(&changed, &key).unwrap();
        let mut foreign = Database::open(&bytes, "fixture", None).unwrap();
        assert_eq!(foreign.entries().unwrap()[0]["title"], "x");
        assert_eq!(foreign.encode("fixture", None), Err(Error::ReadOnly));
    }
}

#[test]
fn restore_follows_renamed_parent_and_preserves_settings() {
    let mut db = Database::create().unwrap();
    db.set_group("Parent/Child", Some(false), Some(false))
        .unwrap();
    db.upsert(json!({"group":"Parent/Child","trashed":true}))
        .unwrap();
    db.move_group("Parent", "Renamed").unwrap();
    let mut entry = db.entries().unwrap().remove(0);
    assert_eq!(entry["group"], "Renamed/Child");
    entry["trashed"] = json!(false);
    db.upsert(entry).unwrap();
    assert_eq!(db.groups().unwrap().len(), 2);
}
