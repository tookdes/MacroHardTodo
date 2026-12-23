#include "../CoreC/mht_crypto.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(expr) do { if (!(expr)) { \
    fprintf(stderr, "%s:%d: %s failed\n", __FILE__, __LINE__, #expr); \
    exit(EXIT_FAILURE); \
} } while (0)

/* Only the shared fixture's flat string fields; keep UTF-8 bytes verbatim. */
static void field(const char *json, const char *name, char *dst, size_t cap)
{
    const char *p = strstr(json, name);
    CHECK(p);
    p += strlen(name);
    p += strspn(p, " \r\n\t");
    CHECK(*p++ == ':');
    p += strspn(p, " \r\n\t");
    CHECK(*p++ == '"');
    while (*p != '"') {
        CHECK(*p && cap > 1);
        if (*p == '\\') {
            ++p;
            CHECK(*p == '"' || *p == '\\' || *p == '/');
        }
        *dst++ = *p++;
        --cap;
    }
    *dst = 0;
}

static void unhex(const char *json, const char *name, uint8_t *dst, size_t len)
{
    const char *digits = "0123456789abcdef";
    char hex[1024];
    field(json, name, hex, sizeof hex);
    CHECK(strlen(hex) == 2*len);
    for (size_t i = 0; i < len; ++i) {
        const char *a = strchr(digits, hex[i*2]), *b = strchr(digits, hex[i*2+1]);
        CHECK(a && b);
        dst[i] = (uint8_t)((a-digits)*16+(b-digits));
    }
}

static void reject(const char *pass, const char *src, size_t len)
{
    uint8_t sentinel, *out = &sentinel;
    size_t n = 123;
    CHECK(!mht1_decrypt(pass, strlen(pass), src, len, &out, &n));
    CHECK(!out && !n);
}

static void golden(const char *path)
{
    char json[4096], pass[256], text[256], expected[512], *payload;
    uint8_t salt[16], nonce[12], key[32], expected_key[32], cipher[272], expected_ct[272], *out;
    size_t n, size;
    FILE *f = fopen(path, "rb");
    CHECK(f);
    n = fread(json, 1, sizeof json-1, f);
    CHECK(feof(f) && !ferror(f));
    fclose(f);
    json[n] = 0;
    field(json, "\"passphrase\"", pass, sizeof pass);
    field(json, "\"plaintext\"", text, sizeof text);
    CHECK(strstr(text, "\xe4\xbd\xa0\xe5\xa5\xbd"));
    field(json, "\"payloadBase64\"", expected, sizeof expected);
    unhex(json, "\"saltHex\"", salt, sizeof salt);
    unhex(json, "\"nonceHex\"", nonce, sizeof nonce);
    unhex(json, "\"derivedKeyHex\"", expected_key, sizeof expected_key);
    unhex(json, "\"ciphertextHex\"", expected_ct, strlen(text)+16);
    CHECK(mht1_test_vector(pass, strlen(pass), text, strlen(text), salt, nonce, key,
                           cipher, &payload, &size));
    CHECK(!memcmp(key, expected_key, 32));
    CHECK(!memcmp(cipher, expected_ct, strlen(text)+16));
    CHECK(size == strlen(expected) && !memcmp(payload, expected, size+1));
    CHECK(mht1_decrypt(pass, strlen(pass), expected, strlen(expected), &out, &n));
    CHECK(n == strlen(text) && !memcmp(out, text, n+1));
    mht_crypto_free(out, n);
    reject("wrong", payload, size);
    reject(pass, payload, size-1);
    reject(pass, payload, size-4);
    reject(pass, payload, SIZE_MAX);
    /* One character each in magic, salt, nonce, ciphertext and final tag. */
    size_t offsets[] = {0, 8, 32, 44, size-1};
    for (size_t i = 0; i < sizeof offsets/sizeof offsets[0]; ++i) {
        size_t at = offsets[i];
        char saved = payload[at];
        payload[at] = saved == 'A' ? 'B' : 'A';
        reject(pass, payload, size);
        payload[at] = saved;
    }
    payload[10] = '=';
    reject(pass, payload, size);
    payload[10] = '\0';
    reject(pass, payload, size);
    mht_crypto_free(payload, size);
    puts("MHT1: shared key, ciphertext + tag, Base64, UTF-8 decrypt and rejection tests passed");
}

static void round_trips(void)
{
    uint8_t data[513], password[137], *out;
    size_t lengths[] = {0, 1, 2, 15, 16, 17, 513}, m, n, k;
    char *a, *b;
    memset(password, 0x88, sizeof password);
    password[1] = 0;
    for (size_t i = 0; i < sizeof data; ++i) data[i] = (uint8_t)i;
    CHECK(!mht1_encrypt(password, sizeof password, data, SIZE_MAX, &a, &m));
    CHECK(!a && !m);
    CHECK(!mht1_encrypt(password, SIZE_MAX, data, 1, &a, &m));
    for (size_t i = 0; i < sizeof lengths/sizeof lengths[0]; ++i) {
        size_t len = lengths[i];
        CHECK(mht1_encrypt(password, sizeof password, data, len, &a, &m));
        CHECK(mht1_encrypt(password, sizeof password, data, len, &b, &k));
        CHECK(m == k && m == (len+50)/3*4 && !a[m]);
        CHECK(memcmp(a+6, b+6, 20) && memcmp(a+27, b+27, 15));
        CHECK(mht1_decrypt(password, sizeof password, a, m, &out, &n));
        CHECK(n == len && !memcmp(out, data, n) && !out[n]);
        mht_crypto_free(out, n);
        if (len == 1 || len == 2) {
            /* Nonzero unused bits must not produce a second valid encoding. */
            const char *alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
            size_t last = m - (len == 1 ? 3 : 2);
            const char *digit = strchr(alphabet, a[last]);
            CHECK(digit && digit[1]);
            a[last] = digit[1];
            CHECK(!mht1_decrypt(password, sizeof password, a, m, &out, &n));
            CHECK(!out && !n);
        }
        mht_crypto_free(a, m);
        mht_crypto_free(b, k);
    }
    puts("MHT1: bounds, random salt/nonce and binary round trips passed");
}

int main(int argc, char **argv)
{
    golden(argc > 1 ? argv[1] : "tests/fixtures/mht1-golden-vector.json");
    round_trips();
    return 0;
}
