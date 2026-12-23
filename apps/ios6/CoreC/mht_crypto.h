#ifndef MHT_CRYPTO_H
#define MHT_CRYPTO_H

#include <stddef.h>
#include <stdint.h>

/* Pass nonempty UTF-8 password bytes without a terminator. Both functions
 * return 1 on success, 0 on failure (NULL/0 output). The result has an extra
 * trailing NUL not counted in its length. Release it with mht_crypto_free.
 * Run serially off the UI thread: Argon2id uses 19 MiB per call. */
int mht1_encrypt(const void *password, size_t password_len,
                 const void *plain, size_t plain_len, char **payload, size_t *payload_len);
int mht1_decrypt(const void *password, size_t password_len,
                 const char *payload, size_t payload_len, uint8_t **plain, size_t *plain_len);
void mht_crypto_free(void *buffer, size_t length);

#ifdef MHT_CRYPTO_TEST
/* Also return the derived key and ciphertext || tag (plain_len + 16 bytes). */
int mht1_test_vector(const void *password, size_t password_len,
                     const void *plain, size_t plain_len, const uint8_t salt[16],
                     const uint8_t nonce[12], uint8_t key[32], uint8_t *cipher,
                     char **payload, size_t *payload_len);
#endif
#endif
