use crate::msg;
use aes_gcm::aead::{Aead, KeyInit};
use aes_gcm::{Aes256Gcm, Nonce};
use argon2::Argon2;
use base64::{engine::general_purpose::STANDARD, Engine as _};
use rand::RngCore;

const MAGIC: &[u8; 4] = b"MHT1";
const SALT_LEN: usize = 16;
const NONCE_LEN: usize = 12;

fn derive_key(passphrase: &str, salt: &[u8]) -> Result<[u8; 32], String> {
    let mut key = [0u8; 32];
    Argon2::default()
        .hash_password_into(passphrase.as_bytes(), salt, &mut key)
        .map_err(|e| format!("{}: {e}", msg("密钥派生失败", "Key derivation failed")))?;
    Ok(key)
}

fn encrypt_with_params(
    passphrase: &str,
    plaintext: &str,
    salt: &[u8; SALT_LEN],
    nonce: &[u8; NONCE_LEN],
) -> Result<String, String> {
    let key = derive_key(passphrase, salt)?;
    let cipher = Aes256Gcm::new_from_slice(&key).map_err(|e| e.to_string())?;
    let ciphertext = cipher
        .encrypt(Nonce::from_slice(nonce), plaintext.as_bytes())
        .map_err(|e| format!("{}: {e}", msg("加密失败", "Encryption failed")))?;

    let mut out = Vec::with_capacity(4 + SALT_LEN + NONCE_LEN + ciphertext.len());
    out.extend_from_slice(MAGIC);
    out.extend_from_slice(salt);
    out.extend_from_slice(nonce);
    out.extend_from_slice(&ciphertext);
    Ok(STANDARD.encode(out))
}

#[tauri::command]
pub fn crypto_encrypt(passphrase: String, plaintext: String) -> Result<String, String> {
    let mut salt = [0u8; SALT_LEN];
    let mut nonce = [0u8; NONCE_LEN];
    let mut rng = rand::thread_rng();
    rng.fill_bytes(&mut salt);
    rng.fill_bytes(&mut nonce);

    encrypt_with_params(&passphrase, &plaintext, &salt, &nonce)
}

#[tauri::command]
pub fn crypto_decrypt(passphrase: String, payload: String) -> Result<String, String> {
    let raw = STANDARD
        .decode(payload.trim())
        .map_err(|e| format!("{}: {e}", msg("密文格式错误", "Invalid ciphertext format")))?;
    if raw.len() < 4 + SALT_LEN + NONCE_LEN || &raw[..4] != MAGIC {
        return Err(msg(
            "不是 MacroHard Todo 的加密数据",
            "Not valid MacroHard Todo encrypted data",
        )
        .into());
    }
    let salt = &raw[4..4 + SALT_LEN];
    let nonce = &raw[4 + SALT_LEN..4 + SALT_LEN + NONCE_LEN];
    let ciphertext = &raw[4 + SALT_LEN + NONCE_LEN..];

    let key = derive_key(&passphrase, salt)?;
    let cipher = Aes256Gcm::new_from_slice(&key).map_err(|e| e.to_string())?;
    let plaintext = cipher
        .decrypt(Nonce::from_slice(nonce), ciphertext)
        .map_err(|_| {
            msg(
                "口令不正确或数据已损坏",
                "Incorrect passphrase or corrupted data",
            )
            .to_string()
        })?;
    String::from_utf8(plaintext).map_err(|e| {
        format!(
            "{}: {e}",
            msg("解密结果不是文本", "Decrypted payload is not valid UTF-8")
        )
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde::Deserialize;

    #[derive(Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct GoldenVector {
        passphrase: String,
        plaintext: String,
        salt_hex: String,
        nonce_hex: String,
        derived_key_hex: String,
        ciphertext_hex: String,
        payload_base64: String,
    }

    fn decode_hex(s: &str) -> Vec<u8> {
        assert_eq!(s.len() % 2, 0, "hex string must have even length");
        (0..s.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&s[i..i + 2], 16).expect("valid hex byte"))
            .collect()
    }

    fn encode_hex(bytes: &[u8]) -> String {
        bytes.iter().map(|b| format!("{b:02x}")).collect()
    }

    #[test]
    fn round_trip_encrypt_and_decrypt_utf8_payload() {
        let plaintext = r#"{"tasks":[{"title":"买牛奶 🥛","done":false}]}"#.to_string();
        let passphrase = "correct-horse-battery-staple".to_string();

        let encrypted = crypto_encrypt(passphrase.clone(), plaintext.clone()).expect("encrypt");
        assert_ne!(encrypted, plaintext);

        // Encrypting the same plaintext twice produces different ciphertexts (fresh salt + nonce)
        let encrypted2 = crypto_encrypt(passphrase.clone(), plaintext.clone()).expect("encrypt2");
        assert_ne!(encrypted, encrypted2);

        let decrypted = crypto_decrypt(passphrase, encrypted).expect("decrypt");
        assert_eq!(decrypted, plaintext);
    }

    #[test]
    fn decrypt_rejects_wrong_passphrase_and_tampered_ciphertext() {
        let encrypted = crypto_encrypt("right-pass".into(), "secret body".into()).unwrap();

        assert!(crypto_decrypt("wrong-pass".into(), encrypted.clone()).is_err());

        // Flip a byte inside the ciphertext/tag region
        let mut raw = STANDARD.decode(&encrypted).unwrap();
        let last = raw.len() - 1;
        raw[last] ^= 0xff;
        let tampered = STANDARD.encode(raw);
        assert!(crypto_decrypt("right-pass".into(), tampered).is_err());
    }

    #[test]
    fn decrypt_rejects_invalid_base64_short_payload_and_bad_magic() {
        assert!(crypto_decrypt("pass".into(), "!!!not-base64!!!".into()).is_err());

        let short = STANDARD.encode(b"MHT1short");
        assert!(crypto_decrypt("pass".into(), short).is_err());

        let mut bad_magic = vec![0u8; 4 + SALT_LEN + NONCE_LEN + 16];
        bad_magic[..4].copy_from_slice(b"MHT2");
        assert!(crypto_decrypt("pass".into(), STANDARD.encode(bad_magic)).is_err());
    }

    #[test]
    fn matches_shared_mht1_golden_vector() {
        let fixture: GoldenVector = serde_json::from_str(include_str!(
            "../../../../tests/fixtures/mht1-golden-vector.json"
        ))
        .expect("parse mht1-golden-vector.json");

        let salt: [u8; SALT_LEN] = decode_hex(&fixture.salt_hex)
            .try_into()
            .expect("16-byte salt");
        let nonce: [u8; NONCE_LEN] = decode_hex(&fixture.nonce_hex)
            .try_into()
            .expect("12-byte nonce");

        let key = derive_key(&fixture.passphrase, &salt).expect("derive key");
        let payload = encrypt_with_params(&fixture.passphrase, &fixture.plaintext, &salt, &nonce)
            .expect("deterministic encrypt");
        let raw = STANDARD.decode(&payload).expect("decode payload");
        let ciphertext_hex = encode_hex(&raw[4 + SALT_LEN + NONCE_LEN..]);

        assert_eq!(encode_hex(&key), fixture.derived_key_hex);
        assert_eq!(ciphertext_hex, fixture.ciphertext_hex);
        assert_eq!(payload, fixture.payload_base64);

        let decrypted =
            crypto_decrypt(fixture.passphrase, fixture.payload_base64).expect("decrypt golden");
        assert_eq!(decrypted, fixture.plaintext);
    }
}
