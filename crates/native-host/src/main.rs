//! Browser native messaging. Launch arguments are supplied by the browser,
//! never by the extension's JSON. Pairing and authorization live in the app.
use serde_json::{Value, json};
use std::io::{self, Read, Write};
use vault_ipc::{CHROMIUM, FIREFOX};

fn identity(args: &[String]) -> Option<&'static str> {
    match args {
        [origin, ..] if origin == &format!("chrome-extension://{CHROMIUM}/") => Some(CHROMIUM),
        [manifest, id, ..] if std::path::Path::new(manifest).is_absolute() && id == FIREFOX => {
            Some(FIREFOX)
        }
        _ => None,
    }
}

fn read_frame(r: &mut impl Read) -> io::Result<Value> {
    let mut len = [0u8; 4];
    r.read_exact(&mut len)?;
    let n = u32::from_ne_bytes(len) as usize;
    if n > 1024 * 1024 {
        return Err(io::ErrorKind::InvalidData.into());
    }
    let mut data = vec![0; n];
    r.read_exact(&mut data)?;
    Ok(serde_json::from_slice(&data)?)
}

fn main() -> io::Result<()> {
    let Some(id) = identity(&std::env::args().skip(1).collect::<Vec<_>>()) else {
        return Err(io::ErrorKind::PermissionDenied.into());
    };
    let mut input = io::stdin().lock();
    let mut output = io::stdout().lock();
    loop {
        let req = match read_frame(&mut input) {
            Ok(v) => v,
            Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => return Ok(()),
            Err(_) => return Err(io::ErrorKind::InvalidData.into()),
        };
        let response = vault_ipc::request(json!({"op":"browser","extension":id,"request":req}));
        let mut result = response.to_string().into_bytes();
        if result.len() > 1024 * 1024 {
            result = br#"{"ok":false,"error":"tooLarge"}"#.to_vec()
        }
        output.write_all(&(result.len() as u32).to_ne_bytes())?;
        output.write_all(&result)?;
        output.flush()?;
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn launch_identity() {
        assert_eq!(
            identity(&[format!("chrome-extension://{CHROMIUM}/")]),
            Some(CHROMIUM)
        );
        assert_eq!(
            identity(&["/manifest".into(), FIREFOX.into()]),
            Some(FIREFOX)
        );
        assert_eq!(identity(&["chrome-extension://bad/".into()]), None);
        assert_eq!(
            identity(&["chrome-extension://bad/".into(), FIREFOX.into()]),
            None
        );
    }
    #[test]
    fn malformed_frames() {
        assert!(read_frame(&mut &u32::MAX.to_ne_bytes()[..]).is_err());
        assert!(read_frame(&mut &[2, 0, 0, 0, b'{'][..]).is_err());
    }
}
