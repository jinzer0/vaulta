use crate::{
    Error, Result,
    args::{Command, Credentials, InputVault},
    output,
};
use base64::{Engine, engine::general_purpose::STANDARD};
use serde_json::{Value, json};
use std::{
    io::{self, BufRead, BufReader, IsTerminal, Read},
    path::Path,
};
use zeroize::Zeroizing;

fn absolute(path: &Path) -> Result<String> {
    if path.as_os_str().is_empty() {
        return Err(Error::Usage);
    }
    std::path::absolute(path)?
        .into_os_string()
        .into_string()
        .map_err(|_| Error::Usage)
}

fn credentials(c: &Credentials, input: impl Read) -> Result<Value> {
    let password = if c.password_stdin {
        let mut password = Zeroizing::new(String::new());
        if io::stdin().is_terminal() {
            return Err(Error::Usage);
        }
        BufReader::new(input.take(4097)).read_line(&mut password)?;
        if password.len() > 4096 {
            return Err(Error::Usage);
        }
        if password.ends_with('\n') {
            password.pop();
            if password.ends_with('\r') {
                password.pop();
            }
        }
        password
    } else {
        crate::prompt::read()?
    };
    if password.is_empty() {
        return Err(Error::Usage);
    }
    Ok(
        json!({"password":password.as_str(),"keyfile":c.keyfile.as_deref().map(absolute).transpose()?}),
    )
}

fn source(op: &str, v: &InputVault, input: impl Read) -> Result<Value> {
    let mut req = credentials(&v.credentials, input)?;
    req["op"] = json!(op);
    req["path"] = json!(absolute(&v.path)?);
    Ok(req)
}

fn read(input: impl Read) -> Result<Zeroizing<Vec<u8>>> {
    const LIMIT: u64 = 10 * 1024 * 1024;
    let mut buffer = Zeroizing::new(Vec::new());
    input.take(LIMIT + 1).read_to_end(&mut buffer)?;
    if buffer.len() as u64 > LIMIT {
        return Err(Error::Usage);
    }
    Ok(buffer)
}

pub fn build(command: &Command, input: impl Read) -> Result<Value> {
    use Command::*;
    let mut req = match command {
        Create { input: v, timeout }
        | Unlock {
            input: v, timeout, ..
        } => {
            let mut req = source(
                if matches!(command, Create { .. }) {
                    "create"
                } else {
                    "unlock"
                },
                v,
                input,
            )?;
            req["readOnly"] = json!(matches!(
                command,
                Unlock {
                    read_only: true,
                    ..
                }
            ));
            req["timeout"] = json!(timeout);
            req
        }
        Rotate(c) => {
            let mut req = credentials(c, input)?;
            req["op"] = json!("rotate");
            req
        }
        Lock => json!({"op":"lock"}),
        Search {
            query,
            group,
            tag,
            trash,
        } => json!({"op":"search","query":query,"group":group,"tag":tag,"trash":trash}),
        Get {
            id,
            fields,
            template,
        } => {
            output::validate(fields, template.as_deref())?;
            json!({"op":"get","id":id,"fields":fields})
        }
        Add | Edit { .. } => {
            let mut entry: Value =
                serde_json::from_slice(&read(input)?).map_err(|_| Error::Usage)?;
            if !entry.is_object() || entry.get("id").is_some() {
                return Err(Error::Usage);
            }
            if let Edit { id } = command {
                if id.is_empty() {
                    return Err(Error::Usage);
                }
                entry["id"] = json!(id);
            }
            json!({"op":"upsert","entry":entry})
        }
        Trash { id } => json!({"op":"trash","id":id}),
        RestoreEntry { id } => json!({"op":"restoreEntry","id":id}),
        Delete { id, confirm } => json!({"op":"delete","id":id,"confirm":confirm}),
        Groups => json!({"op":"groups"}),
        SetGroup {
            path,
            search,
            auto_type,
        } => json!({"op":"setGroup","path":path,"search":search,"autoType":auto_type}),
        MoveGroup { from, to } => json!({"op":"moveGroup","from":from,"to":to}),
        Attach { id, name } => {
            json!({"op":"addAttachment","id":id,"name":name,"data":STANDARD.encode(read(input)?.as_slice())})
        }
        Attachment { id, name } => {
            if io::stdout().is_terminal() {
                return Err(Error::Usage);
            }
            json!({"op":"attachment","id":id,"name":name})
        }
        RemoveAttachment { id, name } => json!({"op":"removeAttachment","id":id,"name":name}),
        Otp { id } => json!({"op":"otp","id":id}),
        Generate {
            kind,
            length,
            words,
        } => {
            let mut options = json!({"kind":kind});
            if let Some(length) = length {
                options["length"] = json!(length)
            }
            if let Some(words) = words {
                options["words"] = json!(words)
            }
            json!({"op":"generate","options":options})
        }
        Backups => json!({"op":"backups"}),
        Restore { path } => json!({"op":"restore","path":absolute(path)?}),
        Export { path } => json!({"op":"export","path":absolute(path)?}),
        Import(v) => source("import", v, input)?,
        Merge(v) => source("merge", v, input)?,
        Analyze => json!({"op":"analyze"}),
        Configure | Status { .. } => return Err(Error::Usage),
    };
    req.as_object_mut()
        .ok_or(Error::Usage)?
        .retain(|_, v| !v.is_null());
    Ok(req)
}
