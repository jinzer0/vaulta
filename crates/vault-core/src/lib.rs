//! Trusted app-side API. Connectors must authenticate, authorize and project
//! requests first, then use deliver() at the final synchronous send boundary.
#![forbid(unsafe_code)]
mod entries;
mod passkeys;
mod session;

use serde_json::{Value, json};
use session::Session;
use std::{
    collections::{BTreeMap, BTreeSet},
    path::PathBuf,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};
use uuid::Uuid;

type Result<T> = std::result::Result<T, &'static str>;

fn required<'a>(r: &'a Value, key: &str) -> Result<&'a str> {
    r[key].as_str().filter(|v| !v.is_empty()).ok_or("invalid")
}

fn database_error(e: vault_kdbx::Error) -> &'static str {
    use vault_kdbx::Error::*;
    match e {
        Invalid => "invalid",
        Unsupported => "unsupported",
        Unlock => "unlock",
        Corrupt => "corrupt",
        ReadOnly => "readOnly",
        NotFound => "notFound",
    }
}

struct Slot {
    generation: u64,
    path: PathBuf,
    read_only: bool,
    can_create_editable_copy: bool,
    last_activity: Instant,
    timeout: Duration,
    session: Arc<Mutex<Session>>,
}
impl Slot {
    fn info(&self, id: &str) -> Value {
        json!({
            "vault":id, "generation":self.generation, "readOnly":self.read_only,
            "canCreateEditableCopy":self.can_create_editable_copy
        })
    }
}

#[derive(Default)]
struct Registry {
    slots: BTreeMap<String, Slot>,
    opening: BTreeSet<PathBuf>,
    epoch: u64,
    next: u64,
}
impl Registry {
    fn expire(&mut self) {
        self.slots
            .retain(|_, s| s.last_activity.elapsed() < s.timeout);
    }
    fn valid(&self, id: &str, generation: u64) -> bool {
        self.slots
            .get(id)
            .is_some_and(|s| s.generation == generation)
    }
}

pub struct Engine {
    registry: Arc<Mutex<Registry>>,
}
impl Default for Engine {
    fn default() -> Self {
        Self::new()
    }
}
impl Engine {
    pub fn new() -> Self {
        let registry = Arc::new(Mutex::new(Registry::default()));
        let weak = Arc::downgrade(&registry);
        // Drop expired vaults even if the app and all connectors are idle.
        std::thread::spawn(move || {
            loop {
                std::thread::sleep(Duration::from_secs(1));
                let Some(r) = weak.upgrade() else { break };
                let Ok(mut guard) = r.lock() else { break };
                guard.expire();
            }
        });
        Self { registry }
    }
    fn registry(&self) -> Result<std::sync::MutexGuard<'_, Registry>> {
        let mut r = self.registry.lock().map_err(|_| "locked")?;
        r.expire();
        Ok(r)
    }
    pub fn sessions(&self) -> Vec<(String, u64)> {
        self.registry()
            .map(|r| {
                r.slots
                    .iter()
                    .map(|(id, s)| (id.clone(), s.generation))
                    .collect()
            })
            .unwrap_or_default()
    }
    pub fn active(&self, vault: &str, generation: u64) -> bool {
        self.registry().is_ok_and(|r| r.valid(vault, generation))
    }

    /// Holds the revocation lock only during the send, never while asking for
    /// consent. The closure must be bounded and must not re-enter the engine.
    pub fn deliver<T>(&self, vault: &str, generation: u64, f: impl FnOnce() -> T) -> Option<T> {
        let r = self.registry().ok()?;
        r.valid(vault, generation).then(f)
    }
    /// Keep the single-vault selection valid until the pairing token is delivered.
    pub fn deliver_only<T>(
        &self,
        vault: &str,
        generation: u64,
        f: impl FnOnce() -> T,
    ) -> Result<T> {
        let r = self.registry()?;
        if !r.valid(vault, generation) {
            return Err("locked");
        }
        if r.slots.len() != 1 {
            return Err("denied");
        }
        Ok(f())
    }

    pub fn deliver_many<T>(&self, sessions: &[(String, u64)], f: impl FnOnce() -> T) -> Option<T> {
        let r = self.registry().ok()?;
        sessions.iter().all(|(v, g)| r.valid(v, *g)).then(f)
    }

    /// Trusted in-process connector matching only. Never serialize this list
    /// directly to a client. Background enumeration doesn't extend inactivity.
    pub fn entries(&self, vault: &str, generation: u64) -> Vec<Value> {
        self.connector_entries(vault, generation, |kind| {
            matches!(kind, "login" | "card" | "identity" | "address" | "otp")
        })
    }

    pub fn ssh_entries(&self, vault: &str, generation: u64) -> Vec<Value> {
        self.connector_entries(vault, generation, |kind| kind == "ssh")
    }

    fn connector_entries(
        &self,
        vault: &str,
        generation: u64,
        eligible: impl Fn(&str) -> bool,
    ) -> Vec<Value> {
        let session = self.registry().ok().and_then(|r| {
            let slot = r.slots.get(vault)?;
            (slot.generation == generation).then(|| slot.session.clone())
        });
        let Some(s) = session else { return vec![] };
        let Ok(guard) = s.lock() else { return vec![] };
        if !self.active(vault, generation) {
            return vec![];
        }
        let entries = guard
            .visible()
            .unwrap_or_default()
            .into_iter()
            .filter_map(|mut entry| {
                let kind = entry["kind"].as_str()?;
                if !eligible(kind) {
                    return None;
                }
                let ssh = kind == "ssh";
                let include_password = matches!(kind, "ssh" | "login");
                entry["fields"].as_array_mut()?.retain(|f| {
                    let Some(name) = f["name"].as_str() else {
                        return false;
                    };
                    if ssh {
                        matches!(name, "Vaulta.agent" | "Vaulta.certificate")
                    } else {
                        !name.starts_with("Vaulta.")
                    }
                });
                if !ssh {
                    entry["editVersion"] = json!(guard.edit_version);
                    entry["hasOtp"] =
                        json!(entry["otp"].as_str().is_some_and(|otp| !otp.is_empty()));
                }
                entry.as_object_mut()?.retain(|name, _| {
                    matches!(
                        name.as_str(),
                        "id" | "title" | "kind" | "trashed" | "fields"
                    ) || (include_password && name == "password")
                        || (!ssh
                            && matches!(
                                name.as_str(),
                                "username" | "urls" | "hasOtp" | "editVersion"
                            ))
                });
                Some(entry)
            })
            .collect();
        self.deliver(vault, generation, || entries)
            .unwrap_or_default()
    }

    pub fn execute(&self, request: Value) -> Value {
        self.execute_if(request, || true)
    }

    /// Recheck connector approval before dispatch, publication and return.
    /// This predicate can run under the registry lock. It must be nonblocking
    /// and never call back into the engine.
    pub fn execute_if(&self, request: Value, permitted: impl Fn() -> bool) -> Value {
        match self.run(&request, permitted) {
            Ok(mut output) => {
                output["ok"] = json!(true);
                output
            }
            Err(error) => json!({"ok":false,"error":error}),
        }
    }
    fn run(&self, req: &Value, permitted: impl Fn() -> bool) -> Result<Value> {
        if !permitted() {
            return Err("locked");
        }
        let op = required(req, "op")?;
        match op {
            "create" | "unlock" => return self.open(req, op == "create", permitted),
            "sleep" | "systemLock" | "timeout" | "quit" | "lockAll" => {
                let mut r = self.registry()?;
                r.epoch += 1;
                r.slots.clear();
                return Ok(json!({}));
            }
            "status" if req["vault"].is_null() => {
                let r = self.registry()?;
                let vaults: Vec<_> = r
                    .slots
                    .iter()
                    .map(|(id, s)| {
                        let mut info = s.info(id);
                        info["path"] = json!(s.path.to_str());
                        info
                    })
                    .collect();
                return Ok(json!({"vaults":vaults}));
            }
            _ => {}
        }
        let id = req["vault"].as_str().ok_or("locked")?;
        let (session, generation) = {
            let mut r = self.registry()?;
            let s = r.slots.get(id).ok_or("locked")?;
            if op == "status" && req.get("generation").is_none() {
                return Ok(s.info(id));
            }
            if req["generation"].as_u64() != Some(s.generation) {
                return Err("locked");
            }
            if op == "status" {
                return Ok(s.info(id));
            }
            if op == "lock" {
                if !permitted() {
                    return Err("locked");
                }
                r.slots.remove(id);
                return Ok(json!({}));
            }
            (s.session.clone(), s.generation)
        };
        // No registry lock while waiting for the per-vault queue or doing
        // slow I/O. A lock event can revoke an in-flight result immediately.
        let mut s = session.lock().map_err(|_| "locked")?;
        if !self.active(id, generation) || !permitted() {
            return Err("locked");
        }
        let response = s.run(op, req, || {
            self.registry()
                .ok()
                .filter(|r| r.valid(id, generation) && permitted())
        });
        let mut r = self.registry()?;
        if !r.valid(id, generation) {
            return Err("locked");
        }
        if response == Err("durability") {
            r.slots.remove(id);
            return Err("durability");
        }
        let reset = matches!(op, "rotate" | "restore");
        if !permitted() {
            // A revocation after rename cannot undo a committed rotation.
            // Drop the old handle even if its replacement cannot be returned.
            if reset && response.is_ok() {
                r.slots.remove(id);
            }
            return Err("locked");
        }
        let value = response?;
        if reset {
            r.next += 1
        }
        let next = r.next;
        let slot = r.slots.get_mut(id).ok_or("locked")?;
        // Display countdowns periodically refresh without user activity.
        if !matches!(op, "otp" | "passkeyList") {
            slot.last_activity = Instant::now();
        }
        if reset {
            slot.generation = next;
            return Ok(slot.info(id));
        }
        Ok(value)
    }

    fn open(&self, req: &Value, create: bool, permitted: impl Fn() -> bool) -> Result<Value> {
        let epoch = self.registry()?.epoch;
        let timeout = match req.get("timeout") {
            None => 300,
            Some(t) => t.as_u64().filter(|v| *v > 0).ok_or("invalid")?,
        };
        let path = PathBuf::from(required(req, "path")?);
        // Reserve the canonical name before reading credentials. Otherwise a
        // second unlock can finish after a lock and silently recreate the slot.
        // Keep the original path for Store's no-follow checks.
        let name = if create && !path.exists() {
            let absolute = std::path::absolute(&path).map_err(|_| "invalidPath")?;
            absolute
                .parent()
                .ok_or("invalidPath")?
                .canonicalize()
                .map_err(|_| "invalidPath")?
                .join(absolute.file_name().ok_or("invalidPath")?)
        } else {
            path.canonicalize().map_err(|_| "invalidPath")?
        };
        {
            let mut r = self.registry()?;
            if r.epoch != epoch {
                return Err("locked");
            }
            if r.slots.values().any(|s| s.path == name) || !r.opening.insert(name.clone()) {
                return Err("alreadyOpen");
            }
        }
        let opened = Session::open(req, &path, create, || {
            self.registry()
                .ok()
                .filter(|r| r.epoch == epoch && permitted())
        })
        .and_then(|s| {
            let path = path.canonicalize().map_err(|_| "invalidPath")?;
            Ok((s, path))
        });
        let mut r = self.registry()?;
        r.opening.remove(&name);
        if r.epoch != epoch || !permitted() {
            return Err("locked");
        }
        let (s, path) = opened?;
        if r.slots.values().any(|slot| slot.path == path) {
            return Err("alreadyOpen");
        }
        r.next += 1;
        let id = Uuid::new_v4().to_string();
        let slot = Slot {
            path,
            generation: r.next,
            read_only: s.read_only,
            can_create_editable_copy: s.can_create_editable_copy,
            last_activity: Instant::now(),
            timeout: Duration::from_secs(timeout),
            session: Arc::new(Mutex::new(s)),
        };
        let info = slot.info(&id);
        r.slots.insert(id, slot);
        Ok(info)
    }
}
