use crate::{
    Result, database_error, required,
    session::{Session, now},
};
use serde_json::{Value, json};
use std::collections::HashMap;
use uuid::Uuid;
use vault_kdbx::Database;

fn string(v: &Value) -> &str {
    v.as_str().unwrap_or_default()
}

fn inherited(groups: &[Value], mut path: &str, key: &str) -> bool {
    while !path.is_empty() {
        if let Some(flag) = groups
            .iter()
            .find(|g| g["path"] == path)
            .and_then(|g| g[key].as_bool())
        {
            return flag;
        }
        path = path.rsplit_once('/').map_or("", |(parent, _)| parent);
    }
    true
}

impl Session {
    fn all(&self) -> Result<Vec<Value>> {
        self.db.entries().map_err(database_error)
    }

    fn find(&self, id: &str) -> Result<Value> {
        self.db.entry(id, true).map_err(database_error)
    }

    pub fn groups(&self) -> Result<Vec<Value>> {
        let groups = self.db.groups().map_err(database_error)?;
        Ok(groups
            .iter()
            .map(|group| {
                let mut result = group.clone();
                let path = string(&group["path"]);
                result["effectiveSearch"] = json!(inherited(&groups, path, "search"));
                result["effectiveAutoType"] = json!(inherited(&groups, path, "autoType"));
                result
            })
            .collect())
    }

    pub fn visible(&self) -> Result<Vec<Value>> {
        let groups = self.db.groups().map_err(database_error)?;
        Ok(self
            .db
            .entries_without_attachments()
            .map_err(database_error)?
            .into_iter()
            .filter(|e| e["trashed"] == false && inherited(&groups, string(&e["group"]), "search"))
            .collect())
    }

    pub fn search(&self, r: &Value) -> Result<Value> {
        let query = string(&r["query"]).trim().to_lowercase();
        let groups = self.db.groups().map_err(database_error)?;
        let mut entries = vec![];
        for e in self.db.search_rows().map_err(database_error)? {
            let path = string(&e["group"]);
            let tags = e["tags"].as_array().ok_or("corrupt")?;
            if e["trashed"] != r["trash"].as_bool().unwrap_or(false)
                || r["group"].as_str().is_some_and(|p| p != path)
                || r["favorite"].as_bool().is_some_and(|f| e["favorite"] != f)
                || r["tag"]
                    .as_str()
                    .is_some_and(|t| !tags.iter().any(|v| v == t))
            {
                continue;
            }
            if !query.is_empty() {
                if !inherited(&groups, path, "search") {
                    continue;
                }
                let found = ["title", "username", "group", "kind"]
                    .iter()
                    .map(|k| &e[*k])
                    .chain(tags)
                    .chain(e["urls"].as_array().ok_or("corrupt")?)
                    .any(|v| string(v).to_lowercase().contains(&query));
                if !found {
                    continue;
                }
            }
            let mut summary = json!({
                "hasOtp":e["hasOtp"],
                "autoType":inherited(&groups,path,"autoType"),
                "lastUsed":self.recent.get(string(&e["id"])).copied().unwrap_or_else(||e["lastUsed"].as_u64().unwrap_or_default())
            });
            for key in [
                "id", "title", "username", "group", "kind", "tags", "favorite", "trashed",
            ] {
                summary[key] = e[key].clone();
            }
            entries.push(summary);
        }
        entries.sort_by_cached_key(|e| string(&e["title"]).to_lowercase());
        if r["sort"] == "recent" {
            entries.sort_by_key(|e| std::cmp::Reverse(e["lastUsed"].as_u64()))
        }
        Ok(json!({"entries":entries}))
    }

    pub fn read_entry(&mut self, op: &str, r: &Value) -> Result<Value> {
        let id = required(r, "id")?;
        let mut entry = self
            .db
            .entry(id, matches!(op, "get" | "attachment"))
            .map_err(database_error)?;
        if entry["kind"] == "passkey" {
            if op != "get" {
                return Err("denied");
            }
            entry["password"] = json!("");
        }
        let time = now();
        let otp = |ts| vault_codes::otp(string(&entry["otp"]), ts).map_err(|_| "invalidOtp");
        let result = match op {
            "get" => {
                entry["editVersion"] = json!(self.edit_version);
                entry["lastUsed"] = json!(time);
                entry["hasOtp"] = json!(!string(&entry["otp"]).is_empty());
                entry["autoType"] = json!(
                    entry["trashed"] != true
                        && inherited(
                            &self.db.groups().map_err(database_error)?,
                            string(&entry["group"]),
                            "autoType"
                        )
                );
                json!({"entry":entry})
            }
            "otp" => otp(r["unix"].as_u64().unwrap_or(time))?,
            "copy" => {
                let field = required(r, "field")?;
                match field {
                    "password" | "username" | "title" | "notes" => json!({"value":entry[field]}),
                    "otp" => json!({"value":otp(time)?["code"]}),
                    _ => {
                        let name = field.strip_prefix("custom:").ok_or("invalid")?;
                        let f = entry["fields"]
                            .as_array()
                            .and_then(|fields| fields.iter().find(|f| f["name"] == name))
                            .ok_or("notFound")?;
                        json!({"value":f["value"]})
                    }
                }
            }
            "attachment" => {
                let name = required(r, "name")?;
                let f = entry["attachments"]
                    .as_array()
                    .and_then(|files| files.iter().find(|f| f["name"] == name))
                    .ok_or("notFound")?;
                json!({"data":f["data"],"mime":f["mime"]})
            }
            _ => return Err("invalid"),
        };
        self.recent.insert(id.to_owned(), time);
        Ok(result)
    }

    pub fn edit(&self, db: &mut Database, op: &str, r: &Value) -> Result<Value> {
        if op == "upsert" {
            let mut patch = r["entry"].as_object().ok_or("invalid")?.clone();
            if let Some(version) = patch.remove("editVersion")
                && version != self.edit_version
            {
                return Err("conflict");
            }
            patch.remove("autoType");
            patch.remove("hasOtp");
            let mut entry = match patch.get("id") {
                None | Some(Value::Null) => json!({}),
                Some(Value::String(id)) if id.is_empty() => json!({}),
                Some(Value::String(id)) => self.find(id)?,
                _ => return Err("invalid"),
            };
            // The CLI and browser gate password disclosure by kind. A partial
            // update must never turn an existing private key into a login.
            if entry["kind"] == "passkey"
                || r["entry"]["kind"] == "passkey"
                || (entry["kind"] == "ssh" && patch.get("kind").is_some_and(|k| k != "ssh"))
            {
                return Err("denied");
            }
            if entry["trashed"] == true || r["entry"]["trashed"] == true {
                return Err("trashed");
            }
            if let Some(uri) = r["entry"]["otp"]
                .as_str()
                .filter(|u| !u.is_empty() && entry["otp"] != *u)
            {
                vault_codes::otp(uri, 0).map_err(|_| "invalidOtp")?;
            }
            entry.as_object_mut().ok_or("corrupt")?.extend(patch);
            if string(&entry["id"]).is_empty() {
                entry["id"] = json!(Uuid::new_v4().to_string())
            }
            let response = json!({"id":entry["id"]});
            db.upsert(entry).map_err(database_error)?;
            return Ok(response);
        }
        let id = required(r, "id")?;
        let mut e = self.find(id)?;
        if e["kind"] == "passkey" && !matches!(op, "trash" | "restoreEntry" | "delete") {
            return Err("denied");
        }
        match op {
            "trash" if e["trashed"] == false => e["trashed"] = json!(true),
            "restoreEntry" if e["trashed"] == true => e["trashed"] = json!(false),
            "delete" => {
                if e["trashed"] != true || r["confirm"] != true {
                    return Err("confirmationRequired");
                }
                db.remove(id).map_err(database_error)?;
                return Ok(json!({}));
            }
            _ if e["trashed"] == true => return Err("trashed"),
            "touch" => e["lastUsed"] = json!(now()),
            "addAttachment" | "removeAttachment" => {
                let name = required(r, "name")?;
                let files = e["attachments"].as_array_mut().ok_or("corrupt")?;
                let position = files.iter().position(|a| a["name"] == name);
                if op == "addAttachment" {
                    if position.is_some() {
                        return Err("alreadyExists");
                    }
                    let data = r["data"].as_str().ok_or("invalid")?;
                    files.push(json!({"name":name,"data":data,"mime":r["mime"].as_str().unwrap_or("application/octet-stream")}));
                } else {
                    files.remove(position.ok_or("notFound")?);
                }
            }
            _ => return Err("invalid"),
        }
        db.upsert(e).map_err(database_error)?;
        Ok(json!({}))
    }

    pub fn import(&self, db: &mut Database, source: Database, merge: bool) -> Result<Value> {
        // Never silently weaken group permissions when importing entries.
        let groups = self.db.groups().map_err(database_error)?;
        for group in source.groups().map_err(database_error)? {
            if let Some(existing) = groups.iter().find(|g| g["path"] == group["path"]) {
                if &group != existing {
                    return Err("conflict");
                }
            } else {
                db.set_group(
                    required(&group, "path")?,
                    group["search"].as_bool(),
                    group["autoType"].as_bool(),
                )
                .map_err(database_error)?;
            }
        }
        let existing: HashMap<String, Value> = self
            .all()?
            .into_iter()
            .map(|e| (string(&e["id"]).to_owned(), e))
            .collect();
        let mut count = 0;
        for mut item in source.entries().map_err(database_error)? {
            if merge {
                if let Some(current) = existing.get(string(&item["id"])) {
                    if current != &item {
                        return Err("conflict");
                    }
                    continue;
                }
            } else {
                item["id"] = json!(Uuid::new_v4().to_string());
            }
            db.upsert(item).map_err(database_error)?;
            count += 1;
        }
        Ok(json!({"count":count}))
    }

    pub fn analyze(&self) -> Result<Value> {
        let all = self
            .db
            .entries_without_attachments()
            .map_err(database_error)?;
        let mut counts = HashMap::new();
        let mut total = 0;
        let mut weak = 0;
        for e in all.iter().filter(|e| e["trashed"] == false) {
            total += 1;
            let password = string(&e["password"]);
            if !password.is_empty() && e["kind"] != "passkey" && e["kind"] != "ssh" {
                if password.chars().count() < 12 {
                    weak += 1
                }
                *counts.entry(password).or_insert(0usize) += 1;
            }
        }
        let reused: usize = counts.values().filter(|&&n| n > 1).sum();
        Ok(json!({"total":total,"weak":weak,"reused":reused}))
    }
}
