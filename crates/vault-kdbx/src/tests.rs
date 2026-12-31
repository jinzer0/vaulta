use super::*;
use ov_kdbx::CompositeKey;
use serde_json::json;
#[test]
fn compatibility_gates_and_parameter_matrix() {
    let key = CompositeKey::new().with_password("fixture");
    let mut doc = vault::create_kdbx("synthetic", 1234).unwrap();
    doc.header.kdf = vault::aes_kdf(1000).unwrap();
    let native = ov_kdbx::write(&doc, &key).unwrap();
    let mut external = Database::open(&native, "fixture", None).unwrap();
    assert!(!external.writable());
    assert_eq!(external.encode("fixture", None), Err(Error::ReadOnly));
    assert_eq!(external.upsert(json!({})), Err(Error::ReadOnly));
    doc.meta.generator = "Vaulta/1".to_owned();
    for minor in [0, 1] {
        doc.header.version.minor = minor;
        for cipher in [Cipher::Aes256Cbc, Cipher::ChaCha20] {
            doc.header.cipher = cipher;
            for kdf in [
                vault::aes_kdf(1000).unwrap(),
                vault::argon2_kdf(Argon2Type::Id, 1 << 20, 2, 1).unwrap(),
                vault::argon2_kdf(Argon2Type::D, 1 << 20, 2, 1).unwrap(),
            ] {
                doc.header.kdf = kdf;
                let input = receipt::write(&mut doc, &key).unwrap();
                let mut db = Database::open(&input, "fixture", None).unwrap();
                let bytes = db.encode("fixture", None).unwrap();
                assert_ne!(input, bytes);
                assert_eq!(ov_kdbx::peek_header(&bytes).unwrap(), doc.header);
                assert!(Database::open(&bytes, "fixture", None).unwrap() == db);
            }
        }
    }
    let mut future = native;
    future[8] = 2;
    assert!(matches!(
        Database::open(&future, "fixture", None),
        Err(Error::Unsupported)
    ));
}

#[test]
fn edit_preserves_extension_history_and_native_fields() {
    let key = CompositeKey::new().with_password("fixture");
    let mut doc = vault::create_kdbx("synthetic", 1234).unwrap();
    doc.meta.generator = "Vaulta/1".to_owned();
    let mut item = Entry::new(vault::new_uuid().unwrap(), 1234);
    item.strings
        .push(StringField::new("passkey", "sample", true));
    item.strings
        .push(StringField::new("ref", "{REF:T@I:1234}", false));
    item.unknown.push(XmlElement {
        name: "SomeExtension".into(),
        attributes: vec![("test".to_owned(), "a".to_owned())],
        text: "test".to_owned(),
        children: vec![],
    });
    vault::set_custom_data(&mut item.custom_data, "extension", "value", None);
    item.history.push(item.clone());
    doc.root.entries.push(item.clone());
    let mut db = Database::open(&receipt::write(&mut doc, &key).unwrap(), "fixture", None).unwrap();
    let mut edit = db.entries().unwrap().remove(0);
    edit["title"] = json!("new");
    db.upsert(edit).unwrap();
    let after = ov_kdbx::read(&db.encode("fixture", None).unwrap(), &key).unwrap();
    let edited = &after.root.entries[0];
    assert_eq!(edited.history, item.history);
    assert_eq!(edited.custom_data, item.custom_data);
    assert_eq!(edited.unknown, item.unknown);
    assert_eq!(edited.field("passkey"), item.field("passkey"));
    assert_eq!(edited.field("ref"), item.field("ref"));
}

#[test]
fn extension_cannot_override_native_fields() {
    let mut item = Entry::new(fresh().unwrap(), 1234);
    for value in [
        r#"{"extra":{"trashed":false}}"#,
        r#"{"extra":{"id":"fake"}}"#,
        r#"{"newAttribute":123}"#,
    ] {
        ov_kdbx::entries::set_field(&mut item, "Vaulta.Metadata.v1", value, true);
        let mut doc = vault::create_kdbx("synthetic", 1234).unwrap();
        doc.root.entries.push(item.clone());
        assert!(record::validate(&doc).is_err());
    }
}

#[test]
fn search_never_materializes_attachments_or_protected_values() {
    let mut db = Database::create().unwrap();
    db.upsert(json!({"title":"Public","urls":["https://example.org","https://second.example"]}))
        .unwrap();
    db.upsert(json!({
        "title":"secret title","username":"secret username","password":"secret password",
        "urls":["https://secret.example"],"otp":"secret seed","notes":"secret notes",
        "fields":[{"name":"custom","value":"secret value","protected":true}],
        "attachments":[{"name":"secret.bin","data":"AQID"}],
        "other":"secret extra"
    }))
    .unwrap();
    let item = &mut db.document.root.entries[1];
    for f in &mut item.strings {
        f.protected = true;
    }
    // Poison a reference after normal validation. Search and unrelated
    // lookups should never dereference the binary for this record.
    item.binaries[0].index = u32::MAX;
    let rows = db.search_rows().unwrap();
    assert_eq!(rows.len(), 2);
    assert!(!rows[1].to_string().contains("secret"));
    assert_eq!(rows[1]["hasOtp"], true);
    assert_eq!(rows[0]["urls"][1], "https://second.example");
    let id = rows[0]["id"].as_str().unwrap();
    assert_eq!(db.entry(id, true).unwrap()["title"], "Public");
    let other = rows[1]["id"].as_str().unwrap();
    assert!(db.entry(other, false).is_ok());
    assert_eq!(db.entry(other, true), Err(Error::Corrupt));
}

#[test]
fn editable_copy_preserves_external_document_and_unchanged_fields() {
    let key = CompositeKey::new().with_password("fixture");
    for minor in [0, 1] {
        let mut doc = vault::create_kdbx("synthetic", 1234).unwrap();
        doc.header.version.minor = minor;
        doc.header.kdf = vault::aes_kdf(1000).unwrap();
        doc.meta.generator = "KeePassXC".into();
        vault::set_custom_data(&mut doc.meta.custom_data, "custom", "test", None);
        let mut item = Entry::new(fresh().unwrap(), 1234);
        item.strings = vec![
            StringField::new("UserName", "before", true),
            StringField::new("passkey", "xmlns", true),
            StringField::new("Password", "synthetic", false),
            StringField::new("otp", "placeholder", false),
        ];
        item.unknown.push(XmlElement {
            name: "Extension".into(),
            attributes: vec![("flag".into(), "yes".into())],
            text: "preserved".into(),
            children: vec![],
        });
        item.binaries.push(BinaryRef {
            name: "one.bin".into(),
            index: 1,
        });
        doc.binaries.push(Binary {
            data: zeroize::Zeroizing::new(vec![42]),
            protected: true,
        });
        doc.binaries.push(Binary {
            data: zeroize::Zeroizing::new(vec![42]),
            protected: false,
        });
        item.history.push(item.clone());
        doc.root.entries.push(item);
        let bytes = ov_kdbx::write(&doc, &key).unwrap();
        let source = Database::open(&bytes, "fixture", None).unwrap();
        assert!(source.can_create_editable_copy());
        let mut copy = source.editable_copy().unwrap();
        assert!(!source.writable() && copy.writable() && !copy.can_create_editable_copy());
        assert!(source.document == doc);
        doc.meta.generator = GENERATOR.into();
        assert!(copy.document == doc);
        let mut edit = copy.entries().unwrap().remove(0);
        edit["username"] = json!("after");
        copy.upsert(edit).unwrap();
        let reopened =
            Database::open(&copy.encode("fixture", None).unwrap(), "fixture", None).unwrap();
        assert!(reopened == copy);
        let actual = &reopened.document.root.entries[0];
        let expected = &mut doc.root.entries[0];
        expected.times.last_modification = actual.times.last_modification;
        ov_kdbx::entries::set_field(expected, "UserName", "after", true);
        expected
            .strings
            .push(actual.field("Vaulta.Metadata.v1").unwrap().clone());
        assert!(reopened.document == doc);
    }
}

#[test]
fn external_copy_rejects_attributes_lost_by_the_model() {
    let mut doc = vault::create_kdbx("synthetic", 1234).unwrap();
    doc.header.kdf = vault::aes_kdf(1000).unwrap();
    let mut item = Entry::new(fresh().unwrap(), 1234);
    item.unknown.push(XmlElement {
        name: "History".into(),
        attributes: vec![("vendor".into(), "preserve".into())],
        text: String::new(),
        children: vec![],
    });
    doc.root.entries.push(item);
    let bytes = ov_kdbx::write(&doc, &CompositeKey::new().with_password("fixture")).unwrap();
    let source = Database::open(&bytes, "fixture", None).unwrap();
    assert!(!source.can_create_editable_copy());
    assert!(matches!(source.editable_copy(), Err(Error::ReadOnly)));
}

#[test]
fn copy_rejects_unaccounted_data() {
    let key = CompositeKey::new().with_password("fixture");
    let mut doc = vault::create_kdbx("synthetic", 1234).unwrap();
    doc.header.kdf = vault::aes_kdf(1000).unwrap();
    for scenario in 0..7 {
        let mut changed = doc.clone();
        match scenario {
            0 => changed.header.unknown_fields.push((99, vec![1])),
            1 => vault::set_custom_data(
                &mut changed.meta.custom_data,
                "Vaulta.Document.v1",
                "vendor value",
                None,
            ),
            2 => changed
                .root
                .groups
                .push(Group::new(fresh().unwrap(), "Bad/Path", 1234)),
            4 => changed.root.uuid = Uuid::nil(),
            5 => changed.meta.recycle_bin_uuid = Some(changed.root.uuid),
            6 => changed.root.entries.push(Entry::new(Uuid::nil(), 1234)),
            _ => {}
        }
        let mut bytes = ov_kdbx::write(&changed, &key).unwrap();
        if scenario == 3 {
            bytes.push(1);
        }
        let source = Database::open(&bytes, "fixture", None).unwrap();
        assert!(!source.can_create_editable_copy());
    }
}
