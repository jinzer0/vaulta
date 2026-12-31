use ov_kdbx::{CompositeKey, model::*, vault};
use vault_kdbx::{Database, Error};

fn open_with_metadata(value: &str) -> Result<Database, Error> {
    let mut doc = vault::create_kdbx("synthetic", 1234).unwrap();
    doc.header.kdf = vault::aes_kdf(1000).unwrap();
    let mut item = Entry::new(vault::new_uuid().unwrap(), 1234);
    item.strings
        .push(StringField::new("Vaulta.Metadata.v1", value, true));
    doc.root.entries.push(item);
    let bytes = ov_kdbx::write(&doc, &CompositeKey::new().with_password("fixture")).unwrap();
    Database::open(&bytes, "fixture", None)
}

#[test]
fn duplicate_metadata_keys_cannot_silently_replace_values() {
    for json in [
        r#"{"extra":{"name":"private","name":"replacement"}}"#,
        r#"{"extra":{"extension":[{"name":"private","\u006eame":"replacement"}]}}"#,
        r#"{"fieldTypes":{"private":"link","private":"text"}}"#,
    ] {
        let error = open_with_metadata(json).err().expect("duplicate metadata");
        assert_eq!(error, Error::Corrupt);
        assert!(!format!("{error:?} {error}").contains("private"));
    }
}

#[test]
fn equal_keys_in_distinct_metadata_objects_are_preserved() {
    let values = r#"[{"name":"first","n":null},{"name":"second","n":[-1,2,3.5,true]}]"#;
    let db = open_with_metadata(&format!(r#"{{"extra":{{"extension":{values}}}}}"#)).unwrap();
    assert_eq!(
        db.entries().unwrap()[0]["extension"],
        serde_json::from_str::<serde_json::Value>(values).unwrap()
    );
}
