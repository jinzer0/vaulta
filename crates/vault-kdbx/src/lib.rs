//! Experimental file codec. Paths, locking, backup and atomic replacement belong to the caller.
#![forbid(unsafe_code)]
mod groups;
mod receipt;
mod record;

use ov_error::OvErrorCode;
use ov_kdbx::{
    model::{self, *},
    vault,
};
use serde_json::Value;
use std::time::{SystemTime, UNIX_EPOCH};

const GENERATOR: &str = "Vaulta/1";

#[derive(Debug, thiserror::Error, PartialEq, Eq)]
pub enum Error {
    #[error("invalid vault input")]
    Invalid,
    #[error("unsupported vault format or settings")]
    Unsupported,
    #[error("unlock failed")]
    Unlock,
    #[error("inconsistent vault data")]
    Corrupt,
    #[error("read-only vault")]
    ReadOnly,
    #[error("item not found")]
    NotFound,
}

type Result<T> = std::result::Result<T, Error>;

#[derive(Clone, PartialEq, Eq)]
pub struct Database {
    document: model::Database,
    verified: bool,
    representable: bool,
}

fn now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs() as i64
}

fn fresh() -> Result<Uuid> {
    vault::new_uuid().map_err(|_| Error::Invalid)
}

fn credentials(password: &str, file: Option<&[u8]>) -> Result<ov_kdbx::CompositeKey> {
    if password.is_empty() || file.is_some_and(<[u8]>::is_empty) {
        return Err(Error::Invalid);
    }
    Ok(vault::password_credentials(Some(password), file))
}

fn supported(h: &Header) -> bool {
    matches!((h.version.major, h.version.minor), (3, 1) | (4, 0..=1))
        && matches!(h.cipher, Cipher::Aes256Cbc | Cipher::ChaCha20)
        && ov_kdbx::check_kdf_limits(&h.kdf).is_ok()
        && match &h.kdf {
            Kdf::AesKdf { rounds, seed } => *rounds > 0 && seed.len() == 32,
            Kdf::Argon2 {
                memory,
                parallelism,
                iterations,
                version: 0x13,
                secret: None,
                associated_data: None,
                ..
            } => {
                (1..=255).contains(parallelism)
                    && memory.is_multiple_of(1024)
                    && *memory >= 8192 * u64::from(*parallelism)
                    && (1..=1024).contains(iterations)
            }
            _ => false,
        }
}

impl Database {
    /// Reject using a mutable vault or a managed snapshot as a new key file.
    pub fn has_kdbx_header(bytes: &[u8]) -> bool {
        ov_kdbx::peek_header(bytes).is_ok()
    }

    /// Backup paths can be reused. The root group stays stable across saves.
    pub fn same_vault(&self, other: &Self) -> bool {
        self.document.root.uuid == other.document.root.uuid
    }

    pub fn create() -> Result<Self> {
        let mut db = vault::create_kdbx("Vaulta", now()).map_err(|_| Error::Invalid)?;
        db.meta.generator = GENERATOR.to_owned();
        db.header.version = KdbxVersion { major: 4, minor: 1 };
        db.header.kdf = vault::argon2_kdf(Argon2Type::Id, 64 * 1024 * 1024, 3, 2)
            .map_err(|_| Error::Invalid)?;
        Ok(Self {
            document: db,
            verified: true,
            representable: true,
        })
    }

    pub fn open(bytes: &[u8], password: &str, keyfile: Option<&[u8]>) -> Result<Self> {
        let h = ov_kdbx::peek_header(bytes).map_err(|_| Error::Unsupported)?;
        if !supported(&h) {
            return Err(Error::Unsupported);
        }
        let (mut db, representable) =
            ov_kdbx::read_checked(bytes, &credentials(password, keyfile)?).map_err(|e| {
                if e.is(OvErrorCode::VaultKeyMismatch) {
                    Error::Unlock
                } else {
                    Error::Corrupt
                }
            })?;
        record::validate(&db)?;
        let verified = receipt::verify(&mut db);
        Ok(Self {
            document: db,
            verified,
            representable,
        })
    }

    /// External sources stay read-only even if the writer can represent them.
    pub fn can_create_editable_copy(&self) -> bool {
        !self.writable() && self.can_encode() && !receipt::conflict(&self.document)
    }

    /// Return an independent candidate for publication at a new path. The caller
    /// must still encode, reopen, compare the complete model, and use no-clobber creation.
    pub fn editable_copy(&self) -> Result<Self> {
        if !self.can_create_editable_copy() {
            return Err(Error::ReadOnly);
        }
        let mut copy = self.clone();
        receipt::discard_stale(&mut copy.document);
        copy.document.meta.generator = GENERATOR.to_owned();
        copy.verified = true;
        Ok(copy)
    }

    pub fn writable(&self) -> bool {
        let d = &self.document;
        self.verified && d.meta.generator == GENERATOR && self.can_encode()
    }

    fn can_encode(&self) -> bool {
        let d = &self.document;
        self.representable
            && d.header.public_custom_data.is_none()
            && d.header.version.major == 4
            && d.header.unknown_fields.is_empty()
            && ov_kdbx::write_version(d) == d.header.version
            && supported(&d.header)
            && d.meta.recycle_bin_uuid != Some(d.root.uuid)
            && groups::unambiguous(&d.root)
    }

    fn check_write(&self) -> Result<()> {
        if self.writable() {
            Ok(())
        } else {
            Err(Error::ReadOnly)
        }
    }

    /// Reopen the output and compare the full model before committing it to disk.
    pub fn encode(&mut self, password: &str, keyfile: Option<&[u8]>) -> Result<Vec<u8>> {
        self.check_write()?;
        receipt::write(&mut self.document, &credentials(password, keyfile)?)
    }

    pub fn entries(&self) -> Result<Vec<Value>> {
        self.project(None, |db, e, path, trash| {
            record::read(db, e, path, trash, true)
        })
    }

    pub fn entries_without_attachments(&self) -> Result<Vec<Value>> {
        self.project(None, |db, e, path, trash| {
            record::read(db, e, path, trash, false)
        })
    }

    /// Searchable metadata only. URLs are for matching, never for display
    /// in the public summary returned by vault-core.
    pub fn search_rows(&self) -> Result<Vec<Value>> {
        self.project(None, record::search_row)
    }

    pub fn entry(&self, id: &str, include_attachments: bool) -> Result<Value> {
        let uuid = Uuid::parse_str(id).map_err(|_| Error::NotFound)?;
        if uuid.to_string() != id {
            return Err(Error::NotFound);
        }
        self.project(Some(uuid), |db, e, path, trash| {
            record::read(db, e, path, trash, include_attachments)
        })?
        .pop()
        .ok_or(Error::NotFound)
    }

    fn project(
        &self,
        id: Option<Uuid>,
        read: impl Fn(&model::Database, &Entry, &str, bool) -> Result<Value>,
    ) -> Result<Vec<Value>> {
        let mut items = vec![];
        groups::walk(
            &self.document.root,
            "",
            false,
            self.document.meta.recycle_bin_uuid,
            &mut |group, path, trash| {
                for item in &group.entries {
                    if id.is_none_or(|id| id == item.uuid) {
                        items.push(read(&self.document, item, path, trash)?);
                    }
                }
                Ok(())
            },
        )?;
        Ok(items)
    }

    pub fn upsert(&mut self, entry: Value) -> Result<()> {
        self.check_write()?;
        record::upsert(&mut self.document, entry)
    }

    pub fn remove(&mut self, id: &str) -> Result<()> {
        self.check_write()?;
        let uuid = Uuid::parse_str(id).map_err(|_| Error::Invalid)?;
        let removed = groups::take_entry(&mut self.document.root, uuid).ok_or(Error::NotFound)?;
        fn release(item: Entry, refs: &mut Vec<BinaryRef>) {
            refs.extend(item.binaries);
            for older in item.history {
                release(older, refs);
            }
        }
        let mut released = Vec::new();
        release(removed, &mut released);
        self.document.deleted_objects.push(DeletedObject {
            uuid,
            deletion_time: now(),
        });
        record::compact(&mut self.document, &released);
        Ok(())
    }
}

#[cfg(test)]
mod tests;
