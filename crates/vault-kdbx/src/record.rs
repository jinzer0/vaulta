//! Standard strings, custom fields, groups, tags and attachments stay native.
//! A protected string carries Vaulta-specific semantics and attachment hashes.
use super::*;
use base64::{Engine, prelude::BASE64_STANDARD as B64};
use ov_kdbx::entries::{find_entry, find_group_mut, set_field};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, HashSet};
use zeroize::Zeroizing;

const META: &str = "Vaulta.Metadata.v1";

#[derive(Default, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
struct Metadata {
    kind: String,
    favorite: bool,
    last_used: u64,
    additional_urls: Vec<String>,
    original_group: Option<String>,
    field_types: BTreeMap<String, String>,
    files: BTreeMap<String, FileInfo>,
    extra: serde_json::Map<String, Value>,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct FileInfo {
    mime: String,
    digest: String,
}

#[derive(Default, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
struct Record {
    id: String,
    title: String,
    username: String,
    password: String,
    urls: Vec<String>,
    otp: String,
    notes: String,
    kind: String,
    fields: Vec<Field>,
    attachments: Vec<Attachment>,
    tags: Vec<String>,
    group: String,
    favorite: bool,
    trashed: bool,
    last_used: u64,
    #[serde(flatten)]
    extra: serde_json::Map<String, Value>,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Field {
    name: String,
    value: String,
    #[serde(default)]
    kind: String,
    #[serde(default)]
    protected: bool,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Attachment {
    name: String,
    #[serde(default)]
    mime: String,
    data: String,
}

fn standard(key: &str) -> bool {
    STANDARD_FIELDS.contains(&key) || key == "otp"
}
fn filename(name: &str) -> bool {
    !matches!(name, "" | "." | "..")
        && !name.contains(['/', '\\', ':'])
        && !name.chars().any(char::is_control)
}

fn digest(bytes: &[u8]) -> String {
    B64.encode(Sha256::digest(bytes))
}

fn metadata(item: &Entry) -> Result<Metadata> {
    match item.field(META) {
        Some(f) if f.protected => serde_json::from_str(&f.value).map_err(|_| Error::Corrupt),
        Some(_) => Err(Error::Unsupported),
        None => Ok(Metadata::default()),
    }
}

// Serde rejects duplicate struct fields, but maps (including nested JSON
// extension values) silently replace the first value. Check once on open,
// before the typed projection can discard an attachment or extension.
struct UniqueKeys;

impl<'de> Deserialize<'de> for UniqueKeys {
    fn deserialize<D: serde::Deserializer<'de>>(
        deserializer: D,
    ) -> std::result::Result<Self, D::Error> {
        deserializer.deserialize_any(Self)
    }
}

impl<'de> serde::de::Visitor<'de> for UniqueKeys {
    type Value = Self;

    fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        f.write_str("JSON with unique keys")
    }

    fn visit_map<A: serde::de::MapAccess<'de>>(
        self,
        mut map: A,
    ) -> std::result::Result<Self, A::Error> {
        let mut keys = HashSet::new();
        while let Some(key) = map.next_key::<String>()? {
            if !keys.insert(key) {
                return Err(serde::de::Error::custom("duplicate key"));
            }
            map.next_value::<Self>()?;
        }
        Ok(self)
    }

    fn visit_seq<A: serde::de::SeqAccess<'de>>(
        self,
        mut seq: A,
    ) -> std::result::Result<Self, A::Error> {
        while seq.next_element::<Self>()?.is_some() {}
        Ok(self)
    }

    fn visit_unit<E>(self) -> std::result::Result<Self, E> {
        Ok(self)
    }
    fn visit_bool<E>(self, _: bool) -> std::result::Result<Self, E> {
        Ok(self)
    }
    fn visit_i64<E>(self, _: i64) -> std::result::Result<Self, E> {
        Ok(self)
    }
    fn visit_u64<E>(self, _: u64) -> std::result::Result<Self, E> {
        Ok(self)
    }
    fn visit_f64<E>(self, _: f64) -> std::result::Result<Self, E> {
        Ok(self)
    }
    fn visit_str<E>(self, _: &str) -> std::result::Result<Self, E> {
        Ok(self)
    }
}

fn validate_entry(db: &model::Database, e: &Entry) -> Result<()> {
    let mut keys = HashSet::new();
    if !e.strings.iter().all(|s| keys.insert(&s.key)) {
        return Err(Error::Corrupt);
    }
    if let Some(f) = e.field(META).filter(|f| f.protected) {
        serde_json::from_str::<UniqueKeys>(&f.value).map_err(|_| Error::Corrupt)?;
    }
    let meta = metadata(e)?;
    // Flattened vendor keys must never shadow the native UUID, trash status,
    // group permissions, password, or any other authoritative record value.
    if !meta.extra.is_empty() {
        let native = serde_json::to_value(Record::default()).map_err(|_| Error::Corrupt)?;
        if meta.extra.keys().any(|key| native.get(key).is_some()) {
            return Err(Error::Corrupt);
        }
    }
    let mut names = HashSet::new();
    for r in &e.binaries {
        if !filename(&r.name) || !names.insert(&r.name) {
            return Err(Error::Corrupt);
        }
        let data = &db
            .binaries
            .get(r.index as usize)
            .ok_or(Error::Corrupt)?
            .data;
        if e.field(META).is_some()
            && !meta
                .files
                .get(&r.name)
                .is_some_and(|m| m.digest == digest(data))
        {
            return Err(Error::Corrupt);
        }
    }
    if meta.files.len() > names.len() {
        return Err(Error::Corrupt);
    }
    for older in &e.history {
        validate_entry(db, older)?
    }
    Ok(())
}

pub(super) fn validate(db: &model::Database) -> Result<()> {
    let mut ids = HashSet::new();
    groups::walk(
        &db.root,
        "",
        false,
        db.meta.recycle_bin_uuid,
        &mut |g, _, _| {
            if !ids.insert(g.uuid) {
                return Err(Error::Corrupt);
            }
            for e in &g.entries {
                if !ids.insert(e.uuid) {
                    return Err(Error::Corrupt);
                }
                validate_entry(db, e)?;
            }
            Ok(())
        },
    )
}

fn group_path(
    db: &model::Database,
    item: &Entry,
    path: &str,
    trash: bool,
    original_group: Option<String>,
) -> Result<String> {
    let mut group = path.to_owned();
    if trash {
        group = original_group.unwrap_or_default();
        if let Some(id) = item.previous_parent_group {
            groups::walk(
                &db.root,
                "",
                false,
                db.meta.recycle_bin_uuid,
                &mut |g, path, deleted| {
                    if !deleted && g.uuid == id {
                        group = path.to_owned()
                    }
                    Ok(())
                },
            )?;
        }
    }
    Ok(group)
}

// Skip files, extra properties and field types when decoding metadata on
// every keystroke. The complete metadata is validated once at open time.
#[derive(Default, Deserialize)]
#[serde(default, rename_all = "camelCase")]
struct SearchMetadata {
    kind: String,
    favorite: bool,
    last_used: u64,
    additional_urls: Vec<String>,
    original_group: Option<String>,
}

pub(super) fn search_row(
    db: &model::Database,
    item: &Entry,
    path: &str,
    trash: bool,
) -> Result<Value> {
    let meta: SearchMetadata = match item.field(META) {
        Some(f) => serde_json::from_str(&f.value).map_err(|_| Error::Corrupt)?,
        None => SearchMetadata::default(),
    };
    let public = |name: &str| {
        item.field(name)
            .filter(|f| !f.protected)
            .map_or("", |f| f.value.as_str())
    };
    let mut urls = meta.additional_urls;
    if !public("URL").is_empty() {
        urls.insert(0, public("URL").to_owned());
    }
    let group = group_path(db, item, path, trash, meta.original_group)?;
    Ok(serde_json::json!({
        "id":item.uuid.to_string(),"title":public("Title"),"username":public("UserName"),
        "urls":urls,"group":group,"trashed":trash,"tags":item.tags,"favorite":meta.favorite,
        "lastUsed":meta.last_used,"hasOtp":!item.field_text("otp").is_empty(),
        "kind":if meta.kind.is_empty() {"login"} else {&meta.kind}
    }))
}

pub(super) fn read(
    db: &model::Database,
    item: &Entry,
    path: &str,
    trash: bool,
    include_attachments: bool,
) -> Result<Value> {
    let meta = metadata(item)?;
    let mut fields = Vec::new();
    for f in &item.strings {
        if standard(&f.key) || f.key == META {
            continue;
        }
        let kind = meta
            .field_types
            .get(&f.key)
            .cloned()
            .unwrap_or_else(|| if f.protected { "concealed" } else { "text" }.into());
        fields.push(Field {
            name: f.key.clone(),
            value: f.value.to_string(),
            kind,
            protected: f.protected,
        });
    }
    let mut attachments = vec![];
    let files = if include_attachments {
        item.binaries.as_slice()
    } else {
        &[]
    };
    for r in files {
        let binary = db.binaries.get(r.index as usize).ok_or(Error::Corrupt)?;
        let mime = meta
            .files
            .get(&r.name)
            .map(|f| f.mime.clone())
            .unwrap_or_else(|| "application/octet-stream".into());
        attachments.push(Attachment {
            name: r.name.clone(),
            mime,
            data: B64.encode(&binary.data),
        });
    }
    let mut urls = vec![];
    let url = item.field_text("URL");
    if !url.is_empty() {
        urls.push(url.to_owned())
    }
    urls.extend(meta.additional_urls);
    let group = group_path(db, item, path, trash, meta.original_group)?;
    let record = Record {
        id: item.uuid.to_string(),
        title: item.title().into(),
        username: item.field_text("UserName").into(),
        password: item.field_text("Password").into(),
        otp: item.field_text("otp").into(),
        notes: item.field_text("Notes").into(),
        favorite: meta.favorite,
        last_used: meta.last_used,
        tags: item.tags.clone(),
        trashed: trash,
        group,
        kind: if meta.kind.is_empty() {
            "login".into()
        } else {
            meta.kind
        },
        fields,
        urls,
        attachments,
        extra: meta.extra,
    };
    serde_json::to_value(record).map_err(|_| Error::Invalid)
}

pub(super) fn upsert(db: &mut model::Database, value: Value) -> Result<()> {
    let mut r: Record = serde_json::from_value(value).map_err(|_| Error::Invalid)?;
    let id = if r.id.is_empty() {
        fresh()?
    } else {
        Uuid::parse_str(&r.id).map_err(|_| Error::Invalid)?
    };
    if id.is_nil()
        || ov_kdbx::entries::find_group(&db.root, id).is_some()
        || db.deleted_objects.iter().any(|o| o.uuid == id)
        || r.tags.iter().any(|t| {
            t.is_empty() || t.contains([',', ';']) || t.trim() != t || !groups::valid_text(t)
        })
        || r.urls
            .iter()
            .any(|u| u.is_empty() || !groups::valid_text(u))
    {
        return Err(Error::Invalid);
    }
    let old = find_entry(&db.root, id);
    let mut item = old.cloned().unwrap_or_else(|| Entry::new(id, now()));
    item.tags = r.tags;
    let mut meta = Metadata {
        kind: r.kind,
        favorite: r.favorite,
        last_used: r.last_used,
        original_group: r.trashed.then(|| r.group.clone()),
        extra: r.extra,
        ..Default::default()
    };
    let primary = r.urls.first().cloned().unwrap_or_default();
    meta.additional_urls = r.urls.into_iter().skip(1).collect();
    for (key, value) in [
        ("Title", r.title),
        ("UserName", r.username),
        ("Password", r.password),
        ("URL", primary),
        ("Notes", r.notes),
        ("otp", r.otp),
    ] {
        if !groups::valid_text(&value) {
            return Err(Error::Invalid);
        }
        // A projected missing field reads as "". Preserve absence and protection
        // on unrelated edits, including externally unprotected OTP/password values.
        if old.is_some_and(|e| e.field_text(key) == value)
            || (key == "otp" && value.is_empty() && item.field(key).is_none())
        {
            continue;
        }
        let protected =
            item.field(key).is_some_and(|f| f.protected) || matches!(key, "otp" | "Password");
        set_field(&mut item, key, &value, protected);
    }
    let same_fields = item
        .strings
        .iter()
        .filter(|f| !standard(&f.key) && f.key != META)
        .map(|f| (&f.key, f.value.as_str(), f.protected))
        .eq(r
            .fields
            .iter()
            .map(|f| (&f.name, f.value.as_str(), f.protected)));
    if !same_fields {
        item.strings.retain(|f| standard(&f.key));
    }
    for f in &mut r.fields {
        if f.kind.is_empty() {
            f.kind = if f.protected { "concealed" } else { "text" }.into()
        }
        if f.name.is_empty()
            || f.name == META
            || standard(&f.name)
            || !groups::valid_text(&f.name)
            || !groups::valid_text(&f.value)
            || !matches!(f.kind.as_str(), "text" | "concealed" | "link" | "boolean")
            || meta
                .field_types
                .insert(f.name.clone(), f.kind.clone())
                .is_some()
        {
            return Err(Error::Invalid);
        }
        if !same_fields {
            item.strings
                .push(StringField::new(&f.name, &f.value, f.protected));
        }
    }
    let previous = std::mem::take(&mut item.binaries);
    let mut additions = Vec::new();
    for f in r.attachments {
        if !filename(&f.name) || meta.files.contains_key(&f.name) {
            return Err(Error::Invalid);
        }
        let data = Zeroizing::new(B64.decode(f.data).map_err(|_| Error::Invalid)?);
        // Identical bytes may occur under different protection flags. Prefer
        // the exact old reference over a different slot with the same bytes.
        let existing = previous
            .iter()
            .find(|r| r.name == f.name)
            .map(|r| r.index as usize)
            .filter(|&i| db.binaries[i].data == data);
        let index =
            if let Some(i) = existing.or_else(|| db.binaries.iter().position(|b| b.data == data)) {
                i
            } else {
                let i = db.binaries.len() + additions.len();
                additions.push(Binary {
                    data: data.clone(),
                    protected: true,
                });
                i
            };
        meta.files.insert(
            f.name.clone(),
            FileInfo {
                mime: f.mime,
                digest: digest(&data),
            },
        );
        item.binaries.push(BinaryRef {
            name: f.name,
            index: u32::try_from(index).map_err(|_| Error::Invalid)?,
        });
    }
    set_field(
        &mut item,
        META,
        &serde_json::to_string(&meta).map_err(|_| Error::Invalid)?,
        true,
    );
    item.times.last_modification = now();
    let target = groups::ensure(db, &r.group)?.uuid;
    let target = if r.trashed {
        if db.header.version.minor >= 1 {
            item.previous_parent_group = Some(target);
        }
        groups::bin(db)?
    } else {
        target
    };
    db.binaries.extend(additions);
    if let Some(existing) = find_group_mut(&mut db.root, target)
        .and_then(|g| g.entries.iter_mut().find(|e| e.uuid == id))
    {
        *existing = item;
        compact(db, &previous);
        return Ok(());
    }
    groups::take_entry(&mut db.root, id);
    find_group_mut(&mut db.root, target)
        .ok_or(Error::Corrupt)?
        .entries
        .push(item);
    compact(db, &previous);
    Ok(())
}

// Remove only bytes released by this operation. External files can contain
// unreferenced blobs that must survive unrelated edits. History and other
// entries may still share a binary. Preserve the relative order of survivors.
pub(super) fn compact(db: &mut model::Database, released: &[BinaryRef]) {
    if released.is_empty() {
        return;
    }
    fn visit_entry(item: &mut Entry, callback: &mut impl FnMut(&mut BinaryRef)) {
        for r in &mut item.binaries {
            callback(r)
        }
        for h in &mut item.history {
            visit_entry(h, callback)
        }
    }
    fn visit(g: &mut Group, callback: &mut impl FnMut(&mut BinaryRef)) {
        for item in &mut g.entries {
            visit_entry(item, callback)
        }
        for child in &mut g.groups {
            visit(child, callback)
        }
    }
    let mut used = vec![Some(0); db.binaries.len()];
    for r in released {
        used[r.index as usize] = None;
    }
    visit(&mut db.root, &mut |r| used[r.index as usize] = Some(0));
    let mut next = 0;
    let mut i = 0;
    db.binaries.retain(|_| {
        let keep = used[i].is_some();
        if keep {
            used[i] = Some(next);
            next += 1
        }
        i += 1;
        keep
    });
    visit(&mut db.root, &mut |r| {
        r.index = used[r.index as usize].expect("live reference")
    });
}
