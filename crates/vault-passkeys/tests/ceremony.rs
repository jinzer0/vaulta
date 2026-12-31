use data_encoding::BASE64URL_NOPAD as B64;
use ring::{
    digest::{SHA256, digest},
    signature::{self, UnparsedPublicKey},
};
use serde_json::{Value, json};
use vault_passkeys::{authenticate, excluded, matches, register};

const ORIGIN: &str = "https://login.example.com";
const CHALLENGE: &str = "AAECAwQFBgcICQoLDA0ODw";
fn creation(alg: i32) -> Value {
    json!({"rp":{"name":"Example","id":"example.com"},"user":{"id":"AQ","name":"ada","displayName":"Ada"},
           "pubKeyCredParams":[{"type":"public-key","alg":alg}],"challenge":CHALLENGE,
           "extensions":{"prf":{"eval":{"first":"AQ","second":"Ag"}}}})
}
fn get() -> Value {
    json!({"rpId":"example.com","challenge":CHALLENGE,"extensions":{"prf":{"eval":{"first":"AQ","second":"Ag"}}}})
}
fn bytes(v: &Value) -> Vec<u8> {
    B64.decode(v.as_str().unwrap().as_bytes()).unwrap()
}

#[test]
fn independent_verification_and_restore() {
    for alg in [-7, -8] {
        let (record, created) = register(ORIGIN, &creation(alg), true).unwrap();
        assert_eq!(created["type"], "public-key");
        assert_eq!(created["rawId"], created["id"]);
        assert_eq!(created["response"]["publicKeyAlgorithm"], alg);
        let restored = String::from_utf8(record.into_bytes()).unwrap();
        let signed = authenticate(ORIGIN, &get(), true, &restored).unwrap();
        assert_eq!(signed["id"], created["id"]);
        assert_eq!(signed["response"]["userHandle"], "AQ");
        let pubkey = bytes(&created["response"]["publicKey"]);
        let verifier = if alg == -7 {
            UnparsedPublicKey::new(
                &signature::ECDSA_P256_SHA256_ASN1,
                &pubkey[pubkey.len() - 65..],
            )
        } else {
            UnparsedPublicKey::new(&signature::ED25519, &pubkey[pubkey.len() - 32..])
        };
        let mut data = bytes(&signed["response"]["authenticatorData"]);
        assert_eq!(&data[..32], digest(&SHA256, b"example.com").as_ref());
        assert_eq!(data[32] & 5, 1);
        let client = bytes(&signed["response"]["clientDataJSON"]);
        let fields: Value = serde_json::from_slice(&client).unwrap();
        assert_eq!(fields["origin"], ORIGIN);
        assert_eq!(fields["type"], "webauthn.get");
        assert_eq!(fields["challenge"], CHALLENGE);
        data.extend_from_slice(digest(&SHA256, &client).as_ref());
        verifier
            .verify(&data, &bytes(&signed["response"]["signature"]))
            .unwrap();
        let prf = &signed["clientExtensionResults"]["prf"]["results"];
        assert_eq!(bytes(&prf["first"]).len(), 32);
        assert_ne!(prf["first"], prf["second"]);
        assert_eq!(created["clientExtensionResults"]["prf"]["results"], *prf);
    }
}

#[test]
fn checks_consent_rp_and_selection() {
    let mut options = creation(-7);
    assert!(register(ORIGIN, &options, false).is_err());
    assert!(register(ORIGIN, &creation(-257), true).is_err());
    for origin in [
        "https://badexample.com",
        "http://login.example.com",
        "https://example.com.bad.test",
        "https://user@login.example.com",
        "https://login.example.com/redirect",
    ] {
        assert!(register(origin, &options, true).is_err());
    }
    let (record, cred) = register(ORIGIN, &options, true).unwrap();
    let mut req = get();
    assert!(matches(ORIGIN, &req, &record));
    assert!(authenticate(ORIGIN, &req, false, &record).is_err());
    assert!(authenticate("https://example.org", &req, true, &record).is_err());
    assert!(authenticate(ORIGIN, &req, true, "").is_err());
    options["excludeCredentials"] = json!([{"type":"public-key","id":cred["id"]}]);
    assert!(excluded(ORIGIN, &options, &record));
    req["allowCredentials"] = json!([{"type":"public-key","id":"AQ"}]);
    assert!(!matches(ORIGIN, &req, &record));
    assert!(authenticate(ORIGIN, &req, true, &record).is_err());
    req["allowCredentials"] = options["excludeCredentials"].clone();
    assert!(authenticate(ORIGIN, &req, true, &record).is_ok());
    req["rpId"] = json!("login.example.com");
    assert!(authenticate(ORIGIN, &req, true, &record).is_err());
    req["rpId"] = json!("com");
    assert!(authenticate(ORIGIN, &req, true, &record).is_err());
    options["rp"]["id"] = json!("com");
    assert!(register(ORIGIN, &options, true).is_err());
}

#[test]
fn negotiation_and_uv() {
    let mut options = creation(-257);
    options["pubKeyCredParams"]
        .as_array_mut()
        .unwrap()
        .push(json!({"type":"public-key","alg":-7}));
    let (record, cred) = register(ORIGIN, &options, true).unwrap();
    assert_eq!(cred["response"]["publicKeyAlgorithm"], -7);
    options["authenticatorSelection"] = json!({"userVerification":"required"});
    assert!(register(ORIGIN, &options, true).is_err());
    let mut req = get();
    req["userVerification"] = json!("required");
    assert!(authenticate(ORIGIN, &req, true, &record).is_err());
}

#[test]
fn webauthn_prf_known_answers() {
    // W3C WebAuthn §10.1 PRF preprocessing with CTAP hmac-secret. Independent
    // Python hashlib/hmac fixture for a synthetic CredRandom of 00..1f.
    let (record, created) = register(ORIGIN, &creation(-7), true).unwrap();
    let mut fixture: Value = serde_json::from_str(&record).unwrap();
    fixture["up"] = json!(B64.encode(&(0..32).collect::<Vec<_>>()));
    let record = fixture.to_string();
    let expected = json!({
        "first":"_ekHAWeha47SwCiPMUA-F6ol6YB0CHaIpLPwj9sEolI",
        "second":"3eykv3WwR-1x7S5kiVw9TuZIe-74ZE4icWnkzEr1fgw"
    });
    let mut req = get();
    let result = authenticate(ORIGIN, &req, true, &record).unwrap();
    assert_eq!(result["clientExtensionResults"]["prf"]["results"], expected);
    let id = created["id"].as_str().unwrap();
    req["allowCredentials"] = json!([{"id":id,"type":"public-key"}]);
    req["extensions"] = json!({"prf":{"evalByCredential":{(id):{"first":"AQ","second":"Ag"}}}});
    let result = authenticate(ORIGIN, &req, true, &record).unwrap();
    assert_eq!(result["clientExtensionResults"]["prf"]["results"], expected);
}

#[test]
fn reject_untrusted_contexts_and_private_extensions() {
    let (record, _) = register(ORIGIN, &creation(-7), true).unwrap();
    for extra in [
        json!({"crossOrigin":true}),
        json!({"topOrigin":"https://example.org"}),
        json!({"extensions":{"prfAlreadyHashed":{"eval":{"first":"AA"}}}}),
        json!({"extensions":{"appid":"https://example.org"}}),
    ] {
        let mut options = get();
        options
            .as_object_mut()
            .unwrap()
            .extend(extra.as_object().unwrap().clone());
        assert!(authenticate(ORIGIN, &options, true, &record).is_err());
    }
}

#[test]
fn local_development_and_no_extensions() {
    let origin = "http://localhost:8080";
    let mut options = creation(-7);
    options.as_object_mut().unwrap().remove("extensions");
    options["rp"]["id"] = json!("localhost");
    let (record, _) = register(origin, &options, true).unwrap();
    let req = json!({"challenge":CHALLENGE,"allowCredentials":[]});
    assert!(authenticate(origin, &req, true, &record).is_ok());
    assert!(authenticate("http://not.localhost:8080", &req, true, &record).is_err());
}

#[test]
fn attestation_matches_browser_response() {
    use passkey_crypto::coset::cbor::{self, Value as Cbor};
    for alg in [-7, -8] {
        let (_, created) = register(ORIGIN, &creation(alg), true).unwrap();
        let response = &created["response"];
        let client: Value = serde_json::from_slice(&bytes(&response["clientDataJSON"])).unwrap();
        assert_eq!(client["type"], "webauthn.create");
        assert_eq!(client["origin"], ORIGIN);
        assert_eq!(client["challenge"], CHALLENGE);
        let object: Cbor =
            cbor::from_reader(bytes(&response["attestationObject"]).as_slice()).unwrap();
        let get = |name: &str| {
            object
                .as_map()
                .unwrap()
                .iter()
                .find(|(key, _)| key.as_text() == Some(name))
                .map(|(_, v)| v)
                .unwrap()
        };
        assert_eq!(get("fmt").as_text(), Some("none"));
        assert!(get("attStmt").as_map().unwrap().is_empty());
        let data = get("authData").as_bytes().unwrap();
        assert_eq!(*data, bytes(&response["authenticatorData"]));
        assert_eq!(data[32] & 0x45, 0x41);
        let size = u16::from_be_bytes([data[53], data[54]]) as usize;
        assert_eq!(data[55..55 + size], bytes(&created["rawId"]));
        let key: Cbor = cbor::from_reader(&data[55 + size..]).unwrap();
        let labels = key.as_map().unwrap();
        assert!(
            labels
                .iter()
                .any(|(k, v)| *k == Cbor::from(3) && *v == Cbor::from(alg))
        );
        assert!(!labels.iter().any(|(k, _)| *k == Cbor::from(-4)));
    }
}
