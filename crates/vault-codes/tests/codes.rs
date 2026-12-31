use serde_json::json;
use vault_codes::{generate, migration, otp};
const SECRET: &str = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ";

#[test]
fn rfc6238_and_boundary() {
    for (alg, key, expected) in [
        ("SHA1", SECRET.to_string(), "94287082"),
        (
            "SHA256",
            format!("{SECRET}GEZDGNBVGY3TQOJQGEZA===="),
            "46119246",
        ),
        (
            "SHA512",
            format!("{}GEZDGNA=", SECRET.repeat(3)),
            "90693936",
        ),
    ] {
        let uri = format!("otpauth://totp/account?secret={key}&algorithm={alg}&digits=8");
        assert_eq!(
            otp(&uri, 59).unwrap(),
            json!({"code":expected,"remaining":1})
        );
    }
    assert_eq!(
        otp(SECRET, 59).unwrap(),
        json!({"code":"287082","remaining":1})
    );
    assert_eq!(
        otp(SECRET, 60).unwrap(),
        json!({"code":"359152","remaining":30})
    );
    assert_eq!(
        otp(
            &format!("otpauth://totp/a?secret={SECRET}&period=45&digits=7"),
            45
        )
        .unwrap(),
        json!({"code":"4287082","remaining":45})
    );
}

#[test]
fn legacy_formats() {
    // Independent Python hmac/hashlib outputs, Unix times 59 and 60.
    for (t, steam, motp) in [(59, "PV9M4", "eb1456"), (60, "B26KJ", "c6d343")] {
        assert_eq!(otp(&format!("steam://{SECRET}"), t).unwrap()["code"], steam);
        assert_eq!(
            otp(&format!("otpauth://steam/a?secret={SECRET}"), t).unwrap()["code"],
            steam
        );
        assert_eq!(
            otp("motp://a?secret=7ac61d4736f51a2b&pin=5555", t).unwrap(),
            json!({"code":motp,"remaining":10-t%10})
        );
    }
}

#[test]
fn migration_preserves_metadata_and_code() {
    let uri = "otpauth-migration://offline?data=CiYKFDEyMzQ1Njc4OTAxMjM0NTY3ODkwEgNhJmIaA0ErQiABKAIwAhABGAE%3D";
    let entries = migration(uri).unwrap();
    assert_eq!(entries.len(), 1);
    assert!(entries[0].contains("a%26b"));
    assert!(entries[0].contains("issuer=A%2BB"));
    assert_eq!(otp(&entries[0], 59).unwrap()["code"], "94287082");
    for input in [
        uri.replace("KAIwAh", "KAIwAR"),
        uri.replace("GAE", "GAI"),
        uri.replace("CiYK", "!"),
        uri.replace("offline", "invalid"),
    ] {
        assert!(migration(&input).is_err());
    }
}

#[test]
fn bad_otp_is_rejected_and_redacted() {
    for x in [
        "period=0",
        "digits=9",
        "algorithm=MD5",
        "secret=abc",
        "counter=0",
        "digits=6&digits=7",
        "issuer=%GG",
    ] {
        let err = otp(&format!("otpauth://totp/a?secret={SECRET}&{x}"), 59).unwrap_err();
        assert!(!format!("{err:?} {err}").contains(SECRET));
    }
    for x in [
        "",
        "AB!",
        "AAAA",
        "motp://a?secret=1234&pin=8888",
        "otpauth://hotp/a?secret=JBSWY3DPEHPK3PXP",
        "otpauth://totp/?secret=JBSWY3DPEHPK3PXP",
    ] {
        assert!(otp(x, 0).is_err());
    }
}

#[test]
fn generator_constraints_and_entropy() {
    for _ in 0..32 {
        let result = generate(&json!({"length":4,"exclude":"a0B!"})).unwrap();
        let s = result["value"].as_str().unwrap();
        assert_eq!(s.len(), 4);
        assert!(!s.contains(['a', '0', 'B', '!']));
        assert!(
            s.bytes().any(|x| x.is_ascii_lowercase())
                && s.bytes().any(|x| x.is_ascii_uppercase())
                && s.bytes().any(|x| x.is_ascii_digit())
                && s.bytes().any(|x| x.is_ascii_punctuation())
        );
        let pin = generate(&json!({"kind":"pin","length":8})).unwrap();
        assert!(
            pin["value"]
                .as_str()
                .unwrap()
                .bytes()
                .all(|x| x.is_ascii_digit())
        );
        assert_eq!(pin["value"].as_str().unwrap().len(), 8);
        assert!((pin["entropy"].as_f64().unwrap() - 8. * 10f64.log2()).abs() < 1e-9);
        let user=generate(&json!({"kind":"username","length":5,"digits":false,"case":"upper","prefix":"x","suffix":"!"})).unwrap();
        let s = user["value"].as_str().unwrap();
        assert!(
            s.starts_with('x')
                && s.ends_with('!')
                && s.len() == 7
                && s[1..6].bytes().all(|x| x.is_ascii_uppercase())
        );
        let phrase =
            generate(&json!({"kind":"passphrase","words":5,"separator":"--","case":"title"}))
                .unwrap();
        let words: Vec<_> = phrase["value"].as_str().unwrap().split("--").collect();
        assert_eq!(words.len(), 5);
        assert!(words.iter().all(|w| w.as_bytes()[0].is_ascii_uppercase()
            && w[1..].bytes().all(|x| x.is_ascii_lowercase())));
    }
    let opts = json!({"length":2,"lower":false,"symbols":false,"exclude":"123456789"});
    assert!((generate(&opts).unwrap()["entropy"].as_f64().unwrap() - 52f64.log2()).abs() < 1e-9);
    assert!(generate(&json!({"length":1,"requireEach":false})).is_ok());
}

#[test]
fn invalid_generator_settings_fail_closed() {
    for opts in [
        json!({"length":3}),
        json!({"length":500}),
        json!({"exclude":"0123456789"}),
        json!({"kind":"pin","length":0}),
        json!({"kind":"passphrase","words":0}),
        json!({"kind":"unknown"}),
        json!({"kind":"username","case":"invalid"}),
        json!({"kind":"password","typo":true}),
        json!({"lower":false,"upper":false,"digits":false,"symbols":false}),
    ] {
        assert!(generate(&opts).is_err());
    }
}

#[test]
fn manual_secret_and_padded_code() {
    let key = "gezd gnbv gy3t qojq gezd gnbv gy3t qojq";
    assert_eq!(otp(key, 1111111109).unwrap()["code"], "081804");
    assert_eq!(otp(key, 20000000000).unwrap()["code"], "353130");
    assert_eq!(otp(key, u64::MAX).unwrap()["remaining"], 15);
    assert!(otp("JBSWY3DPEHPK3PXP", 0).is_ok());
    assert!(otp("JBSWY3DPEHPK3PXP=", 0).is_err());
    assert!(otp("otpauth://totp/a?secret=JBSWY3DPEHPK3PXP&period=+1", 0).is_err());
}

#[test]
fn migration_is_all_or_nothing() {
    let uri = concat!(
        "otpauth-migration://offline?data=",
        "CiYKFDEyMzQ1Njc4OTAxMjM0NTY3ODkwEgNhJmIaA0ErQiABKAIwAgomChQxMjM0",
        "NTY3ODkwMTIzNDU2Nzg5MBIDQSBCGgNBK0IgASgBMAIQARgBKP8B"
    );
    let entries = migration(uri).unwrap();
    assert_eq!(entries.len(), 2);
    assert_eq!(otp(&entries[0], 59).unwrap()["code"], "94287082");
    assert_eq!(otp(&entries[1], 59).unwrap()["code"], "287082");
    assert!(entries[1].contains("A%20B"));
    // Second account uses HOTP, which must not be imported as TOTP.
    assert!(migration(&uri.replace("MAIQ", "MAEQ")).is_err());
}

#[test]
fn entropy_follows_choice_space() {
    let bits = |options| generate(&options).unwrap()["entropy"].as_f64().unwrap();
    let estimate = bits(json!({"kind":"password","length":256,"requireEach":false}));
    assert!((estimate - 256. * 94f64.log2()).abs() < 1e-9);
    let words = bits(json!({"kind":"passphrase","words":6}));
    assert!((words - 6. * 7772f64.log2()).abs() < 1e-9);
    let user = bits(json!({"kind":"username","digits":false,"prefix":"fixed"}));
    assert!((user - 12. * 26f64.log2()).abs() < 1e-9);
    let only = generate(
        &json!({"length":3,"lower":false,"upper":false,"symbols":false,"exclude":"123456789"}),
    )
    .unwrap();
    assert_eq!(only, json!({"value":"000","entropy":0.0}));
}
