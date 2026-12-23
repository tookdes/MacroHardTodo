/* Private to mht_crypto.c. RFC 7693 and RFC 9106, specialized to MHT1. */
static uint64_t load64(const uint8_t *p)
{
    uint64_t x = 0;
    for (unsigned i = 0; i < 8; ++i) x |= (uint64_t)p[i] << (8*i);
    return x;
}

static void put_le(uint8_t *p, uint64_t x, unsigned n)
{
    for (unsigned i = 0; i < n; ++i) p[i] = (uint8_t)(x >> (8*i));
}

static uint64_t ror64(uint64_t x, unsigned n)
{
    return (x >> n) | (x << (64-n));
}

/* The two permutations share rotations, but Argon2 replaces the message
 * additions with twice the product of the low halves (BlaMka). */
static inline void mix64(uint64_t *v, unsigned a, unsigned b, unsigned c, unsigned d,
                         uint64_t x, uint64_t y, int argon)
{
#define PRODUCT(i,j) (2ULL * (uint32_t)v[i] * (uint32_t)v[j])
    v[a] += v[b] + (argon ? PRODUCT(a,b) : x);
    v[d] = ror64(v[d] ^ v[a], 32);
    v[c] += v[d] + (argon ? PRODUCT(c,d) : 0);
    v[b] = ror64(v[b] ^ v[c], 24);
    v[a] += v[b] + (argon ? PRODUCT(a,b) : y);
    v[d] = ror64(v[d] ^ v[a], 16);
    v[c] += v[d] + (argon ? PRODUCT(c,d) : 0);
    v[b] = ror64(v[b] ^ v[c], 63);
#undef PRODUCT
}

/* One-shot BLAKE2b; all input lengths here fit the low 64-bit counter. */
static void blake(uint8_t *out, unsigned bytes, const uint8_t *in, size_t len)
{
    static const uint64_t iv[8] = {
        0x6a09e667f3bcc908ULL, 0xbb67ae8584caa73bULL, 0x3c6ef372fe94f82bULL, 0xa54ff53a5f1d36f1ULL,
        0x510e527fade682d1ULL, 0x9b05688c2b3e6c1fULL, 0x1f83d9abfb41bd6bULL, 0x5be0cd19137e2179ULL
    };
    static const uint8_t sigma[10][16] = {
        {0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15},
        {14,10,4,8,9,15,13,6,1,12,0,2,11,7,5,3},
        {11,8,12,0,5,2,15,13,10,14,3,6,7,1,9,4},
        {7,9,3,1,13,12,11,14,2,6,5,10,4,0,15,8},
        {9,0,5,7,2,4,10,15,14,1,11,12,6,8,3,13},
        {2,12,6,10,0,11,8,3,4,13,7,5,15,14,1,9},
        {12,5,1,15,14,13,4,10,0,7,6,3,9,2,8,11},
        {13,11,7,14,12,1,3,9,5,0,15,4,8,6,2,10},
        {6,15,14,9,11,3,0,8,12,2,13,7,1,4,10,5},
        {10,2,8,4,7,6,1,5,15,11,9,14,3,12,13,0}
    };
    uint64_t h[8], v[16], m[16], count = 0;
    uint8_t block[128];
    memcpy(h, iv, sizeof h);
    h[0] ^= 0x01010000U | bytes;
    do {
        size_t n = len < 128 ? len : 128;
        memcpy(block, in, n);
        memset(block+n, 0, 128-n);
        count += n;
        in += n;
        len -= n;
        for (unsigned i = 0; i < 16; ++i) m[i] = load64(block+8*i);
        memcpy(v, h, sizeof h);
        memcpy(v+8, iv, sizeof iv);
        v[12] ^= count;
        if (!len) v[14] = ~v[14];
        for (unsigned r = 0; r < 12; ++r) {
            const uint8_t *s = sigma[r%10];
            for (unsigned i = 0; i < 4; ++i)
                mix64(v,i,i+4,i+8,i+12,m[s[2*i]],m[s[2*i+1]],0);
            for (unsigned i = 0; i < 4; ++i)
                mix64(v,i,4+(i+1)%4,8+(i+2)%4,12+(i+3)%4,m[s[8+2*i]],m[s[9+2*i]],0);
        }
        for (unsigned i = 0; i < 8; ++i) h[i] ^= v[i] ^ v[i+8];
    } while (len);
    for (unsigned i = 0; i < bytes/8; ++i) put_le(out+8*i, h[i], 8);
    wipe(h, sizeof h);
    wipe(v, sizeof v);
    wipe(m, sizeof m);
    wipe(block, sizeof block);
}

typedef struct { uint64_t w[128]; } ArgonBlock;
enum { BLOCKS = 19456, SEGMENT = BLOCKS/4, PASSES = 2 };

static void permute16(uint64_t *v)
{
    for (unsigned i = 0; i < 4; ++i) mix64(v,i,i+4,i+8,i+12,0,0,1);
    for (unsigned i = 0; i < 4; ++i) mix64(v,i,4+(i+1)%4,8+(i+2)%4,12+(i+3)%4,0,0,1);
}

static void compress_block(ArgonBlock *dst, const ArgonBlock *a, const ArgonBlock *b, int accumulate)
{
    ArgonBlock r, z;
    uint64_t col[16];
    for (unsigned i = 0; i < 128; ++i) r.w[i] = a->w[i] ^ b->w[i];
    z = r;
    for (unsigned i = 0; i < 8; ++i) permute16(z.w+16*i);
    for (unsigned i = 0; i < 16; i += 2) {
        for (unsigned j = 0; j < 8; ++j) memcpy(col+2*j, z.w+16*j+i, 16);
        permute16(col);
        for (unsigned j = 0; j < 8; ++j) memcpy(z.w+16*j+i, col+2*j, 16);
    }
    for (unsigned i = 0; i < 128; ++i)
        dst->w[i] = r.w[i] ^ z.w[i] ^ (accumulate ? dst->w[i] : 0);
    wipe(&r, sizeof r);
    wipe(&z, sizeof z);
    wipe(col, sizeof col);
}

/* H' for the first two 1024-byte blocks: 30 half digests then a full digest. */
static void initial_block(ArgonBlock *dst, uint8_t seed[76], unsigned index)
{
    uint8_t digest[64];
    put_le(seed+68, index, 4);
    blake(digest, 64, seed, 76);
    for (unsigned i = 0; i < 30; ++i) {
        for (unsigned j = 0; j < 4; ++j) dst->w[4*i+j] = load64(digest+8*j);
        blake(digest, 64, digest, 64);
    }
    for (unsigned j = 0; j < 8; ++j) dst->w[120+j] = load64(digest+8*j);
    wipe(digest, sizeof digest);
}

static void fill_segment(ArgonBlock *mem, unsigned pass, unsigned slice)
{
    static const ArgonBlock zero = {{0}};
    ArgonBlock input = {{pass, 0, slice, BLOCKS, PASSES, 2}}, addresses;
    unsigned first = (!pass && !slice) ? 2 : 0;
    for (unsigned i = first; i < SEGMENT; ++i) {
        unsigned cur = slice*SEGMENT+i, prev = (cur+BLOCKS-1)%BLOCKS;
        uint64_t j;
        if (!pass && slice < 2) {
            if (i == first || i%128 == 0) {
                ++input.w[6];
                compress_block(&addresses, &zero, &input, 0);
                compress_block(&addresses, &zero, &addresses, 0);
            }
            j = (uint32_t)addresses.w[i%128];
        } else {
            j = (uint32_t)mem[prev].w[0];
        }
        /* RFC 9106 3.4.2: single lane, excluding the preceding block. */
        unsigned area = pass ? BLOCKS-SEGMENT+i-1 : cur-1;
        unsigned start = pass ? (slice+1)*SEGMENT : 0;
        unsigned relative = area-1-(unsigned)((area*((j*j)>>32))>>32);
        compress_block(mem+cur, mem+prev, mem+(start+relative)%BLOCKS, pass != 0);
    }
    wipe(&addresses, sizeof addresses);
}

static int derive(uint8_t key[32], const void *password, size_t len, const uint8_t salt[16])
{
    const uint32_t params[] = {1, 32, BLOCKS, PASSES, 0x13, 2, (uint32_t)len};
    uint8_t seed[76] = {0}, final[1028];
    uint8_t *init = malloc(len+56);
    if (!init) return 0;
    for (unsigned i = 0; i < 7; ++i) put_le(init+4*i, params[i], 4);
    memcpy(init+28, password, len);
    put_le(init+28+len, 16, 4);
    memcpy(init+32+len, salt, 16);
    memset(init+48+len, 0, 8); /* no secret or associated data */
    put_le(seed, 1024, 4);
    blake(seed+4, 64, init, len+56);
    mht_crypto_free(init, len+56);
    ArgonBlock *mem = malloc(BLOCKS * sizeof *mem);
    if (!mem) {
        wipe(seed, sizeof seed);
        return 0;
    }
    initial_block(mem, seed, 0);
    initial_block(mem+1, seed, 1);
    wipe(seed, sizeof seed);
    for (unsigned pass = 0; pass < PASSES; ++pass)
        for (unsigned slice = 0; slice < 4; ++slice) fill_segment(mem, pass, slice);
    put_le(final, 32, 4);
    for (unsigned i = 0; i < 128; ++i) put_le(final+4+8*i, mem[BLOCKS-1].w[i], 8);
    mht_crypto_free(mem, BLOCKS * sizeof *mem);
    blake(key, 32, final, sizeof final);
    wipe(final, sizeof final);
    return 1;
}
