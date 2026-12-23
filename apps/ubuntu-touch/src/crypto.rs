//! Wire compatible with core's MHT1 envelope. No plaintext fallback on auth failure.
use aes_gcm::{aead::Aead, Aes256Gcm, KeyInit, Nonce};
use argon2::{Algorithm, Argon2, Params, Version};
use base64::{engine::general_purpose::STANDARD, Engine};
use rand::{rngs::OsRng, RngCore};
use zeroize::Zeroizing;

const MAGIC: &[u8; 4] = b"MHT1";
const INVALID: &str = "MHT1_INVALID";

fn derive(passphrase: &str, salt: &[u8]) -> Result<Zeroizing<[u8; 32]>, String> {
    if passphrase.is_empty() {
        return Err("MHT1_PASSPHRASE_REQUIRED".into());
    }
    let mut key = Zeroizing::new([0; 32]);
    let params = Params::new(19456, 2, 1, Some(32)).map_err(|_| "MHT1_KDF_FAILED")?;
    Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
        .hash_password_into(passphrase.as_bytes(), salt, &mut *key)
        .map_err(|_| "MHT1_KDF_FAILED")?;
    Ok(key)
}

fn seal(
    passphrase: &str,
    plaintext: &[u8],
    salt: &[u8; 16],
    nonce: &[u8; 12],
) -> Result<String, String> {
    let key = derive(passphrase, salt)?;
    let ciphertext = Aes256Gcm::new((&*key).into())
        .encrypt(nonce.into(), plaintext)
        .map_err(|_| "MHT1_ENCRYPT_FAILED")?;
    Ok(STANDARD.encode([MAGIC.as_slice(), salt, nonce, &ciphertext].concat()))
}

pub fn encrypt(passphrase: &str, plaintext: &[u8]) -> Result<String, String> {
    let mut salt = [0; 16];
    let mut nonce = [0; 12];
    OsRng
        .try_fill_bytes(&mut salt)
        .and_then(|_| OsRng.try_fill_bytes(&mut nonce))
        .map_err(|_| "MHT1_RANDOM_FAILED")?;
    seal(passphrase, plaintext, &salt, &nonce)
}

pub fn decrypt(passphrase: &str, body: &str) -> Result<Vec<u8>, String> {
    let raw = STANDARD.decode(body.trim()).map_err(|_| INVALID)?;
    if raw.len() < 32 + 16 || !raw.starts_with(MAGIC) {
        return Err(INVALID.into());
    }
    let key = derive(passphrase, &raw[4..20])?;
    Aes256Gcm::new((&*key).into())
        .decrypt(Nonce::from_slice(&raw[20..32]), &raw[32..])
        .map_err(|_| "MHT1_AUTH_FAILED".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn golden_vector() {
        let v: serde_json::Value = serde_json::from_str(include_str!(
            "../../../tests/fixtures/mht1-golden-vector.json"
        ))
        .unwrap();
        let field = |name: &str| v[name].as_str().unwrap();
        let hex = |name: &str| {
            (0..field(name).len())
                .step_by(2)
                .map(|i| u8::from_str_radix(&field(name)[i..i + 2], 16).unwrap())
                .collect::<Vec<_>>()
        };
        let pass = field("passphrase");
        let plain = field("plaintext").as_bytes();
        let salt = hex("saltHex").try_into().unwrap();
        let nonce = hex("nonceHex").try_into().unwrap();
        let body = seal(pass, plain, &salt, &nonce).unwrap();
        assert_eq!(
            derive(pass, &salt).unwrap().as_slice(),
            hex("derivedKeyHex")
        );
        assert_eq!(STANDARD.decode(&body).unwrap()[32..], hex("ciphertextHex"));
        assert_eq!(body, field("payloadBase64"));
        assert_eq!(decrypt(pass, field("payloadBase64")).unwrap(), plain);
    }

    #[test]
    fn fresh_randomness_and_authenticated_binary() {
        let plain = b"\x00\xff";
        let body = encrypt("pass", plain).unwrap();
        let mut raw = STANDARD.decode(&body).unwrap();
        let second = STANDARD.decode(encrypt("pass", plain).unwrap()).unwrap();
        assert_ne!(raw[4..20], second[4..20]);
        assert_ne!(raw[20..32], second[20..32]);
        assert_eq!(decrypt("pass", &body).unwrap(), plain);
        assert!(decrypt("wrong", &body).is_err());
        *raw.last_mut().unwrap() ^= 1;
        assert!(decrypt("pass", &STANDARD.encode(&raw)).is_err());
        raw[0] ^= 1;
        assert_eq!(decrypt("pass", &STANDARD.encode(raw)).unwrap_err(), INVALID);
        for bad in ["", "!", "TUhUMQ=="] {
            assert!(decrypt("pass", bad).is_err());
        }
    }
}
