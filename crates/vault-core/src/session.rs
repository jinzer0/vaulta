use crate::{Result, database_error, required};
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    fs::File,
    io::Read,
    path::Path,
    time::{SystemTime, UNIX_EPOCH},
};
use uuid::Uuid;
use vault_kdbx::Database;
use vault_store::{Error as StoreError, Store};
use zeroize::Zeroizing;

struct Credentials {
    password: Zeroizing<String>,
    key: Option<Zeroizing<Vec<u8>>>,
}
impl Credentials {
    fn read(req: &Value) -> Result<Self> {
        let password = Zeroizing::new(required(req, "password")?.to_owned());
        let key = match &req["keyfile"] {
            Value::Null => None,
            Value::String(path) if path.is_empty() => None,
            Value::String(path) => {
                const LIMIT: u64 = 16 * 1024 * 1024;
                if !std::fs::metadata(path).is_ok_and(|m| m.is_file()) {
                    return Err("keyfile");
                }
                let file = File::open(path).map_err(|_| "keyfile")?;
                if !file.metadata().is_ok_and(|m| m.is_file()) {
                    return Err("keyfile");
                }
                let mut bytes = Zeroizing::new(Vec::new());
                file.take(LIMIT + 1)
                    .read_to_end(&mut bytes)
                    .map_err(|_| "keyfile")?;
                if bytes.is_empty() || bytes.len() as u64 > LIMIT {
                    return Err("keyfile");
                }
                // A future save or backup expiration may destroy this factor.
                // Existing composite keys must still work for recovery.
                if matches!(req["op"].as_str(), Some("create" | "rotate"))
                    && Database::has_kdbx_header(&bytes)
                {
                    return Err("keyfile");
                }
                Some(bytes)
            }
            _ => return Err("keyfile"),
        };
        Ok(Self { password, key })
    }
    fn open(&self, bytes: &[u8]) -> Result<Database> {
        Database::open(
            bytes,
            &self.password,
            self.key.as_ref().map(|v| v.as_slice()),
        )
        .map_err(database_error)
    }
    fn encode(&self, db: &mut Database) -> Result<Vec<u8>> {
        db.encode(&self.password, self.key.as_ref().map(|v| v.as_slice()))
            .map_err(database_error)
    }
}

pub(super) fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}
pub(super) struct Session {
    store: Store,
    credentials: Credentials,
    pub read_only: bool,
    pub can_create_editable_copy: bool,
    pub db: Database,
    pub recent: HashMap<String, u64>,
    /// Opaque, in-memory revision for full editor snapshots. A group change
    /// can also invalidate a draft, so the revision covers the whole vault.
    pub edit_version: String,
}

impl Session {
    pub fn open<G>(
        req: &Value,
        path: &Path,
        create: bool,
        active: impl Fn() -> Option<G>,
    ) -> Result<Self> {
        let credentials = Credentials::read(req)?;
        let explicitly_read_only = req
            .get("readOnly")
            .map_or(Ok(false), |v| v.as_bool().ok_or("invalid"))?;
        let (store, db) = if create {
            let mut db = Database::create().map_err(database_error)?;
            let bytes = credentials.encode(&mut db)?;
            if credentials.open(&bytes)? != db {
                return Err("verification");
            }
            if active().is_none() {
                return Err("locked");
            }
            (
                Store::create_guarded(path, &bytes, active).map_err(StoreError::code)?,
                db,
            )
        } else {
            let (store, bytes) = Store::open(path).map_err(StoreError::code)?;
            (store, credentials.open(&bytes)?)
        };
        let read_only = explicitly_read_only || store.is_managed_snapshot() || !db.writable();
        Ok(Self {
            store,
            read_only,
            // An explicit read-only session also forbids deriving a writable copy.
            can_create_editable_copy: !explicitly_read_only
                && db.can_create_editable_copy()
                && !credentials
                    .key
                    .as_ref()
                    .is_some_and(|key| Database::has_kdbx_header(key)),
            credentials,
            db,
            recent: HashMap::new(),
            edit_version: Uuid::new_v4().to_string(),
        })
    }

    fn commit<G>(
        &mut self,
        mut staged: Database,
        new: Option<Credentials>,
        active: impl Fn() -> Option<G>,
    ) -> Result<()> {
        let credentials = new.as_ref().unwrap_or(&self.credentials);
        let bytes = credentials.encode(&mut staged)?;
        if active().is_none() {
            return Err("locked");
        }
        self.store
            .save_guarded(
                &bytes,
                |actual| credentials.open(actual).is_ok_and(|db| db == staged),
                active,
            )
            .map_err(StoreError::code)?;
        self.db = staged;
        self.edit_version = Uuid::new_v4().to_string();
        if let Some(new) = new {
            self.credentials = new
        }
        Ok(())
    }

    pub fn run<G>(&mut self, op: &str, r: &Value, active: impl Fn() -> Option<G>) -> Result<Value> {
        match op {
            "generate" => vault_codes::generate(&r["options"]).map_err(|_| "invalidOptions"),
            "migration" => Ok(
                json!({"uris":vault_codes::migration(required(r,"uri")?).map_err(|_|"invalidMigration")?}),
            ),
            "validateOtp" => {
                vault_codes::otp(required(r, "uri")?, 0).map_err(|_| "invalidOtp")?;
                Ok(json!({}))
            }
            "sshGenerate" | "sshImport" => ssh_agent::dispatch(r, None).map_err(|_| "invalidSsh"),
            "groups" => Ok(json!({"groups":self.groups()?})),
            "search" => self.search(r),
            "passkeyList" | "passkeyGet" => self.passkey_read(r, op == "passkeyGet"),
            "get" | "copy" | "otp" | "attachment" => self.read_entry(op, r),
            "analyze" => self.analyze(),
            "backups" => Ok(json!({"paths":self.store.backups().map_err(StoreError::code)?})),
            "export" => {
                self.store
                    .export_guarded(Path::new(required(r, "path")?), active)
                    .map_err(StoreError::code)?;
                Ok(json!({}))
            }
            "createEditableCopy" => {
                if !self.can_create_editable_copy {
                    return Err("readOnly");
                }
                let path = Path::new(required(r, "path")?);
                let mut copy = self.db.editable_copy().map_err(database_error)?;
                let bytes = self.credentials.encode(&mut copy)?;
                if active().is_none() {
                    return Err("locked");
                }
                let reopened = self.credentials.open(&bytes)?;
                if !reopened.writable() || reopened != copy {
                    return Err("verification");
                }
                self.store
                    .copy_guarded(path, &bytes, active)
                    .map_err(StoreError::code)?;
                Ok(json!({}))
            }
            _ if self.read_only => Err("readOnly"),
            "rotate" => {
                self.commit(self.db.clone(), Some(Credentials::read(r)?), active)?;
                Ok(json!({}))
            }
            "restore" => {
                let mut restored = None;
                self.store
                    .restore_guarded(
                        Path::new(required(r, "path")?),
                        |actual| {
                            restored = self
                                .credentials
                                .open(actual)
                                .ok()
                                .filter(|db| db.writable() && self.db.same_vault(db));
                            restored.is_some()
                        },
                        active,
                    )
                    .map_err(StoreError::code)?;
                self.db = restored.ok_or("verification")?;
                self.edit_version = Uuid::new_v4().to_string();
                self.recent.clear();
                Ok(json!({}))
            }
            _ => {
                // Mutations never touch the active model before verified replacement.
                let mut candidate = self.db.clone();
                let mut response = match op {
                    "passkeyCreate" => self.passkey_create(&mut candidate, r)?,
                    "setGroup" => {
                        let flag = |v: &Value| {
                            if v.is_null() {
                                Ok(None)
                            } else {
                                v.as_bool().map(Some).ok_or("invalid")
                            }
                        };
                        candidate
                            .set_group(
                                required(r, "path")?,
                                flag(&r["search"])?,
                                flag(&r["autoType"])?,
                            )
                            .map_err(database_error)?;
                        json!({})
                    }
                    "moveGroup" => {
                        candidate
                            .move_group(required(r, "from")?, required(r, "to")?)
                            .map_err(database_error)?;
                        json!({})
                    }
                    "import" | "merge" => {
                        let (_, bytes) = Store::open(Path::new(required(r, "path")?))
                            .map_err(StoreError::code)?;
                        let source = Credentials::read(r)?.open(&bytes)?;
                        self.import(&mut candidate, source, op == "merge")?
                    }
                    "upsert" | "trash" | "restoreEntry" | "delete" | "addAttachment"
                    | "removeAttachment" | "touch" => self.edit(&mut candidate, op, r)?,
                    _ => return Err("unknownOperation"),
                };
                self.commit(candidate, None, active)?;
                if op == "upsert" {
                    response["editVersion"] = json!(self.edit_version);
                }
                Ok(response)
            }
        }
    }
}
