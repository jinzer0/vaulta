use crate::{Command, Error, Result};
use base64::{Engine, engine::general_purpose::STANDARD};
use serde_json::{Value, json};
use zeroize::Zeroizing;

const SUMMARY: &[&str] = &[
    "id", "title", "username", "kind", "group", "tags", "favorite", "trashed", "lastUsed",
    "hasOtp", "autoType",
];

fn template(mut text: &str, fields: &[String], entry: Option<&Value>) -> Result<String> {
    let mut out = String::new();
    while let Some((prefix, rest)) = text.split_once("{{") {
        let (key, tail) = rest.split_once("}}").ok_or(Error::Usage)?;
        if prefix.contains("}}") || !fields.iter().any(|f| f == key) {
            return Err(Error::Usage);
        }
        out.push_str(prefix);
        if let Some(entry) = entry {
            let field = entry.get(key).ok_or(Error::Denied)?;
            if let Some(s) = field.as_str() {
                out.push_str(s)
            } else {
                out.push_str(&field.to_string())
            }
        }
        text = tail;
    }
    if text.contains("}}") {
        return Err(Error::Usage);
    }
    out.push_str(text);
    Ok(out)
}

pub fn validate(fields: &[String], format: Option<&str>) -> Result<()> {
    for field in fields {
        if !matches!(
            field.as_str(),
            "id" | "title"
                | "username"
                | "kind"
                | "group"
                | "tags"
                | "favorite"
                | "password"
                | "notes"
                | "urls"
        ) {
            return Err(Error::Usage);
        }
    }
    if let Some(format) = format {
        template(format, fields, None)?;
    }
    Ok(())
}

fn select(value: &Value, keys: &[&str]) -> Result<Value> {
    let mut out = json!({});
    for key in keys {
        out[key] = value.get(key).ok_or(Error::Failed)?.clone();
    }
    Ok(out)
}

pub fn render(command: &Command, mut reply: Value) -> Result<Zeroizing<Vec<u8>>> {
    use Command::*;
    let result = match command {
        Get {
            fields,
            template: format,
            ..
        } => {
            let entry = &reply["entry"];
            let mut projection = json!({});
            for key in fields {
                let field = entry.get(key).ok_or(Error::Denied)?;
                let valid = match key.as_str() {
                    "tags" | "urls" => field
                        .as_array()
                        .is_some_and(|v| v.iter().all(Value::is_string)),
                    "favorite" => field.is_boolean(),
                    _ => field.is_string(),
                };
                if !valid {
                    return Err(Error::Denied);
                }
                projection[key] = field.clone();
            }
            match format {
                Some(format) => template(format, fields, Some(&projection))?,
                None => projection.to_string(),
            }
        }
        Attachment { .. } => {
            return STANDARD
                .decode(reply["data"].as_str().ok_or(Error::Failed)?)
                .map(Zeroizing::new)
                .map_err(|_| Error::Failed);
        }
        Search { .. } => {
            let entries = reply["entries"].as_array_mut().ok_or(Error::Failed)?;
            for summary in entries.iter_mut() {
                summary
                    .as_object_mut()
                    .ok_or(Error::Failed)?
                    .retain(|key, _| SUMMARY.contains(&key.as_str()));
            }
            json!({"entries":entries}).to_string()
        }
        _ => {
            let keys: &[&str] = match command {
                Create { .. } | Unlock { .. } | Rotate(_) | Restore { .. } => {
                    &["vault", "generation", "readOnly"]
                }
                Groups => &["groups"],
                Add | Edit { .. } => &["id"],
                Backups => &["paths"],
                Analyze => &["total", "weak", "reused"],
                Import(_) | Merge(_) => &["count"],
                Otp { .. } => &["code", "remaining"],
                Generate { .. } => &["value", "entropy"],
                _ => &["ok"],
            };
            select(&reply, keys)?.to_string()
        }
    };
    let mut bytes = result.into_bytes();
    bytes.push(b'\n');
    Ok(Zeroizing::new(bytes))
}
