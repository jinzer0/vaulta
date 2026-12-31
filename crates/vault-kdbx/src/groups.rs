use super::*;
use ov_kdbx::entries::{find_group, find_group_mut};
use serde_json::json;
use std::collections::HashSet;

pub(super) fn valid_text(s: &str) -> bool {
    s.chars().all(|c| matches!(c,'\t'|'\n'|'\r'|' '..='\u{d7ff}'|'\u{e000}'..='\u{fffd}'|'\u{10000}'..='\u{10ffff}'))
}

fn valid_name(name: &str) -> bool {
    !matches!(name, "" | "." | "..") && !name.contains('/') && valid_text(name)
}

pub(super) fn unambiguous(group: &Group) -> bool {
    let mut names = HashSet::new();
    !group.uuid.is_nil()
        && group.entries.iter().all(|e| !e.uuid.is_nil())
        && group
            .groups
            .iter()
            .all(|g| valid_name(&g.name) && names.insert(&g.name) && unambiguous(g))
}

pub(super) fn walk(
    g: &Group,
    path: &str,
    trash: bool,
    bin: Option<Uuid>,
    visit: &mut impl FnMut(&Group, &str, bool) -> Result<()>,
) -> Result<()> {
    let trash = trash || Some(g.uuid) == bin;
    visit(g, path, trash)?;
    for child in &g.groups {
        let sub = if path.is_empty() {
            child.name.clone()
        } else {
            format!("{path}/{}", child.name)
        };
        walk(child, &sub, trash, bin, visit)?;
    }
    Ok(())
}

pub(super) fn take_entry(g: &mut Group, id: Uuid) -> Option<Entry> {
    if let Some(i) = g.entries.iter().position(|e| e.uuid == id) {
        return Some(g.entries.remove(i));
    }
    g.groups.iter_mut().find_map(|c| take_entry(c, id))
}

fn validate(path: &str) -> Result<()> {
    if path.split('/').count() > 64 || !path.split('/').all(valid_name) {
        return Err(Error::Invalid);
    }
    Ok(())
}

pub(super) fn ensure<'a>(db: &'a mut model::Database, path: &str) -> Result<&'a mut Group> {
    if path.is_empty() {
        return Ok(&mut db.root);
    }
    validate(path)?;
    let mut g = &mut db.root;
    for name in path.split('/') {
        let i = match g.groups.iter().position(|v| v.name == name) {
            Some(i) => i,
            None => {
                g.groups.push(Group::new(fresh()?, name, now()));
                g.groups.len() - 1
            }
        };
        g = &mut g.groups[i];
        if Some(g.uuid) == db.meta.recycle_bin_uuid {
            return Err(Error::Invalid);
        }
    }
    Ok(g)
}

pub(super) fn bin(db: &mut model::Database) -> Result<Uuid> {
    if let Some(id) = db
        .meta
        .recycle_bin_uuid
        .filter(|id| find_group(&db.root, *id).is_some())
    {
        return Ok(id);
    }
    let id = fresh()?;
    let mut name = String::from("Recycle Bin");
    if db.root.groups.iter().any(|g| g.name == name) {
        name = format!("{name} {id}")
    }
    let mut group = Group::new(id, name, now());
    group.icon_id = 43;
    group.enable_auto_type = Some(false);
    group.enable_searching = Some(false);
    db.root.groups.push(group);
    db.meta.recycle_bin_enabled = true;
    db.meta.recycle_bin_uuid = Some(id);
    db.meta.recycle_bin_changed = Some(now());
    Ok(id)
}

impl Database {
    pub fn groups(&self) -> Result<Vec<Value>> {
        let mut result = vec![];
        walk(
            &self.document.root,
            "",
            false,
            self.document.meta.recycle_bin_uuid,
            &mut |g, path, trash| {
                if !trash && !path.is_empty() {
                    result.push(json!({"path":path,"search":g.enable_searching,"autoType":g.enable_auto_type}));
                }
                Ok(())
            },
        )?;
        Ok(result)
    }

    pub fn set_group(
        &mut self,
        path: &str,
        search: Option<bool>,
        auto_type: Option<bool>,
    ) -> Result<()> {
        self.check_write()?;
        validate(path)?;
        let g = ensure(&mut self.document, path)?;
        g.enable_searching = search;
        g.enable_auto_type = auto_type;
        g.times.last_modification = now();
        Ok(())
    }

    pub fn move_group(&mut self, from: &str, to: &str) -> Result<()> {
        self.check_write()?;
        validate(from)?;
        validate(to)?;
        let mut source = None;
        let mut depth = 0;
        let prefix = format!("{from}/");
        walk(
            &self.document.root,
            "",
            false,
            self.document.meta.recycle_bin_uuid,
            &mut |g, path, trash| {
                if path == to || to.starts_with(&prefix) {
                    return Err(Error::Invalid);
                }
                if path == from && !trash {
                    source = Some(g.uuid)
                }
                if let Some(tail) = path.strip_prefix(&prefix) {
                    depth = depth.max(tail.split('/').count())
                }
                Ok(())
            },
        )?;
        if to.split('/').count() + depth > 64 {
            return Err(Error::Invalid);
        }
        let source = source.ok_or(Error::NotFound)?;
        let (parent, name) = to.rsplit_once('/').unwrap_or(("", to));
        let parent = ensure(&mut self.document, parent)?.uuid;
        fn take_group(g: &mut Group, id: Uuid) -> Option<Group> {
            if let Some(i) = g.groups.iter().position(|c| c.uuid == id) {
                return Some(g.groups.remove(i));
            }
            g.groups.iter_mut().find_map(|c| take_group(c, id))
        }
        let mut moved = take_group(&mut self.document.root, source).ok_or(Error::NotFound)?;
        moved.name = name.into();
        moved.times.location_changed = now();
        moved.times.last_modification = now();
        find_group_mut(&mut self.document.root, parent)
            .ok_or(Error::NotFound)?
            .groups
            .push(moved);
        Ok(())
    }
}
