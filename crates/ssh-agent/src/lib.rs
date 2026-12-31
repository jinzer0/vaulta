//! Vault-hosted OpenSSH agent. No on-disk keys or persistent signing grants.
mod socket;
pub use socket::Agent;

use serde_json::{Value, json};
use signature::{Signer, Verifier};
use ssh_key::{
    Algorithm, Certificate, EcdsaCurve, HashAlg, LineEnding, PrivateKey, Signature,
    certificate::CertType, getrandom::SysRng, rand_core::UnwrapErr,
};
use std::{
    fmt,
    time::{SystemTime, UNIX_EPOCH},
};

pub trait Backend: Send + Sync + 'static {
    fn sessions(&self) -> Vec<(String, u64)>;
    fn entries(&self, vault: &str, generation: u64) -> Vec<Value>;
    /// Changes whenever the app revokes temporary signing grants.
    fn revision(&self) -> u64;
    /// Ask for approval in the request's original session and revision.
    /// 1 grants once, 2 grants this socket for five minutes. All other values deny.
    fn approve(
        &self,
        pid: i32,
        fingerprint: &str,
        title: &str,
        session: &(String, u64),
        revision: u64,
    ) -> u32;
    /// Serialize send with app revocation and session lock. The callback
    /// rechecks revision() under that guard, so revision must be lock-free.
    fn deliver(&self, sessions: &[(String, u64)], send: impl FnOnce());
}

#[derive(Debug)]
pub struct Error;
impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("invalid SSH key or request")
    }
}
impl std::error::Error for Error {}
impl From<ssh_key::Error> for Error {
    fn from(_: ssh_key::Error) -> Self {
        Error
    }
}

fn certificate(key: &PrivateKey, text: &str) -> Result<Certificate, Error> {
    let cert = Certificate::from_openssh(text)?;
    if cert.cert_type() != CertType::User
        || cert.public_key() != key.public_key().key_data()
        || cert.valid_after() >= cert.valid_before()
    {
        return Err(Error);
    }
    // The remote server decides CA trust and authorized principals.
    cert.verify_signature()?;
    Ok(cert)
}

pub fn dispatch(request: &Value, _entry: Option<&Value>) -> Result<Value, Error> {
    let key = match request["op"].as_str() {
        Some("sshGenerate") => {
            let algorithm = match request["algorithm"].as_str() {
                Some("ed25519") => Algorithm::Ed25519,
                Some("ecdsa") => Algorithm::Ecdsa {
                    curve: EcdsaCurve::NistP256,
                },
                Some("rsa") => Algorithm::Rsa { hash: None },
                _ => return Err(Error),
            };
            PrivateKey::random(&mut UnwrapErr(SysRng), algorithm)?
        }
        Some("sshImport") => {
            let key = PrivateKey::from_openssh(request["privateKey"].as_str().ok_or(Error)?)?;
            let key = if key.is_encrypted() {
                key.decrypt(request["passphrase"].as_str().ok_or(Error)?)?
            } else {
                key
            };
            let flags = if matches!(key.algorithm(), Algorithm::Rsa { .. }) {
                4
            } else {
                0
            };
            sign(&key, b"Vaulta SSH import validation", flags).ok_or(Error)?;
            key
        }
        _ => return Err(Error),
    };
    let text = request["certificate"].as_str().unwrap_or_default().trim();
    let (after, before) = if text.is_empty() {
        Default::default()
    } else {
        let cert = certificate(&key, text)?;
        (
            cert.valid_after().to_string(),
            cert.valid_before().to_string(),
        )
    };
    Ok(
        json!({"privateKey":key.to_openssh(LineEnding::LF)?.as_str(),
        "publicKey":key.public_key().to_openssh()?,
        "fingerprint":key.fingerprint(HashAlg::Sha256).to_string(),
        "certificate":text,"validAfter":after,"validBefore":before}),
    )
}

fn sign(key: &PrivateKey, data: &[u8], flags: u32) -> Option<Signature> {
    // OpenSSH RSA SHA-2 flags. Refuse legacy SHA-1.
    let sig = if let Some(pair) = key.key_data().rsa() {
        let hash = match flags {
            2 => HashAlg::Sha256,
            4 => HashAlg::Sha512,
            _ => return None,
        };
        (pair, Some(hash)).try_sign(data).ok()?
    } else if flags == 0
        && matches!(
            key.algorithm(),
            Algorithm::Ed25519 | Algorithm::Ecdsa { .. }
        )
    {
        key.try_sign(data).ok()?
    } else {
        return None;
    };
    Verifier::verify(key.public_key(), data, &sig).ok()?;
    Some(sig)
}

#[derive(PartialEq, Eq, Clone)]
struct Identity {
    session: (String, u64),
    id: String,
    title: String,
    blob: Vec<u8>,
    fingerprint: String,
    after: u64,
    before: u64,
}
impl Identity {
    fn active(&self) -> bool {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .is_ok_and(|now| (self.after..self.before).contains(&now.as_secs()))
    }
    fn parse(session: &(String, u64), entry: &mut Value) -> Option<(Self, PrivateKey)> {
        let Value::String(secret) = entry["password"].take() else {
            return None;
        };
        let secret = zeroize::Zeroizing::new(secret);
        if entry["kind"] != "ssh" || entry["trashed"] == true {
            return None;
        }
        let fields = entry["fields"].as_array()?;
        let field = |name: &str| {
            let mut matches = fields.iter().filter(|f| f["name"] == name);
            let value = match matches.next() {
                Some(f) => f["value"].as_str()?,
                None => "",
            };
            matches.next().is_none().then_some(value)
        };
        if field("Vaulta.agent")? != "true" {
            return None;
        }
        let key = PrivateKey::from_openssh(secret.as_str()).ok()?;
        if key.is_encrypted() {
            return None;
        }
        let (blob, after, before) = match field("Vaulta.certificate")?.trim() {
            "" => (key.public_key().to_bytes().ok()?, 0, u64::MAX),
            text => {
                let cert = certificate(&key, text).ok()?;
                (
                    cert.to_bytes().ok()?,
                    cert.valid_after(),
                    cert.valid_before(),
                )
            }
        };
        let identity = Self {
            session: session.clone(),
            id: entry["id"].as_str()?.into(),
            title: entry["title"].as_str()?.into(),
            blob,
            fingerprint: key.fingerprint(HashAlg::Sha256).to_string(),
            after,
            before,
        };
        identity.active().then_some((identity, key))
    }
}
