//! Only the authenticated browser broker supplies origins and approvals.
//! Records occupy the native protected password field, never client output.
use crate::{Result, database_error, required, session::Session};
use serde_json::{Value, json};
use uuid::Uuid;
use vault_kdbx::Database;
use vault_passkeys::{authenticate, excluded, matches, register};

impl Session {
    pub fn passkey_create(&self, db: &mut Database, r: &Value) -> Result<Value> {
        if r["approved"] != true {
            return Err("denied");
        }
        let origin = required(r, "origin")?;
        let options = &r["options"];
        for e in db.entries_without_attachments().map_err(database_error)? {
            if e["kind"] == "passkey"
                && e["trashed"] == false
                && excluded(origin, options, required(&e, "password")?)
            {
                return Err("excluded");
            }
        }
        let (record, credential) = register(origin, options, true).map_err(|_| "invalidPasskey")?;
        let mut entry = json!({
            "id":Uuid::new_v4().to_string(),
            "title":origin,"username":required(&options["user"],"name")?,
            "urls":[origin],"kind":"passkey"
        });
        entry["password"] = Value::String(record);
        db.upsert(entry).map_err(database_error)?;
        Ok(json!({"credential":credential}))
    }

    pub fn passkey_read(&self, r: &Value, sign: bool) -> Result<Value> {
        if sign && r["approved"] != true {
            return Err("denied");
        }
        let origin = required(r, "origin")?;
        let options = &r["options"];
        let mut entries = vec![];
        for e in self
            .visible()?
            .into_iter()
            .filter(|e| e["kind"] == "passkey")
        {
            let record = required(&e, "password")?;
            if !matches(origin, options, record) {
                continue;
            }
            if sign {
                if r["id"] == e["id"] {
                    let credential = authenticate(origin, options, true, record)
                        .map_err(|_| "invalidPasskey")?;
                    return Ok(json!({"credential":credential}));
                }
            } else {
                entries.push(json!({"id":e["id"],"title":e["title"],"username":e["username"],"kind":"passkey"}));
            }
        }
        if sign {
            return Err("notFound");
        }
        Ok(json!({"entries":entries}))
    }
}
