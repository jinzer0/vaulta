use clap::{Args, Parser, Subcommand};
use std::path::PathBuf;

#[derive(Parser)]
#[command(
    name = "vaulta",
    version,
    about = "Use the running Vaulta app via authenticated local IPC"
)]
pub struct Cli {
    /// Select a session handle (overrides VAULTA_VAULT and config).
    #[arg(long, global = true)]
    pub vault: Option<String>,
    /// JSON config (overrides VAULTA_CONFIG and ~/.vaulta/config.json).
    #[arg(long, global = true)]
    pub config: Option<PathBuf>,
    #[command(subcommand)]
    pub command: Command,
}

#[derive(Args)]
pub struct Credentials {
    #[arg(long)]
    pub keyfile: Option<PathBuf>,
    /// Read one UTF-8 password line from redirected stdin. Refused on a terminal.
    #[arg(long)]
    pub password_stdin: bool,
}

#[derive(Args)]
pub struct InputVault {
    pub path: PathBuf,
    #[command(flatten)]
    pub credentials: Credentials,
}

#[derive(Subcommand)]
pub enum Command {
    /// Save the selected session handle in the local CLI config.
    Configure,
    /// List available handles, or check the selected vault.
    Status {
        /// Ignore the configured handle, including expired selections.
        #[arg(long)]
        all: bool,
    },
    Create {
        #[command(flatten)]
        input: InputVault,
        #[arg(long)]
        timeout: Option<u64>,
    },
    #[command(alias = "reauth")]
    Unlock {
        #[command(flatten)]
        input: InputVault,
        #[arg(long)]
        read_only: bool,
        #[arg(long)]
        timeout: Option<u64>,
    },
    Lock,
    /// Replace password and optional key file. Omission removes the key file.
    Rotate(Credentials),
    Search {
        query: Option<String>,
        #[arg(long)]
        trash: bool,
        #[arg(long)]
        group: Option<String>,
        #[arg(long)]
        tag: Option<String>,
    },
    /// Print approved fields only. Password and notes require explicit selection.
    Get {
        id: String,
        #[arg(
            long,
            value_delimiter = ',',
            default_value = "id,title,username,kind,group"
        )]
        fields: Vec<String>,
        /// Substitute {{field}} from the selected fields only.
        #[arg(long)]
        template: Option<String>,
    },
    /// Read one JSON entry from stdin. No id allowed.
    Add,
    /// Read a JSON object of changed fields from stdin.
    Edit {
        id: String,
    },
    Trash {
        id: String,
    },
    RestoreEntry {
        id: String,
    },
    /// Permanently delete a trashed entry.
    Delete {
        id: String,
        #[arg(long, required = true)]
        confirm: bool,
    },
    Groups,
    /// Create or configure a group. Omitted settings inherit.
    SetGroup {
        path: String,
        #[arg(long)]
        search: Option<bool>,
        #[arg(long)]
        auto_type: Option<bool>,
    },
    MoveGroup {
        from: String,
        to: String,
    },
    /// Read attachment data from stdin.
    Attach {
        id: String,
        name: String,
    },
    /// Write raw bytes to redirected stdout.
    Attachment {
        id: String,
        name: String,
    },
    RemoveAttachment {
        id: String,
        name: String,
    },
    Otp {
        id: String,
    },
    Generate {
        #[arg(value_parser=["password","pin","username","passphrase"],default_value="password")]
        kind: String,
        #[arg(long)]
        length: Option<u16>,
        #[arg(long)]
        words: Option<u8>,
    },
    Backups,
    /// Restore a managed encrypted backup.
    Restore {
        path: PathBuf,
    },
    /// Write an encrypted KDBX copy.
    #[command(alias = "backup")]
    Export {
        path: PathBuf,
    },
    /// Import KDBX entries as new records.
    Import(InputVault),
    /// Merge KDBX entries by ID, refusing conflicts.
    Merge(InputVault),
    Analyze,
}
