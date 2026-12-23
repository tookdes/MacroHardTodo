/* Private to mht_crypto.c. FIPS 197 / SP 800-38D. Four byte lanes per
 * word, first row in low byte. No secret-dependent branches or indices. */
static uint32_t xtime(uint32_t x)
{
    return ((x & 0x7f7f7f7fU) << 1) ^ (((x >> 7) & 0x01010101U) * 0x1bU);
}

static uint32_t gf_mul(uint32_t x, uint32_t y)
{
    uint32_t z = 0;
    for (unsigned i = 0; i < 8; ++i) {
        z ^= x & (((y >> i) & 0x01010101U) * 255U);
        x = xtime(x);
    }
    return z;
}

static uint32_t sub_word(uint32_t x)
{
    /* x^254 gives the inverse and maps 0 to 0. Then affine transform. */
    uint32_t x2 = gf_mul(x,x), x3 = gf_mul(x2,x), x6 = gf_mul(x3,x3);
    uint32_t x12 = gf_mul(x6,x6), x15 = gf_mul(x12,x3);
    uint32_t y = x15;
    for (unsigned i = 0; i < 4; ++i) y = gf_mul(y,y);
    y = gf_mul(y, gf_mul(x12,x2));
    uint32_t result = y ^ 0x63636363U;
    for (unsigned i = 0; i < 4; ++i) {
        y = ((y & 0x7f7f7f7fU) << 1) | ((y >> 7) & 0x01010101U);
        result ^= y;
    }
    return result;
}

static uint32_t word(const uint8_t *p)
{
    return p[0] | (uint32_t)p[1]<<8 | (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}

static uint32_t rot_word(uint32_t x) { return (x >> 8) | (x << 24); }

static void aes_expand(uint32_t rk[60], const uint8_t key[32])
{
    uint32_t rc = 1;
    for (unsigned i = 0; i < 8; ++i) rk[i] = word(key+4*i);
    for (unsigned i = 8; i < 60; ++i) {
        uint32_t t = rk[i-1];
        if (i%8 == 0) {
            t = sub_word(rot_word(t)) ^ rc;
            rc = xtime(rc);
        } else if (i%8 == 4) t = sub_word(t);
        rk[i] = rk[i-8] ^ t;
    }
}

static void aes_block(const uint32_t rk[60], const uint8_t in[16], uint8_t out[16])
{
    uint32_t state[4], sub[4];
    for (unsigned i = 0; i < 4; ++i) state[i] = word(in+4*i) ^ rk[i];
    for (unsigned round = 1; round <= 14; ++round) {
        for (unsigned i = 0; i < 4; ++i) sub[i] = sub_word(state[i]);
        for (unsigned i = 0; i < 4; ++i) {
            uint32_t x = (sub[i] & 0xffU) | (sub[(i+1)%4] & 0xff00U) |
                         (sub[(i+2)%4] & 0xff0000U) | (sub[(i+3)%4] & 0xff000000U);
            if (round != 14) {
                uint32_t pair = x ^ rot_word(x);
                x ^= xtime(pair) ^ pair ^ rot_word(rot_word(pair));
            }
            state[i] = x ^ rk[4*round+i];
        }
    }
    for (unsigned i = 0; i < 4; ++i) put_le(out+4*i, state[i], 4);
    wipe(state, sizeof state);
    wipe(sub, sizeof sub);
}

static void put_be(uint8_t *p, uint64_t x, unsigned bytes)
{
    while (bytes) {
        p[--bytes] = (uint8_t)x;
        x >>= 8;
    }
}

static uint64_t read_be(const uint8_t *p)
{
    uint64_t x = 0;
    for (unsigned i = 0; i < 8; ++i) x = (x<<8) | p[i];
    return x;
}

static void ghash(uint8_t acc[16], const uint8_t h[16], const uint8_t *block, size_t len)
{
    uint64_t hi = read_be(h), lo = read_be(h+8), zh = 0, zl = 0;
    for (size_t i = 0; i < len; ++i) acc[i] ^= block[i];
    for (unsigned i = 0; i < 128; ++i) {
        uint64_t mask = 0ULL - ((acc[i/8] >> (7-i%8)) & 1U);
        zh ^= hi & mask;
        zl ^= lo & mask;
        uint64_t reduce = (0ULL - (lo & 1)) & 0xe100000000000000ULL;
        lo = (lo>>1) | (hi<<63);
        hi = (hi>>1) ^ reduce;
    }
    put_be(acc, zh, 8);
    put_be(acc+8, zl, 8);
}

/* MHT1 has a 96-bit nonce, no AAD, and a full 128-bit tag. */
static void gcm_tag(const uint32_t *rk, const uint8_t *nonce, const uint8_t *ct,
                    size_t len, uint8_t tag[16])
{
    uint8_t h[16], acc[16] = {0}, block[16] = {0};
    aes_block(rk, block, h);
    put_be(block+8, (uint64_t)len*8, 8);
    while (len) {
        size_t n = len < 16 ? len : 16;
        ghash(acc, h, ct, n);
        ct += n;
        len -= n;
    }
    ghash(acc, h, block, 16);
    memcpy(block, nonce, 12);
    put_be(block+12, 1, 4);
    aes_block(rk, block, tag);
    for (unsigned i = 0; i < 16; ++i) tag[i] ^= acc[i];
    wipe(h, sizeof h);
    wipe(acc, sizeof acc);
}

static void ctr(const uint32_t *rk, const uint8_t *nonce, const uint8_t *src,
                uint8_t *dst, size_t len)
{
    uint8_t counter[16], stream[16];
    uint32_t count = 1;
    memcpy(counter, nonce, 12);
    while (len) {
        size_t n = len < 16 ? len : 16;
        put_be(counter+12, ++count, 4);
        aes_block(rk, counter, stream);
        for (size_t i = 0; i < n; ++i) dst[i] = src[i] ^ stream[i];
        src += n;
        dst += n;
        len -= n;
    }
    wipe(stream, sizeof stream);
}
