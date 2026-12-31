use super::*;
use serde_json::{Value, json};
use std::path::PathBuf;

#[test]
fn output_redirected_to_null_is_writable() {
    let output = fs::OpenOptions::new()
        .write(true)
        .open("/dev/null")
        .unwrap();
    assert!(wait_for_output(&output).is_ok());
}

fn session() -> Value {
    json!({"ok":true,"vault":"app","generation":1,"readOnly":false})
}

fn invoke(args: &[&str], mut ipc: impl FnMut(Value) -> Value) -> (u8, String) {
    let mut out = Vec::new();
    let code = run(
        args.iter().copied(),
        Settings::default(),
        &b""[..],
        &mut out,
        |req| {
            if req == json!({"op":"status"}) {
                return json!({"ok":true,"vaults":[session()]});
            }
            ipc(req)
        },
    );
    (code, String::from_utf8(out).unwrap())
}

#[test]
fn lookup_projects_only_requested_fields() {
    for (args, want) in [
        (
            vec!["vaulta", "get", "x", "--fields", "username"],
            "{\"username\":\"sam\"}\n",
        ),
        (
            vec![
                "vaulta",
                "get",
                "x",
                "--fields",
                "username",
                "--template",
                "user={{username}}",
            ],
            "user=sam\n",
        ),
    ] {
        assert_eq!(
            invoke(&args, |r| match r["op"].as_str().unwrap() {
                "get" => {
                    assert_eq!(r["fields"], json!(["username"]));
                    json!({"ok":true,"entry":{"username":"sam","password":"hidden"}})
                }
                "status" => session(),
                _ => panic!(),
            }),
            (0, want.into())
        );
    }
}

#[test]
fn lock_or_generation_change_before_output_withholds_every_byte() {
    for response in [
        json!({"ok":false,"error":"locked"}),
        json!({"ok":true,"vault":"app","generation":2}),
        json!({"ok":true,"vault":"app","generation":1,"approvalRevision":1}),
    ] {
        let mut gets = 0;
        let result = invoke(&["vaulta", "get", "x", "--fields", "password"], |r| {
            if r["op"] == "get" {
                gets += 1;
                json!({"ok":true,"entry":{"password":"hidden"}})
            } else {
                assert_eq!(r, json!({"op":"status","vault":"app","generation":1}));
                response.clone()
            }
        });
        assert_eq!(result, (3, String::new()));
        assert_eq!(gets, 1);
    }
}

#[test]
fn rejects_unauthorized_template_and_private_key_before_ipc() {
    for args in [
        vec![
            "vaulta",
            "get",
            "x",
            "--fields",
            "username",
            "--template",
            "{{password}}",
        ],
        vec!["vaulta", "get", "x", "--fields", "privateKey"],
        vec!["vaulta", "get", "x", "--fields", "fields"],
    ] {
        assert_eq!(invoke(&args, |_| panic!()), (2, String::new()));
    }
}

#[test]
fn configuration_precedence() {
    let dir = tempfile::tempdir().unwrap();
    let config = dir.path().join("config");
    std::fs::write(&config, r#"{"vault":"file"}"#).unwrap();
    for (args, env, expected) in [
        (
            vec!["vaulta", "--vault", "flag", "status"],
            Some("env"),
            "flag",
        ),
        (vec!["vaulta", "status"], Some("env"), "env"),
        (vec!["vaulta", "status"], None, "file"),
    ] {
        let mut out = Vec::new();
        let settings = Settings {
            vault: env.map(String::from),
            config: Some(PathBuf::from(&config)),
        };
        assert_eq!(
            run(
                args,
                settings,
                &b""[..],
                &mut out,
                |_| json!({"ok":true,"vaults":[{"vault":expected,"generation":1}]})
            ),
            0
        );
        assert_eq!(
            serde_json::from_slice::<Value>(&out).unwrap()["vault"],
            expected
        );
    }
}
