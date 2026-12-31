//! Authenticator export wire format (unofficial field numbers documented at
//! https://github.com/qistoph/otp_export/blob/master/OtpMigration.proto).
use crate::{
    Error::{self, InvalidMigration},
    otp::decode_component,
};
use data_encoding::{BASE32_NOPAD, BASE64, BASE64_NOPAD, BASE64URL, BASE64URL_NOPAD};
use percent_encoding::{NON_ALPHANUMERIC, utf8_percent_encode};
use prost::Message;
use zeroize::{Zeroize, Zeroizing};

#[derive(Message)]
struct Batch {
    #[prost(message, repeated, tag = "1")]
    entries: Vec<Account>,
    #[prost(int32, tag = "2")]
    version: i32,
    #[prost(int32, tag = "3")]
    size: i32,
    #[prost(int32, tag = "4")]
    index: i32,
}

#[derive(Message)]
struct Account {
    #[prost(bytes = "vec", tag = "1")]
    secret: Vec<u8>,
    #[prost(string, tag = "2")]
    name: String,
    #[prost(string, tag = "3")]
    issuer: String,
    #[prost(int32, tag = "4")]
    algorithm: i32,
    #[prost(int32, tag = "5")]
    digits: i32,
    #[prost(int32, tag = "6")]
    kind: i32,
    #[prost(int64, tag = "7")]
    counter: i64,
}

impl Drop for Account {
    fn drop(&mut self) {
        self.secret.zeroize()
    }
}

impl Account {
    fn uri(&self) -> Result<String, Error> {
        if self.kind != 2
            || self.counter != 0
            || !(10..=512).contains(&self.secret.len())
            || self.name.trim().is_empty()
            || self
                .name
                .chars()
                .chain(self.issuer.chars())
                .any(char::is_control)
        {
            return Err(InvalidMigration);
        }
        let algorithm = match self.algorithm {
            1 => "SHA1",
            2 => "SHA256",
            3 => "SHA512",
            _ => return Err(InvalidMigration),
        };
        let digits = match self.digits {
            1 => 6,
            2 => 8,
            _ => return Err(InvalidMigration),
        };
        let name = utf8_percent_encode(&self.name, NON_ALPHANUMERIC);
        let secret = Zeroizing::new(BASE32_NOPAD.encode(&self.secret));
        let mut uri = format!(
            "otpauth://totp/{name}?secret={}&algorithm={algorithm}&digits={digits}",
            secret.as_str()
        );
        if !self.issuer.is_empty() {
            uri.push_str("&issuer=");
            uri.extend(utf8_percent_encode(&self.issuer, NON_ALPHANUMERIC));
        }
        if uri.len() > 8192 {
            return Err(InvalidMigration);
        }
        Ok(uri)
    }
}

/// Decode one complete export. Reject incomplete batches or unsupported accounts
/// as a whole so an import cannot silently lose an account.
pub fn migration(uri: &str) -> Result<Vec<String>, Error> {
    if uri.len() > 65536 {
        return Err(InvalidMigration);
    }
    let data = uri
        .strip_prefix("otpauth-migration://offline?data=")
        .ok_or(InvalidMigration)?;
    let encoded = decode_component(data).map_err(|_| InvalidMigration)?;
    let decoded = Zeroizing::new(
        [BASE64, BASE64_NOPAD, BASE64URL, BASE64URL_NOPAD]
            .iter()
            .find_map(|encoding| encoding.decode(encoded.as_bytes()).ok())
            .ok_or(InvalidMigration)?,
    );
    let batch = Batch::decode(decoded.as_slice()).map_err(|_| InvalidMigration)?;
    if batch.version != 1 || batch.size != 1 || batch.index != 0 || batch.entries.is_empty() {
        return Err(InvalidMigration);
    }
    batch.entries.iter().map(Account::uri).collect()
}
