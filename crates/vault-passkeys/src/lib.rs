//! Offline WebAuthn ceremonies for the trusted local approval handler. The
//! caller must obtain the serialized origin from a verified top-level browser
//! context and bind approval to the exact request, credential and generation.
//! Only the public response goes to the browser. The opaque record belongs
//! exclusively in a protected field of the encrypted vault.
use async_trait::async_trait;
use data_encoding::BASE64URL_NOPAD as B64;
use futures_executor::block_on;
use passkey_authenticator::{
    Authenticator, UiHint, UserCheck, UserValidationMethod, extensions::HmacSecretConfig,
};
use passkey_client::{Client, DefaultClientData, Origin, RpIdVerifier};
use passkey_crypto::{AvailableBackend, CoseKey, coset::CborSerializable, iana::Algorithm};
use passkey_types::{
    CredentialExtensions, Passkey, StoredHmacSecret,
    ctap2::{Aaguid, Ctap2Error},
    webauthn,
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use url::Url;
use zeroize::{ZeroizeOnDrop, Zeroizing};

#[derive(Debug)]
pub struct Error;
impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("passkey request denied")
    }
}
impl std::error::Error for Error {}

// Consent proves user presence only. A request requiring verification must
// fail until a trusted verification method has actually been integrated.
struct Approval(bool);
#[async_trait]
impl UserValidationMethod for Approval {
    type PasskeyItem = Passkey;
    async fn check_user<'a>(
        &self,
        _: UiHint<'a, Passkey>,
        _: bool,
        verification: bool,
    ) -> Result<UserCheck, Ctap2Error> {
        if !self.0 || verification {
            return Err(Ctap2Error::OperationDenied);
        }
        Ok(UserCheck {
            presence: true,
            verification: false,
        })
    }
    fn is_presence_enabled(&self) -> bool {
        true
    }
    fn is_verification_enabled(&self) -> Option<bool> {
        None
    }
}

type LocalClient =
    Client<Option<Passkey>, Approval, AvailableBackend, public_suffix::PublicSuffixList, ()>;
fn client(approved: bool, key: Option<Passkey>) -> Result<LocalClient, Error> {
    if !approved {
        return Err(Error);
    }
    let mut auth = Authenticator::new(
        Aaguid::new_empty(),
        key,
        Approval(approved),
        AvailableBackend,
    )
    .hmac_secret(HmacSecretConfig::new_without_uv().enable_on_make_credential());
    auth.set_algorithms(&[Algorithm::ES256, Algorithm::EdDSA])
        .map_err(|_| Error)?;
    auth.set_make_credentials_with_signature_counter(false);
    Ok(Client::new(auth)
        .allows_insecure_localhost(true)
        .user_verification_when_preferred(false))
}

#[derive(Serialize, Deserialize, ZeroizeOnDrop)]
#[serde(deny_unknown_fields)]
struct Record {
    version: u8,
    rp: String,
    id: String,
    user: String,
    cose: String,
    uv: Option<String>,
    up: Option<String>,
}

fn decode(s: &str) -> Result<Vec<u8>, Error> {
    B64.decode(s.as_bytes()).map_err(|_| Error)
}
impl Record {
    fn save(key: &Passkey) -> Result<String, Error> {
        let bytes = Zeroizing::new(key.key.clone().to_vec().map_err(|_| Error)?);
        let secrets = key.extensions.hmac_secret.as_ref();
        let record = Self {
            version: 1,
            rp: key.rp_id.clone(),
            id: B64.encode(&key.credential_id),
            user: B64.encode(key.user_handle.as_ref().ok_or(Error)?),
            cose: B64.encode(&bytes),
            uv: secrets.map(|s| B64.encode(&s.cred_with_uv)),
            up: secrets
                .and_then(|s| s.cred_without_uv.as_ref())
                .map(|v| B64.encode(v)),
        };
        serde_json::to_string(&record).map_err(|_| Error)
    }

    fn load(record: &str, rp: &str) -> Result<Self, Error> {
        if record.len() > 16384 {
            return Err(Error);
        }
        let data: Self = serde_json::from_str(record).map_err(|_| Error)?;
        if data.version != 1
            || data.rp != rp
            || !(16..=1023).contains(&decode(&data.id)?.len())
            || !(1..=64).contains(&decode(&data.user)?.len())
        {
            return Err(Error);
        }
        Ok(data)
    }

    fn credential(&self) -> Result<Passkey, Error> {
        let key = CoseKey::from_slice(&Zeroizing::new(decode(&self.cose)?)).map_err(|_| Error)?;
        let hmac_secret = match (&self.uv, &self.up) {
            (Some(uv), Some(up)) => {
                let secret = StoredHmacSecret {
                    cred_with_uv: decode(uv)?,
                    cred_without_uv: Some(decode(up)?),
                };
                if secret.cred_with_uv.len() != 32
                    || secret
                        .cred_without_uv
                        .as_ref()
                        .is_none_or(|v| v.len() != 32)
                {
                    return Err(Error);
                }
                Some(secret)
            }
            (None, None) => None,
            _ => return Err(Error),
        };
        Ok(Passkey {
            key,
            credential_id: decode(&self.id)?.into(),
            rp_id: self.rp.clone(),
            user_handle: Some(decode(&self.user)?.into()),
            username: None,
            user_display_name: None,
            counter: None,
            extensions: CredentialExtensions { hmac_secret },
        })
    }
}

fn context(origin: &str, options: &Value, create: bool) -> Result<(Url, String), Error> {
    // Accept only top-level requests. In particular, never let a web caller
    // supply a pre-hashed salt that avoids WebAuthn PRF domain separation.
    if options.get("crossOrigin").is_some_and(|v| v != false)
        || options.get("topOrigin").is_some()
        || ["prfAlreadyHashed", "appid", "appidExclude"]
            .iter()
            .any(|key| options["extensions"].get(*key).is_some())
    {
        return Err(Error);
    }
    let url = Url::parse(origin).map_err(|_| Error)?;
    if url.origin().ascii_serialization() != origin
        || !(url.scheme() == "https"
            || (url.scheme() == "http" && url.domain() == Some("localhost")))
    {
        return Err(Error);
    }
    let requested = if create {
        options["rp"].get("id")
    } else {
        options.get("rpId")
    };
    let rp = requested.map(|v| v.as_str().ok_or(Error)).transpose()?;
    let verifier = RpIdVerifier::new(public_suffix::DEFAULT_PROVIDER, None::<()>)
        .allows_insecure_localhost(true);
    let rp = block_on(verifier.assert_domain(&Origin::from(&url), rp))
        .map_err(|_| Error)?
        .to_string();
    let challenge = decode(options["challenge"].as_str().ok_or(Error)?)?;
    if !(16..=4096).contains(&challenge.len())
        || options["userVerification"] == "required"
        || options["authenticatorSelection"]["userVerification"] == "required"
        || options["authenticatorSelection"]["authenticatorAttachment"] == "cross-platform"
    {
        return Err(Error);
    }
    Ok((url, rp))
}

fn descriptors(options: &Value, field: &str, id: &str, default: bool) -> Result<bool, Error> {
    let Some(list) = options.get(field) else {
        return Ok(default);
    };
    let list = list.as_array().ok_or(Error)?;
    if list.is_empty() {
        return Ok(default);
    }
    let mut matched = false;
    for item in list {
        let value = item["id"].as_str().ok_or(Error)?;
        if item["type"] != "public-key" || !(1..=1023).contains(&decode(value)?.len()) {
            return Err(Error);
        }
        matched |= value == id;
    }
    Ok(matched)
}

fn selected(origin: &str, options: &Value, record: &str) -> Result<(Url, Record), Error> {
    let (url, rp) = context(origin, options, false)?;
    let data = Record::load(record, &rp)?;
    if !descriptors(options, "allowCredentials", &data.id, true)? {
        return Err(Error);
    }
    Ok((url, data))
}

pub fn matches(origin: &str, options: &Value, record: &str) -> bool {
    selected(origin, options, record).is_ok()
}

pub fn excluded(origin: &str, options: &Value, record: &str) -> bool {
    let Ok((_, rp)) = context(origin, options, true) else {
        return false;
    };
    let Ok(data) = Record::load(record, &rp) else {
        return false;
    };
    descriptors(options, "excludeCredentials", &data.id, false).unwrap_or(true)
}

pub fn register(origin: &str, options: &Value, approved: bool) -> Result<(String, Value), Error> {
    let (url, _) = context(origin, options, true)?;
    descriptors(options, "excludeCredentials", "", false)?;
    if !(1..=64).contains(&decode(options["user"]["id"].as_str().ok_or(Error)?)?.len()) {
        return Err(Error);
    }
    let mut options = options.clone();
    let algorithms = options["pubKeyCredParams"].as_array_mut().ok_or(Error)?;
    algorithms.retain(|a| a["type"] == "public-key" && matches!(a["alg"].as_i64(), Some(-7 | -8)));
    if algorithms.is_empty() {
        return Err(Error);
    }
    let request: webauthn::CredentialCreationOptions =
        serde_json::from_value(json!({"publicKey":options})).map_err(|_| Error)?;
    let mut client = client(approved, None)?;
    let created = block_on(client.register(&url, request, DefaultClientData)).map_err(|_| Error)?;
    let key = client.authenticator().store().as_ref().ok_or(Error)?;
    Ok((
        Record::save(key)?,
        serde_json::to_value(created).map_err(|_| Error)?,
    ))
}

pub fn authenticate(
    origin: &str,
    options: &Value,
    approved: bool,
    record: &str,
) -> Result<Value, Error> {
    if !approved {
        return Err(Error);
    }
    let (url, data) = selected(origin, options, record)?;
    let mut request: webauthn::CredentialRequestOptions =
        serde_json::from_value(json!({"publicKey":options})).map_err(|_| Error)?;
    if request
        .public_key
        .allow_credentials
        .as_ref()
        .is_some_and(Vec::is_empty)
    {
        request.public_key.allow_credentials = None;
    }
    let mut client = client(approved, Some(data.credential()?))?;
    let signed =
        block_on(client.authenticate(&url, request, DefaultClientData)).map_err(|_| Error)?;
    serde_json::to_value(signed).map_err(|_| Error)
}
