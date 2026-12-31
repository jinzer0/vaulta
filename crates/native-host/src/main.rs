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
    run(
        id,
        io::stdin(),
        io::stdout().lock(),
        vault_ipc::request,
        || std::process::exit(0),
    )
}

fn run(
    id: &str,
    mut input: impl Read + Send + 'static,
    mut output: impl Write,
    request: impl Fn(Value) -> Value,
    on_disconnect: impl FnOnce() + Send + 'static,
) -> io::Result<()> {
    let mut respond = |req| {
        let response = request(json!({"op":"browser","extension":id,"request":req}));
        let mut result = response.to_string().into_bytes();
        if result.len() > 1024 * 1024 {
            result = br#"{"ok":false,"error":"tooLarge"}"#.to_vec()
        }
        output.write_all(&(result.len() as u32).to_ne_bytes())?;
        output.write_all(&result)?;
        output.flush()
    };
    loop {
        let mut req = match read_frame(&mut input) {
            Ok(v) => v,
            Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => return Ok(()),
            Err(_) => return Err(io::ErrorKind::InvalidData.into()),
        };
        let lifetime =
            req.as_object_mut().and_then(|obj| obj.remove("lifetime")) == Some(Value::Bool(true));
        if lifetime {
            // Hand off the same reader so bytes buffered past the request are visible.
            std::thread::Builder::new().spawn(move || {
                let _ = input.read_exact(&mut [0]);
                on_disconnect();
            })?;
            return respond(req);
        }
        respond(req)?;
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        io::{BufReader, BufWriter, Cursor},
        net::Shutdown,
        os::unix::net::UnixStream,
        sync::mpsc,
        thread,
        time::Duration,
    };

    const TIMEOUT: Duration = Duration::from_secs(2);

    fn send_frame(output: &mut impl Write, value: Value) {
        let data = value.to_string();
        output
            .write_all(&(data.len() as u32).to_ne_bytes())
            .unwrap();
        output.write_all(data.as_bytes()).unwrap();
    }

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

    #[test]
    fn regular_frames_remain_sequential() {
        let mut input = Vec::new();
        let mut output = Vec::new();
        let first = json!({"op":"first","nested":{"lifetime":true}});
        send_frame(&mut input, first.clone());
        send_frame(&mut input, json!({"op":"second","lifetime":false}));
        send_frame(&mut input, json!({"op":"third","lifetime":"true"}));
        run(
            CHROMIUM,
            Cursor::new(input),
            &mut output,
            |req| req["request"].clone(),
            || panic!("regular requests must not start a watcher"),
        )
        .unwrap();
        let mut output = &output[..];
        assert_eq!(read_frame(&mut output).unwrap(), first);
        for op in ["second", "third"] {
            assert_eq!(read_frame(&mut output).unwrap(), json!({"op":op}));
        }
        assert!(output.is_empty());
    }

    enum BrowserInput {
        Open,
        Close,
        ExtraByte,
    }

    fn lifetime_port(input: BrowserInput) {
        let (mut browser, host) = UnixStream::pair().unwrap();
        browser.set_read_timeout(Some(TIMEOUT)).unwrap();
        let reader = BufReader::new(host.try_clone().unwrap());
        let (forwarded, request) = mpsc::channel();
        let (reply, pending) = mpsc::channel();
        let (disconnect, disconnected) = mpsc::channel();
        let (done, result) = mpsc::channel();
        thread::spawn(move || {
            let _ = done.send(run(
                CHROMIUM,
                reader,
                BufWriter::new(host),
                |req| {
                    let _ = forwarded.send(req);
                    pending.recv().unwrap_or(Value::Null)
                },
                move || {
                    let _ = disconnect.send(());
                },
            ));
        });
        send_frame(&mut browser, json!({"op":"fixture","lifetime":true}));
        let req = request.recv_timeout(TIMEOUT).unwrap();
        match input {
            BrowserInput::Close => browser.shutdown(Shutdown::Write).unwrap(),
            BrowserInput::ExtraByte => browser.write_all(&[1]).unwrap(),
            BrowserInput::Open => {
                reply.send(json!({"ok":true})).unwrap();
                assert_eq!(read_frame(&mut browser).unwrap(), json!({"ok":true}));
                result.recv_timeout(TIMEOUT).unwrap().unwrap();
                assert!(matches!(
                    disconnected.try_recv(),
                    Err(mpsc::TryRecvError::Empty)
                ));
            }
        }
        if !matches!(input, BrowserInput::Open) {
            disconnected.recv_timeout(TIMEOUT).unwrap();
            assert!(matches!(result.try_recv(), Err(mpsc::TryRecvError::Empty)));
        }
        assert_eq!(
            req,
            json!({"op":"browser","extension":CHROMIUM,"request":{"op":"fixture"}})
        );
    }

    #[test]
    fn lifetime_response_finishes_with_input_still_open() {
        lifetime_port(BrowserInput::Open);
    }

    #[test]
    fn lifetime_detects_eof_while_awaiting_app() {
        lifetime_port(BrowserInput::Close);
    }

    #[test]
    fn lifetime_detects_one_extra_byte_while_awaiting_app() {
        lifetime_port(BrowserInput::ExtraByte);
    }
}
