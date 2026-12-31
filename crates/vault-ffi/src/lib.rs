//! The only component that owns an Engine is the desktop service. IPC clients
//! cannot submit arbitrary core requests or resolve their own approvals.
mod browser;
mod cli;
#[cfg(test)]
use browser::origin;
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, AtomicU64, Ordering::SeqCst},
        mpsc,
    },
    time::{Duration, Instant},
};
use uuid::Uuid;
use vault_core::Engine;
use vault_ipc::{Reply, Server};

uniffi::setup_scaffolding!();

type Session = (String, u64);
type Decision = Result<(), &'static str>;

enum ApprovalScope<'a> {
    Any,
    Session(&'a Session),
    OnlySession(&'a Session),
}

fn denied(error: &str) -> Value {
    json!({"ok":false,"error":error})
}
struct Pending {
    id: String,
    summary: String,
    ssh: bool,
    decision: mpsc::Sender<u32>,
    sessions: Vec<Session>,
}
struct Pairing {
    token: String,
    session: Session,
    valid: Arc<AtomicBool>,
}
impl Drop for Pairing {
    fn drop(&mut self) {
        self.valid.store(false, SeqCst);
    }
}

#[derive(Default)]
struct Access {
    pending: Option<Pending>,
    pairs: HashMap<String, Pairing>,
    unpaired: u64,
}

#[derive(Default)]
struct Broker {
    engine: Engine,
    access: Mutex<Access>,
    revision: AtomicU64,
}
impl Broker {
    fn revision(&self) -> u64 {
        self.revision.load(SeqCst)
    }
    fn ask(
        &self,
        pid: i32,
        detail: String,
        ssh: bool,
        scope: ApprovalScope<'_>,
        permitted: impl Fn(&Access) -> bool,
    ) -> u32 {
        // Do not abbreviate approval details or allow line breaks / bidi controls
        // to rewrite the prompt. Only one live, non-replayable decision at a time.
        if detail.len() > 600
            || detail.chars().any(|c| {
                c.is_control() || matches!(c,'\u{202a}'..='\u{202e}'|'\u{2066}'..='\u{2069}')
            })
        {
            return 0;
        }
        let id = Uuid::new_v4().to_string();
        let (tx, rx) = mpsc::channel();
        {
            let mut access = self.access.lock().unwrap();
            if access.pending.is_some() || !permitted(&access) {
                return 0;
            }
            let sessions = self.engine.sessions();
            let session_allowed = match scope {
                ApprovalScope::Any => true,
                ApprovalScope::Session(session) => sessions.contains(session),
                ApprovalScope::OnlySession(session) => {
                    sessions.as_slice() == std::slice::from_ref(session)
                }
            };
            if !session_allowed {
                return 0;
            }
            access.pending = Some(Pending {
                id: id.clone(),
                summary: format!("Process {pid}\n{detail}"),
                ssh,
                decision: tx,
                sessions,
            });
        }
        let deadline = Instant::now() + Duration::from_secs(45);
        let result = loop {
            let remaining = deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() {
                break 0;
            }
            match rx.recv_timeout(remaining.min(Duration::from_millis(100))) {
                Ok(decision) => break decision,
                Err(mpsc::RecvTimeoutError::Disconnected) => break 0,
                Err(mpsc::RecvTimeoutError::Timeout) => {
                    if !permitted(&self.access.lock().unwrap()) {
                        break 0;
                    }
                }
            }
        };
        let mut access = self.access.lock().unwrap();
        if access.pending.as_ref().is_some_and(|p| p.id == id) {
            access.pending = None
        }
        if permitted(&access) { result } else { 0 }
    }
    fn cancel(&self, disconnect: bool) {
        let mut access = self.access.lock().unwrap();
        self.revision.fetch_add(1, SeqCst);
        access.pending = None;
        if disconnect {
            access.pairs.clear();
        }
    }
    fn handle(&self, pid: i32, req: Value, out: &mut Reply) {
        let result = if req["op"] == "browser" {
            self.browser(pid, &req, out)
        } else {
            self.cli(pid, &req, out)
        };
        if let Err(error) = result {
            out.send(denied(error))
        }
    }
    fn send(&self, session: &Session, value: Value, out: &mut Reply) -> Decision {
        self.engine
            .deliver(&session.0, session.1, || out.send(value))
            .ok_or("locked")
    }
}

struct Backend(Arc<Broker>);
impl ssh_agent::Backend for Backend {
    fn revision(&self) -> u64 {
        self.0.revision()
    }
    fn sessions(&self) -> Vec<Session> {
        self.0.engine.sessions()
    }
    fn entries(&self, vault: &str, generation: u64) -> Vec<Value> {
        self.0.engine.ssh_entries(vault, generation)
    }
    fn approve(
        &self,
        pid: i32,
        fingerprint: &str,
        title: &str,
        session: &Session,
        revision: u64,
    ) -> u32 {
        self.0.ask(
            pid,
            format!("SSH signing • {title} • {fingerprint}"),
            true,
            ApprovalScope::Session(session),
            |_| self.revision() == revision,
        )
    }
    fn deliver(&self, sessions: &[Session], send: impl FnOnce()) {
        let _guard = self.0.access.lock().unwrap();
        self.0.engine.deliver_many(sessions, send);
    }
}

#[derive(Default)]
struct Listeners {
    ipc: Option<Server>,
    ssh: Option<ssh_agent::Agent>,
}
#[derive(uniffi::Object, Default)]
pub struct VaultService {
    broker: Arc<Broker>,
    listeners: Mutex<Listeners>,
}
impl Drop for VaultService {
    fn drop(&mut self) {
        self.broker.cancel(false);
        self.broker.engine.execute(json!({"op":"lockAll"}));
    }
}

#[uniffi::export]
impl VaultService {
    #[uniffi::constructor]
    pub fn new() -> Arc<Self> {
        Arc::new(Self::default())
    }
    pub fn execute(&self, request: String) -> String {
        let Ok(req) = serde_json::from_str::<Value>(&request) else {
            return denied("invalid").to_string();
        };
        if matches!(
            req["op"].as_str(),
            Some(
                "lock"
                    | "lockAll"
                    | "quit"
                    | "systemLock"
                    | "timeout"
                    | "sleep"
                    | "rotate"
                    | "restore"
            )
        ) {
            self.broker.cancel(false);
        }
        self.broker.engine.execute(req).to_string()
    }
    pub fn start_connectors(&self) -> String {
        let mut listeners = self.listeners.lock().unwrap();
        let Ok(dir) = vault_ipc::runtime_dir() else {
            return denied("unavailable").to_string();
        };
        if listeners.ipc.is_none() {
            listeners.ipc = self.bind_ipc(&dir).ok();
        }
        if listeners.ipc.is_some() && listeners.ssh.is_none() {
            listeners.ssh =
                ssh_agent::Agent::bind(&dir.join("agent.sock"), Backend(self.broker.clone())).ok();
        }
        json!({"ipc":listeners.ipc.is_some(),"ssh":listeners.ssh.is_some()}).to_string()
    }
    pub fn pending_approval(&self) -> String {
        let mut access = self.broker.access.lock().unwrap();
        if access
            .pending
            .as_ref()
            .is_some_and(|p| p.sessions != self.broker.engine.sessions())
        {
            access.pending = None;
        }
        match &access.pending {
            Some(p) => json!({"id":p.id,"summary":p.summary,"ssh":p.ssh}).to_string(),
            None => String::new(),
        }
    }
    pub fn resolve_approval(&self, id: String, decision: u32) {
        let mut access = self.broker.access.lock().unwrap();
        if access.pending.as_ref().is_some_and(|p| p.id == id) {
            let p = access.pending.take().unwrap();
            let allowed = (decision == 1 || (decision == 2 && p.ssh))
                && p.sessions == self.broker.engine.sessions();
            let _ = p.decision.send(if allowed { decision } else { 0 });
        }
    }
    pub fn revoke_all(&self) {
        self.broker.cancel(true);
    }
}

#[cfg(test)]
mod tests;

impl VaultService {
    pub fn bind_ipc(&self, dir: &std::path::Path) -> std::io::Result<Server> {
        let broker = self.broker.clone();
        Server::bind(dir, move |pid, req, out| broker.handle(pid, req, out))
    }
}
