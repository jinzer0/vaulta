mod args;
mod output;
mod prompt;
mod request;
#[cfg(test)]
mod tests;

use args::{Cli, Command};
use clap::Parser;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    env,
    ffi::OsString,
    fs,
    io::{self, Read, Write},
    os::unix::fs::DirBuilderExt,
    path::{Path, PathBuf},
    process::ExitCode,
};

#[derive(Clone, Copy)]
enum Error {
    Usage,
    Locked,
    Denied,
    Unavailable,
    Failed,
    Io,
}

impl Error {
    // Diagnostics never format clap arguments, server messages, paths or input.
    fn diagnostic(self) -> (u8, &'static str) {
        match self {
            Self::Usage => (
                2,
                "invalid command, configuration or input; see vaulta --help",
            ),
            Self::Locked => (3, "vault locked or session changed; authenticate again"),
            Self::Denied => (4, "request declined or disallowed"),
            Self::Unavailable => (5, "authenticated app connection unavailable"),
            Self::Failed => (6, "operation failed"),
            Self::Io => (7, "input/output failed"),
        }
    }
}

impl From<io::Error> for Error {
    fn from(_: io::Error) -> Self {
        Self::Io
    }
}
type Result<T> = std::result::Result<T, Error>;

#[derive(Default)]
struct Settings {
    vault: Option<String>,
    config: Option<PathBuf>,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Config {
    vault: String,
}

fn config(path: &Path) -> Result<Config> {
    let file = fs::File::open(path)?;
    if file.metadata()?.len() > 4096 {
        return Err(Error::Usage);
    }
    serde_json::from_reader(file.take(4096)).map_err(|_| Error::Usage)
}

fn save_config(path: &Path, vault: String) -> Result<()> {
    if path.try_exists()? {
        config(path)?;
    }
    let parent = path.parent().ok_or(Error::Usage)?;
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(parent)?;
    let mut file = tempfile::NamedTempFile::new_in(parent)?;
    serde_json::to_writer(&mut file, &Config { vault }).map_err(|_| Error::Io)?;
    file.persist(path).map_err(|_| Error::Io)?;
    Ok(())
}

fn check(response: Value) -> Result<Value> {
    if response["ok"] == true {
        return Ok(response);
    }
    Err(match response["error"].as_str() {
        Some("locked" | "stale") => Error::Locked,
        Some("denied" | "forbidden" | "readOnly" | "cancelled") => Error::Denied,
        Some("unavailable" | "ipc" | "unauthorized" | "authentication") => Error::Unavailable,
        _ => Error::Failed,
    })
}

#[derive(Deserialize, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
struct Session {
    vault: String,
    generation: u64,
    #[serde(default)]
    read_only: bool,
    // Internal only. Revoke in-flight output even when the vault stays open.
    #[serde(default, skip_serializing)]
    approval_revision: u64,
}

impl Session {
    fn bind(&self, req: &mut Value) {
        req["vault"] = json!(self.vault);
        req["generation"] = json!(self.generation);
    }
    fn verify(&self, ipc: &mut impl FnMut(Value) -> Value) -> Result<()> {
        let mut req = json!({"op":"status"});
        self.bind(&mut req);
        let status: Session =
            serde_json::from_value(check(ipc(req))?).map_err(|_| Error::Locked)?;
        if status != *self {
            return Err(Error::Locked);
        }
        Ok(())
    }
}

fn execute(
    cli: Cli,
    settings: Settings,
    input: impl Read,
    mut out: impl Write,
    mut ipc: impl FnMut(Value) -> Value,
) -> Result<()> {
    let command = cli.command;
    let opening = matches!(command, Command::Create { .. } | Command::Unlock { .. });
    let mut active = None;
    if !opening {
        let path = cli.config.or(settings.config);
        let mut selector = cli.vault.or(settings.vault);
        if matches!(command, Command::Status { all: true }) {
            selector = None;
        } else if selector.is_none()
            && let Some(path) = &path
            && path.try_exists()?
        {
            selector = Some(config(path)?.vault);
        }
        let response = check(ipc(json!({"op":"status"})))?;
        let mut sessions: Vec<Session> =
            serde_json::from_value(response["vaults"].clone()).map_err(|_| Error::Failed)?;
        if let Some(vault) = selector {
            sessions.retain(|s| s.vault == vault);
        } else if matches!(command, Command::Status { .. }) {
            writeln!(
                out,
                "{}",
                json!({"locked":sessions.is_empty(),"vaults":sessions})
            )?;
            return Ok(());
        }
        let session = match sessions.len() {
            0 => return Err(Error::Locked),
            1 => sessions.remove(0),
            _ => return Err(Error::Usage),
        };
        match command {
            Command::Status { .. } => {
                writeln!(out, "{}", json!(session))?;
                return Ok(());
            }
            Command::Configure => return save_config(&path.ok_or(Error::Usage)?, session.vault),
            _ => active = Some(session),
        }
    }

    let mut req = request::build(&command, input)?;
    if let Some(session) = &active {
        session.bind(&mut req)
    }
    let reply = check(ipc(req))?;
    let bytes = output::render(&command, reply)?;
    // Lock, rotation and restore intentionally invalidate the old session.
    if matches!(
        command,
        Command::Lock | Command::Rotate(_) | Command::Restore { .. }
    ) {
        active = None;
    }
    // Wait for downstream capacity BEFORE checking the generation. A pipe
    // blocked by a slow consumer must not retain an earlier authorization.
    for chunk in bytes.chunks(4096) {
        #[cfg(not(test))]
        wait_for_output(&io::stdout())?;
        if let Some(session) = &active {
            session.verify(&mut ipc)?
        }
        out.write_all(chunk)?;
        out.flush()?;
    }
    Ok(())
}

fn wait_for_output(output: &impl std::os::fd::AsFd) -> Result<()> {
    use rustix::event::{FdSetElement, Timespec, fd_set_insert, fd_set_num_elements, select};
    use std::os::fd::AsRawFd;

    // Darwin poll reports POLLNVAL for /dev/null, which select can monitor.
    let output = output.as_fd();
    let fd = output.as_raw_fd();
    let nfds = fd.checked_add(1).ok_or(Error::Io)?;
    let mut writable = vec![FdSetElement::default(); fd_set_num_elements(1, nfds)];
    fd_set_insert(&mut writable, fd);
    let timeout = Timespec {
        tv_sec: 2,
        tv_nsec: 0,
    };
    // The borrowed descriptor remains open and the set has space through fd.
    let ready = unsafe { select(nfds, None, Some(&mut writable), None, Some(&timeout)) }
        .map_err(|_| Error::Io)?;
    if ready != 1 {
        return Err(Error::Io);
    }
    Ok(())
}

fn run<T: Into<OsString> + Clone>(
    args: impl IntoIterator<Item = T>,
    settings: Settings,
    input: impl Read,
    mut out: impl Write,
    ipc: impl FnMut(Value) -> Value,
) -> u8 {
    let result = match Cli::try_parse_from(args) {
        Ok(cli) => execute(cli, settings, input, &mut out, ipc),
        Err(err) if !err.use_stderr() => write!(out, "{err}").map_err(Error::from),
        Err(_) => Err(Error::Usage),
    };
    if let Err(error) = result {
        let (code, message) = error.diagnostic();
        let _ = writeln!(io::stderr(), "vaulta: {message}");
        return code;
    }
    0
}

fn main() -> ExitCode {
    let settings = Settings {
        vault: env::var_os("VAULTA_VAULT").map(|v| v.into_string().unwrap_or_default()),
        config: env::var_os("VAULTA_CONFIG")
            .map(PathBuf::from)
            .or_else(|| env::var_os("HOME").map(|h| PathBuf::from(h).join(".vaulta/config.json"))),
    };
    run(
        env::args_os(),
        settings,
        io::stdin().lock(),
        io::stdout().lock(),
        vault_ipc::request,
    )
    .into()
}
