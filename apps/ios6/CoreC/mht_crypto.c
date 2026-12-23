#if defined(_WIN32) && !defined(_CRT_RAND_S)
#define _CRT_RAND_S
#endif
#include "mht_crypto.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void wipe(void *p, size_t len)
{
    volatile uint8_t *bytes = p;
    while (len--) *bytes++ = 0;
}

void mht_crypto_free(void *buffer, size_t length)
{
    if (buffer) {
        wipe(buffer, length);
        free(buffer);
    }
}

#include "mht_argon2id.inc"
#include "mht_aes_gcm.inc"

static int random_bytes(uint8_t bytes[28])
{
#if defined(_WIN32)
    for (unsigned i = 0; i < 28; i += 4) {
        unsigned value;
        if (rand_s(&value) != 0) return 0;
        memcpy(bytes+i, &value, 4);
    }
    return 1;
#elif defined(__APPLE__)
    arc4random_buf(bytes, 28);
    return 1;
#else
    FILE *f = fopen("/dev/urandom", "rb");
    if (!f) return 0;
    size_t n = fread(bytes, 1, 28, f);
    fclose(f);
    return n == 28;
#endif
}

static const char alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

static char *encode(const uint8_t *raw, size_t len, size_t *size)
{
    size_t groups = len/3 + (len%3 != 0);
    if (groups > (SIZE_MAX-1)/4) return NULL;
    char *out = malloc(groups*4+1);
    if (!out) return NULL;
    size_t pos = 0;
    while (len) {
        size_t n = len < 3 ? len : 3;
        unsigned v = (unsigned)raw[0]<<16;
        if (n > 1) v |= (unsigned)raw[1]<<8;
        if (n > 2) v |= raw[2];
        out[pos++] = alphabet[v>>18];
        out[pos++] = alphabet[(v>>12)&63];
        out[pos++] = n > 1 ? alphabet[(v>>6)&63] : '=';
        out[pos++] = n > 2 ? alphabet[v&63] : '=';
        raw += n;
        len -= n;
    }
    out[pos] = 0;
    *size = pos;
    return out;
}

/* Only canonical padded RFC 4648. No embedded NULs, whitespace or junk. */
static uint8_t *decode(const char *src, size_t len, size_t *size)
{
    if (len < 64 || len%4) return NULL;
    size_t pad = (src[len-1] == '=') + (src[len-2] == '=');
    size_t n = len/4*3-pad;
    if (n < 48) return NULL;
    uint8_t *out = malloc(n);
    if (!out) return NULL;
    size_t pos = 0;
    for (size_t i = 0; i < len; i += 4) {
        unsigned v = 0;
        for (unsigned j = 0; j < 4; ++j) {
            v <<= 6;
            if (i+j >= len-pad) {
                if (src[i+j] != '=') goto invalid;
            } else {
                const char *p = strchr(alphabet, src[i+j]);
                if (!p || !*p) goto invalid;
                v |= (unsigned)(p-alphabet);
            }
        }
        out[pos++] = (uint8_t)(v>>16);
        if (pos < n) out[pos++] = (uint8_t)(v>>8);
        if (pos < n) out[pos++] = (uint8_t)v;
        if (i+4 == len && (v & ((1U<<(8*pad))-1))) goto invalid;
    }
    *size = n;
    return out;
invalid:
    free(out);
    return NULL;
}

/* SP 800-38D: at most 2^32-2 counter blocks. Also account for the header,
 * tag, NUL and Base64 expansion on 32-bit targets before reading input. */
#if SIZE_MAX <= UINT32_MAX
#define MAX_PLAIN ((SIZE_MAX/4)*3-48)
#else
#define MAX_PLAIN (UINT64_C(0xfffffffe) * 16)
#endif

static int valid_password(const void *password, size_t len)
{
    return password && len && len <= UINT32_MAX && len <= SIZE_MAX-56;
}

static int seal(const void *password, size_t password_len, const void *plain, size_t len,
                char **payload, size_t *payload_len
#ifdef MHT_CRYPTO_TEST
                , const uint8_t *salt, const uint8_t *nonce, uint8_t *key_out, uint8_t *cipher_out
#endif
                )
{
    uint8_t key[32];
    uint32_t rk[60];
    if (!payload || !payload_len) return 0;
    *payload = NULL;
    *payload_len = 0;
    if (!valid_password(password, password_len) || (!plain && len) || len > MAX_PLAIN) return 0;
    uint8_t *raw = malloc(len+48);
    if (!raw) return 0;
    memcpy(raw, "MHT1", 4);
#ifdef MHT_CRYPTO_TEST
    if (salt) {
        memcpy(raw+4, salt, 16);
        memcpy(raw+20, nonce, 12);
    } else
#endif
    if (!random_bytes(raw+4)) goto cleanup;
    if (!derive(key, password, password_len, raw+4)) goto cleanup;
    aes_expand(rk, key);
    ctr(rk, raw+20, plain, raw+32, len);
    gcm_tag(rk, raw+20, raw+32, len, raw+32+len);
#ifdef MHT_CRYPTO_TEST
    if (salt) {
        memcpy(key_out, key, 32);
        memcpy(cipher_out, raw+32, len+16);
    }
#endif
    *payload = encode(raw, len+48, payload_len);
cleanup:
    wipe(key, sizeof key);
    wipe(rk, sizeof rk);
    free(raw);
    return *payload != NULL;
}

int mht1_encrypt(const void *password, size_t password_len, const void *plain, size_t len,
                 char **payload, size_t *payload_len)
{
    return seal(password, password_len, plain, len, payload, payload_len
#ifdef MHT_CRYPTO_TEST
                , NULL, NULL, NULL, NULL
#endif
                );
}

#ifdef MHT_CRYPTO_TEST
int mht1_test_vector(const void *password, size_t password_len, const void *plain, size_t len,
                     const uint8_t salt[16], const uint8_t nonce[12], uint8_t key[32],
                     uint8_t *cipher, char **payload, size_t *payload_len)
{
    return seal(password, password_len, plain, len, payload, payload_len, salt, nonce, key, cipher);
}
#endif

int mht1_decrypt(const void *password, size_t password_len, const char *payload, size_t payload_len,
                 uint8_t **plain, size_t *plain_len)
{
    uint8_t key[32], tag[16];
    uint32_t rk[60];
    size_t size;
    if (!plain || !plain_len) return 0;
    *plain = NULL;
    *plain_len = 0;
    if (!valid_password(password, password_len) || !payload ||
        payload_len > (MAX_PLAIN+50)/3*4) return 0;
    uint8_t *raw = decode(payload, payload_len, &size);
    if (!raw) return 0;
    size_t len = size-48;
    if (len > MAX_PLAIN || memcmp(raw, "MHT1", 4) != 0 ||
        !derive(key, password, password_len, raw+4)) goto cleanup;
    aes_expand(rk, key);
    gcm_tag(rk, raw+20, raw+32, len, tag);
    volatile unsigned diff = 0;
    for (unsigned i = 0; i < 16; ++i) diff |= tag[i] ^ raw[32+len+i];
    if (diff) goto cleanup;
    *plain = malloc(len+1);
    if (!*plain) goto cleanup;
    ctr(rk, raw+20, raw+32, *plain, len);
    (*plain)[len] = 0;
    *plain_len = len;
cleanup:
    wipe(tag, sizeof tag);
    wipe(key, sizeof key);
    wipe(rk, sizeof rk);
    free(raw);
    return *plain != NULL;
}
