use super::*;
use url::Url;
use vault_ipc::{CHROMIUM, FIREFOX};

pub(super) fn origin(raw: &str) -> Option<String> {
    // Reject URL parser repairs before comparing a stored URL to a site.
    let (scheme, authority) = raw.split_once("://")?;
    if !scheme.eq_ignore_ascii_case("https")
        || authority.starts_with('/')
        || raw.contains('\\')
        || raw.chars().any(char::is_control)
    {
        return None;
    }
    let url = Url::parse(raw).ok()?;
    if url.scheme() != "https"
        || url.username() != ""
        || url.password().is_some()
        || url.host_str().is_none()
    {
        return None;
    }
    Some(url.origin().ascii_serialization())
}

fn matches_site(entry: &Value, site: &str) -> bool {
    matches!(
        entry["kind"].as_str(),
        Some("login" | "card" | "identity" | "address" | "otp")
    ) && entry["trashed"] != true
        && entry["urls"].as_array().is_some_and(|urls| {
            urls.iter()
                .any(|u| u.as_str().and_then(origin).as_deref() == Some(site))
        })
}

fn custom(entry: &Value) -> impl Iterator<Item = (&str, &str)> {
    entry["fields"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|f| {
            let name = f["name"].as_str()?;
            if matches!(
                name,
                "username" | "password" | "otp" | "__proto__" | "prototype" | "constructor"
            ) || name.is_empty()
                || name.starts_with("Vaulta.")
            {
                return None;
            }
            Some((name, f["value"].as_str()?))
        })
}

impl Broker {
    pub(super) fn browser(&self, pid: i32, envelope: &Value, out: &mut Reply) -> Decision {
        let revision = self.revision();
        let ext = envelope["extension"].as_str().ok_or("denied")?;
        if !matches!(ext, CHROMIUM | FIREFOX) {
            return Err("denied");
        }
        let r = &envelope["request"];
        let op = r["op"].as_str().ok_or("invalid")?;
        if op == "pair" {
            let unpaired = self.access.lock().unwrap().unpaired;
            let sessions = self.engine.sessions();
            let [session] = sessions.as_slice() else {
                return Err(if sessions.is_empty() {
                    "locked"
                } else {
                    "chooseVault"
                });
            };
            if self.ask(
                pid,
                format!("Pair browser extension {ext} with the unlocked vault until lock"),
                false,
                ApprovalScope::OnlySession(session),
                |access| {
                    self.revision() == revision && access.unpaired == unpaired && out.connected()
                },
            ) != 1
                || !out.connected()
            {
                return Err("denied");
            }
            let mut access = self.access.lock().unwrap();
            if self.revision() != revision || access.unpaired != unpaired {
                return Err("denied");
            }
            let token = Uuid::new_v4().to_string();
            return self
                .engine
                .deliver_only(&session.0, session.1, || {
                    access.pairs.insert(
                        ext.into(),
                        Pairing {
                            token: token.clone(),
                            session: session.clone(),
                            valid: Arc::new(AtomicBool::new(true)),
                        },
                    );
                    out.send(json!({"ok":true,"token":token}));
                })
                .ok_or("denied");
        }
        let token = r["token"].as_str().ok_or("unpaired")?;
        let (session, valid) = {
            let mut access = self.access.lock().unwrap();
            let pair = access
                .pairs
                .get(ext)
                .filter(|pair| pair.token == token)
                .ok_or("unpaired")?;
            if op == "unpair" {
                access.pairs.remove(ext);
                access.unpaired += 1;
                access.pending = None;
                out.send(json!({"ok":true}));
                return Ok(());
            }
            (pair.session.clone(), pair.valid.clone())
        };
        let permitted = || self.revision() == revision && valid.load(SeqCst) && out.connected();
        let (vault, generation) = &session;
        if op == "status" {
            let _guard = self.access.lock().unwrap();
            if !permitted() {
                return Err("unpaired");
            }
            if self
                .engine
                .deliver(vault, *generation, || {
                    out.send(json!({"ok":true,"paired":true,"locked":false}));
                })
                .is_none()
            {
                out.send(json!({"ok":true,"paired":false,"locked":true}));
            }
            return Ok(());
        }
        if !self.engine.active(vault, *generation) {
            return Err("locked");
        }
        let passkey = matches!(op, "passkeyCreate" | "passkeyGet" | "passkeyList");
        if !passkey && !matches!(op, "search" | "fill" | "save" | "generate") {
            return Err("denied");
        }
        let raw = r[if passkey { "origin" } else { "url" }]
            .as_str()
            .ok_or("unsafeOrigin")?;
        let site = origin(raw).ok_or("unsafeOrigin")?;
        if passkey && site != raw {
            return Err("unsafeOrigin");
        }
        let mut detail = format!("Browser {op} • {site} • extension {ext}");
        let mut selected_id = r["id"].clone();
        if passkey {
            let url = Url::parse(&site).map_err(|_| "unsafeOrigin")?;
            let rp = if op == "passkeyCreate" {
                &r["options"]["rp"]["id"]
            } else {
                &r["options"]["rpId"]
            }
            .as_str()
            .or_else(|| url.host_str())
            .ok_or("unsafeOrigin")?;
            detail.push_str(&format!(" • relying party {rp:?}"));
            if op == "passkeyCreate" {
                detail.push_str(&format!(" • account {}", r["options"]["user"]["name"]));
            }
            if op == "passkeyGet" {
                // Resolve the account from the vault, never from the untrusted client.
                let list = self.engine.execute(json!({
                    "op":"passkeyList","origin":site,"vault":vault,"generation":generation,
                    "options":r["options"]
                }));
                let accounts = list["entries"].as_array().ok_or("denied")?;
                let selected = if selected_id.is_null() {
                    match accounts.as_slice() {
                        [only] => only,
                        [] => return Err("notFound"),
                        _ => return Err("chooseAccount"),
                    }
                } else {
                    accounts
                        .iter()
                        .find(|entry| entry["id"] == selected_id)
                        .ok_or("notFound")?
                };
                selected_id = selected["id"].clone();
                detail.push_str(&format!(" • account {}", selected["username"]));
            }
        }
        if op == "fill" || op == "save" || op == "passkeyGet" {
            if let Some(id) = selected_id.as_str() {
                detail.push_str(&format!(" • entry {id:?}"))
            }
            if op == "fill" {
                detail.push_str(&format!(" • disclose {}", r["fields"]))
            }
        }
        if !permitted()
            || self.ask(pid, detail, false, ApprovalScope::Session(&session), |_| {
                permitted()
            }) != 1
            || !permitted()
        {
            return Err("denied");
        }
        let result = if passkey {
            self.engine.execute_if(json!({"op":op,"origin":site,"options":r["options"],"id":selected_id,"vault":vault,"generation":generation,"approved":true}), permitted)
        } else {
            self.site_request(&session, &site, op, r, permitted)?
        };
        let _guard = self.access.lock().unwrap();
        if !permitted() {
            return Err("unpaired");
        }
        self.send(&session, result, out)
    }

    fn site_request(
        &self,
        session: &Session,
        site: &str,
        op: &str,
        r: &Value,
        permitted: impl Fn() -> bool,
    ) -> Result<Value, &'static str> {
        let (vault, generation) = session;
        if op == "generate" {
            return Ok(self.engine.execute(json!({"op":"generate","vault":vault,"generation":generation,"options":r["options"]})));
        }
        let mut entries = self
            .engine
            .entries(vault, *generation)
            .into_iter()
            .filter(|e| matches_site(e, site));
        if op == "search" {
            let matches: Vec<_> = entries.map(|e| json!({
                "id":e["id"], "title":e["title"], "username":e["username"], "kind":e["kind"],
                "hasOtp":e["hasOtp"] == true, "editVersion":e["editVersion"],
                "fieldNames":custom(&e).map(|(n,_)|n).collect::<Vec<_>>()
            })).collect();
            return Ok(json!({"ok":true,"entries":matches}));
        }
        let selected = entries.find(|e| e["id"] == r["id"]);
        if op == "save" {
            let password = r["password"]
                .as_str()
                .filter(|s| !s.is_empty())
                .ok_or("invalid")?;
            let username = r["username"].as_str().ok_or("invalid")?;
            let mut entry = json!({"username":username,"password":password});
            if r["id"].is_null() {
                entry["kind"] = json!("login");
                entry["urls"] = json!([site]);
                entry["title"] = json!(
                    r["title"]
                        .as_str()
                        .filter(|s| !s.is_empty())
                        .unwrap_or(site)
                );
            } else {
                let existing = selected.filter(|e| e["kind"] == "login").ok_or("denied")?;
                // The selection predates consent. Forward the same version so
                // the core checks it again while holding the vault write lock.
                let version = r["editVersion"]
                    .as_str()
                    .filter(|v| !v.is_empty() && existing["editVersion"] == *v)
                    .ok_or("conflict")?;
                entry["id"] = existing["id"].clone();
                entry["editVersion"] = json!(version);
            }
            return Ok(self.engine.execute_if(
                json!({"op":"upsert","vault":vault,"generation":generation,"entry":entry}),
                permitted,
            ));
        }
        let entry = selected.ok_or("denied")?;
        let names = r["fields"]
            .as_array()
            .filter(|v| !v.is_empty() && v.len() <= 32)
            .ok_or("invalid")?;
        let mut result = json!({"ok":true,"fields":{}});
        for name in names {
            let field = name.as_str().ok_or("invalid")?;
            let value = match field {
                "otp" => {
                    let otp = self.engine.execute(
                        json!({"op":"otp","vault":vault,"generation":generation,"id":entry["id"]}),
                    );
                    if otp["ok"] != true {
                        return Err("otp");
                    }
                    result["remaining"] = otp["remaining"].clone();
                    otp["code"].clone()
                }
                "username" | "password" if entry["kind"] == "login" => entry[field].clone(),
                _ => json!(
                    custom(&entry)
                        .find(|(key, _)| *key == field)
                        .ok_or("denied")?
                        .1
                ),
            };
            result["fields"][field] = value;
        }
        Ok(result)
    }
}
