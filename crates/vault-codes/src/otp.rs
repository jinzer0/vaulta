use crate::Error::{self, InvalidOtp};
use data_encoding::{BASE32, BASE32_NOPAD, HEXLOWER};
use md5::{Digest, Md5};
use percent_encoding::percent_decode_str;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use totp_rs::{Algorithm, Builder};
use zeroize::Zeroizing;

pub(crate) fn decode_component(input: &str) -> Result<Zeroizing<String>, Error> {
    for (index, byte) in input.bytes().enumerate() {
        if byte == b'%'
            && !input
                .as_bytes()
                .get(index + 1..index + 3)
                .is_some_and(|pair| pair.iter().all(u8::is_ascii_hexdigit))
        {
            return Err(InvalidOtp);
        }
    }
    let text = Zeroizing::new(
        percent_decode_str(input)
            .decode_utf8()
            .map_err(|_| InvalidOtp)?
            .into_owned(),
    );
    if text.chars().any(char::is_control) {
        return Err(InvalidOtp);
    }
    Ok(text)
}

fn decode_key(text: &str) -> Result<Vec<u8>, Error> {
    let mut base32 = Zeroizing::new(text.replace(' ', ""));
    base32.make_ascii_uppercase();
    let encoding = if base32.ends_with('=') {
        BASE32
    } else {
        BASE32_NOPAD
    };
    let key = encoding.decode(base32.as_bytes()).map_err(|_| InvalidOtp)?;
    // Legacy providers issue 80-bit seeds. Vaulta imports them but never creates them.
    if !(10..=512).contains(&key.len()) {
        return Err(InvalidOtp);
    }
    Ok(key)
}

fn result(code: String, period: u64, seconds: u64) -> Value {
    json!({"code":code,"remaining":period-seconds%period})
}

fn mobile_otp(secret: &str, pin: &str, seconds: u64) -> Result<Value, Error> {
    if secret.len() != 16
        || !secret.bytes().all(|b| b.is_ascii_hexdigit())
        || pin.len() != 4
        || !pin.bytes().all(|b| b.is_ascii_digit())
    {
        return Err(InvalidOtp);
    }
    // Historical Mobile-OTP format only. The secret is text, not decoded bytes.
    let digest = Md5::new()
        .chain_update((seconds / 10).to_string())
        .chain_update(secret)
        .chain_update(pin)
        .finalize();
    Ok(result(HEXLOWER.encode(&digest[..3]), 10, seconds))
}

pub fn otp(uri: &str, unix_seconds: u64) -> Result<Value, Error> {
    if uri.len() > 8192 || uri.contains('#') || uri.chars().any(char::is_control) {
        return Err(InvalidOtp);
    }
    let mut params = BTreeMap::new();
    let mode = if let Some(key) = uri.strip_prefix("steam://") {
        params.insert("secret", Zeroizing::new(key.to_owned()));
        "steam"
    } else if uri.contains("://") {
        let (provider, query) = uri.split_once('?').ok_or(InvalidOtp)?;
        let (mode, label) = if let Some(label) = provider.strip_prefix("motp://") {
            ("motp", label)
        } else {
            provider
                .strip_prefix("otpauth://")
                .and_then(|s| s.split_once('/'))
                .ok_or(InvalidOtp)?
        };
        if decode_component(label)?.trim().is_empty() {
            return Err(InvalidOtp);
        }
        for field in query.split('&') {
            let (key, value) = field.split_once('=').ok_or(InvalidOtp)?;
            if params.insert(key, decode_component(value)?).is_some() {
                return Err(InvalidOtp);
            }
        }
        params.remove("issuer");
        mode
    } else {
        params.insert("secret", Zeroizing::new(uri.to_owned()));
        "totp"
    };

    let secret = params.remove("secret").ok_or(InvalidOtp)?;
    let builder = match mode {
        "motp" => {
            let pin = params.remove("pin").ok_or(InvalidOtp)?;
            if !params.is_empty() {
                return Err(InvalidOtp);
            }
            return mobile_otp(&secret, &pin, unix_seconds);
        }
        "steam" => Builder::new_steam(),
        "totp" => {
            let algorithm = params
                .remove("algorithm")
                .map_or(Ok(Algorithm::SHA1), |v| v.parse().map_err(|_| InvalidOtp))?;
            for field in ["digits", "period"] {
                if params
                    .get(field)
                    .is_some_and(|v| !v.bytes().all(|b| b.is_ascii_digit()))
                {
                    return Err(InvalidOtp);
                }
            }
            let digits = params
                .remove("digits")
                .map_or(Ok(6u8), |v| v.parse().map_err(|_| InvalidOtp))?;
            let period = params
                .remove("period")
                .map_or(Ok(30u64), |v| v.parse().map_err(|_| InvalidOtp))?;
            if algorithm == Algorithm::Steam
                || !(6..=8).contains(&digits)
                || !(1..=3600).contains(&period)
            {
                return Err(InvalidOtp);
            }
            Builder::new()
                .with_algorithm(algorithm)
                .with_digits(digits)
                .with_step_duration(period)
        }
        _ => return Err(InvalidOtp),
    };
    if !params.is_empty() {
        return Err(InvalidOtp);
    }
    // Manual validation above allows existing short keys, while enforcing step
    // and digit bounds before calling the legacy-compatible builder.
    let totp = builder
        .with_secret(decode_key(&secret)?)
        .build_noncompliant();
    Ok(result(
        totp.generate(unix_seconds).to_string(),
        totp.step(),
        unix_seconds,
    ))
}
