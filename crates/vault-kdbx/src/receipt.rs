//! An interoperability guard, **not** a signature. Keep the hash inside
//! encrypted Meta.CustomData so password-guessable content isn't exposed.
//! Another client may copy both Generator and CustomData on save. If anything
//! observable in the document changed, its copied receipt no longer matches.
//! Per-write randomness and unexposed extension bytes cannot be checked here.
use super::*;
use sha2::{Digest, Sha256};

const KEY: &str = "Vaulta.Document.v1";

// Some editors retain the previous Vaulta receipt verbatim after edits.
// Only replace a single reserved, canonical digest in an explicit copy.
pub(super) fn conflict(db: &model::Database) -> bool {
    let mut receipts = db.meta.custom_data.iter().filter(|d| d.key == KEY);
    let Some(item) = receipts.next() else {
        return false;
    };
    receipts.next().is_some()
        || item.last_modification.is_some()
        || item.value.len() != 64
        || !item
            .value
            .bytes()
            .all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

pub(super) fn discard_stale(db: &mut model::Database) {
    debug_assert!(!conflict(db));
    db.meta.custom_data.retain(|d| d.key != KEY);
}

pub(super) fn verify(db: &mut model::Database) -> bool {
    let Some(i) = db.meta.custom_data.iter().position(|d| d.key == KEY) else {
        return false;
    };
    if conflict(db) {
        return false;
    }
    let item = db.meta.custom_data.remove(i);
    if fingerprint(db).is_some_and(|s| s == item.value) {
        return true;
    }
    db.meta.custom_data.insert(i, item);
    false
}

pub(super) fn write(db: &mut model::Database, key: &ov_kdbx::CompositeKey) -> Result<Vec<u8>> {
    let value = fingerprint(db).ok_or(Error::ReadOnly)?;
    db.meta.custom_data.push(CustomDataItem {
        key: KEY.to_owned(),
        value,
        last_modification: None,
    });
    let output = ov_kdbx::write(db, key);
    db.meta.custom_data.pop();
    output.map_err(|_| Error::Corrupt)
}

fn fingerprint(db: &model::Database) -> Option<String> {
    let mut h = Sha256::new();
    h.update(KEY);
    let header = &db.header;
    header.version.major.feed(&mut h);
    header.version.minor.feed(&mut h);
    h.update([
        match header.cipher {
            Cipher::Aes256Cbc => 0,
            Cipher::ChaCha20 => 1,
            _ => return None,
        },
        match header.compression {
            Compression::None => 0,
            Compression::Gzip => 1,
        },
    ]);
    match &header.kdf {
        Kdf::AesKdf { rounds, seed } => {
            h.update([0]);
            rounds.feed(&mut h);
            bytes(&mut h, seed)
        }
        Kdf::Argon2 {
            kind,
            salt,
            memory,
            iterations,
            parallelism,
            version,
            secret: None,
            associated_data: None,
        } => {
            h.update([match kind {
                Argon2Type::D => 1,
                Argon2Type::Id => 2,
            }]);
            bytes(&mut h, salt);
            memory.feed(&mut h);
            iterations.feed(&mut h);
            parallelism.feed(&mut h);
            version.feed(&mut h);
        }
        _ => return None,
    }
    db.meta.feed(&mut h);
    db.root.feed(&mut h);
    db.deleted_objects.feed(&mut h);
    db.binaries.feed(&mut h);
    db.unknown_root.feed(&mut h);
    db.unknown_file.feed(&mut h);
    Some(format!("{:x}", h.finalize()))
}

// Stable encoding independent of Debug, allocator and architecture. Struct
// fields are exhaustive so model upgrades trigger a schema review.
trait Feed {
    fn feed(&self, h: &mut Sha256);
}
fn bytes(h: &mut Sha256, data: &[u8]) {
    h.update((data.len() as u64).to_le_bytes());
    h.update(data);
}
impl Feed for Uuid {
    fn feed(&self, h: &mut Sha256) {
        h.update(self.as_bytes())
    }
}
impl Feed for bool {
    fn feed(&self, h: &mut Sha256) {
        h.update([u8::from(*self)])
    }
}
impl Feed for String {
    fn feed(&self, h: &mut Sha256) {
        bytes(h, self.as_bytes())
    }
}
impl Feed for Binary {
    fn feed(&self, h: &mut Sha256) {
        self.protected.feed(h);
        bytes(h, &self.data)
    }
}
impl Feed for CustomIcon {
    fn feed(&self, h: &mut Sha256) {
        self.uuid.feed(h);
        bytes(h, &self.data);
        self.name.feed(h);
        self.last_modification.feed(h)
    }
}
impl Feed for (String, String) {
    fn feed(&self, h: &mut Sha256) {
        self.0.feed(h);
        self.1.feed(h)
    }
}
impl<T: Feed> Feed for Option<T> {
    fn feed(&self, h: &mut Sha256) {
        self.is_some().feed(h);
        if let Some(value) = self {
            value.feed(h)
        }
    }
}
impl<T: Feed> Feed for Vec<T> {
    fn feed(&self, h: &mut Sha256) {
        h.update((self.len() as u64).to_le_bytes());
        for value in self {
            value.feed(h)
        }
    }
}
macro_rules! number {
    ($($t:ty),*)=>{$(impl Feed for $t{fn feed(&self,h:&mut Sha256){h.update(self.to_le_bytes())}})*}
}
number!(u16, u32, u64, i32, i64);

macro_rules! fields {
    ($t:ident {$($name:ident),*})=>{
        impl Feed for $t {
            fn feed(&self,h:&mut Sha256){
                let Self{$($name),*}=self;
                $($name.feed(h);)*
            }
        }
    }
}
fields!(XmlElement {
    name,
    attributes,
    text,
    children
});
fields!(StringField {
    key,
    value,
    protected
});
fields!(BinaryRef { name, index });
fields!(CustomDataItem {
    key,
    value,
    last_modification
});
fields!(DeletedObject {
    uuid,
    deletion_time
});
fields!(Times {
    creation,
    last_modification,
    last_access,
    expiry,
    expires,
    usage_count,
    location_changed
});
fields!(MemoryProtection {
    title,
    user_name,
    password,
    url,
    notes
});
fields!(AutoTypeAssociation {
    window,
    keystroke_sequence
});
fields!(AutoType {
    enabled,
    data_transfer_obfuscation,
    default_sequence,
    associations,
    unknown
});
fields!(Entry {
    uuid,
    icon_id,
    custom_icon,
    foreground_color,
    background_color,
    override_url,
    tags,
    times,
    strings,
    binaries,
    auto_type,
    history,
    custom_data,
    quality_check,
    previous_parent_group,
    unknown
});
fields!(Group {
    uuid,
    name,
    notes,
    icon_id,
    custom_icon,
    times,
    is_expanded,
    default_auto_type_sequence,
    enable_auto_type,
    enable_searching,
    last_top_visible_entry,
    tags,
    previous_parent_group,
    custom_data,
    entries,
    groups,
    unknown
});
fields!(Meta {
    generator,
    database_name,
    database_name_changed,
    database_description,
    database_description_changed,
    default_user_name,
    default_user_name_changed,
    maintenance_history_days,
    color,
    master_key_changed,
    master_key_change_rec,
    master_key_change_force,
    memory_protection,
    custom_icons,
    recycle_bin_enabled,
    recycle_bin_uuid,
    recycle_bin_changed,
    entry_templates_group,
    entry_templates_group_changed,
    history_max_items,
    history_max_size,
    last_selected_group,
    last_top_visible_group,
    custom_data,
    settings_changed,
    unknown
});
