use super::*;

fn session(req: &Value) -> Option<Session> {
    Some((req["vault"].as_str()?.into(), req["generation"].as_u64()?))
}

impl Broker {
    pub(super) fn cli(&self, pid: i32, req: &Value, out: &mut Reply) -> Decision {
        let revision = self.revision();
        let op = req["op"].as_str().ok_or("invalid")?;
        let requested_session = match op {
            "status" => {
                let _guard = self.access.lock().unwrap();
                let revision = self.revision();
                let mut result = self.engine.execute(req.clone());
                if let Some(list) = result["vaults"].as_array_mut() {
                    for info in list {
                        if let Some(obj) = info.as_object_mut() {
                            obj.remove("path");
                            obj.insert("approvalRevision".into(), json!(revision));
                        }
                    }
                } else if result["ok"] == true {
                    result["approvalRevision"] = json!(revision);
                }
                out.send(result);
                return Ok(());
            }
            "create" | "unlock" => None,
            "lock" | "rotate" | "groups" | "setGroup" | "moveGroup" | "search" | "get"
            | "upsert" | "trash" | "restoreEntry" | "delete" | "otp" | "generate" | "backups"
            | "restore" | "export" | "import" | "merge" | "analyze" | "attachment"
            | "addAttachment" | "removeAttachment" => Some(
                session(req)
                    .filter(|(v, g)| self.engine.active(v, *g))
                    .ok_or("locked")?,
            ),
            _ => return Err("denied"),
        };
        // Fixed timestamps are reserved for trusted desktop tests.
        if op == "otp" && req.get("unix").is_some() {
            return Err("denied");
        }
        let mut detail = format!("CLI • {op}");
        if matches!(op, "create" | "unlock") {
            let timeout = req
                .get("timeout")
                .map_or(Some(300), Value::as_u64)
                .ok_or("invalid")?;
            let mode = if req["readOnly"] == true {
                "read only"
            } else {
                "read and write"
            };
            detail.push_str(&format!(" • {mode} • idle timeout {timeout} s"));
        }
        for name in ["vault", "path", "keyfile", "id", "from", "to", "name"] {
            if let Some(value) = req[name].as_str() {
                detail.push_str(&format!(" • {name} {value:?}"))
            }
        }
        if op == "upsert" {
            detail.push_str(&format!(
                " • entry {} • changes {}",
                req["entry"]["id"],
                req["entry"]
                    .as_object()
                    .ok_or("invalid")?
                    .keys()
                    .cloned()
                    .collect::<Vec<_>>()
                    .join(", ")
            ))
        }
        let mut fields = Vec::new();
        if op == "get" {
            for field in req["fields"].as_array().ok_or("invalid")? {
                let name = field.as_str().ok_or("invalid")?;
                if !matches!(
                    name,
                    "title"
                        | "username"
                        | "password"
                        | "notes"
                        | "group"
                        | "id"
                        | "kind"
                        | "urls"
                        | "tags"
                        | "favorite"
                ) {
                    return Err("denied");
                }
                fields.push(name);
            }
            if fields.is_empty() {
                return Err("denied");
            }
            detail.push_str(&format!(" • disclose {}", fields.join(", ")));
        }
        let permitted = || self.revision() == revision && out.connected();
        let scope = requested_session
            .as_ref()
            .map_or(ApprovalScope::Any, ApprovalScope::Session);
        let decision = self.ask(pid, detail, false, scope, |_| permitted());
        if decision != 1 {
            return Err("denied");
        }
        let mut result = self.engine.execute_if(req.clone(), permitted);
        let _guard = self.access.lock().unwrap();
        if self.revision() != revision {
            return Err("denied");
        }
        if result["ok"] != true || op == "lock" {
            out.send(result);
            return Ok(());
        }
        if op == "get" {
            let entry = result["entry"].as_object_mut().ok_or("invalid")?;
            if entry
                .get("kind")
                .is_some_and(|v| v == "ssh" || v == "passkey")
                && fields.contains(&"password")
            {
                return Err("denied");
            }
            entry.retain(|name, _| fields.contains(&name.as_str()));
        }
        let bound = session(&result).or(requested_session).ok_or("locked")?;
        self.send(&bound, result, out)
    }
}
