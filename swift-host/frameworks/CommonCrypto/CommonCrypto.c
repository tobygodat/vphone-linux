/* Hashes, HMAC, PBKDF2 and AES behind CommonCrypto.h. For checks: nobody reviewed it for secrets that matter. */
#include "CommonCrypto.h"

#include <stdlib.h>
#include <string.h>
#include <sys/random.h>

#define ROL(x, n) ((x) << (n) | (x) >> (32 - (n)))
#define ROR(x, n) ((x) >> (n) | (x) << (32 - (n)))
#define ROR64(x, n) ((x) >> (n) | (x) << (64 - (n)))

static uint32_t read32(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static uint64_t read64(const uint8_t *p) { return (uint64_t)read32(p) << 32 | read32(p + 4); }

/* MARK: Hashes */

static const uint64_t K[80] = {
    0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc, 0x3956c25bf348b538,
    0x59f111f1b605d019, 0x923f82a4af194f9b, 0xab1c5ed5da6d8118, 0xd807aa98a3030242, 0x12835b0145706fbe,
    0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2, 0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235,
    0xc19bf174cf692694, 0xe49b69c19ef14ad2, 0xefbe4786384f25e3, 0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65,
    0x2de92c6f592b0275, 0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5, 0x983e5152ee66dfab,
    0xa831c66d2db43210, 0xb00327c898fb213f, 0xbf597fc7beef0ee4, 0xc6e00bf33da88fc2, 0xd5a79147930aa725,
    0x06ca6351e003826f, 0x142929670a0e6e70, 0x27b70a8546d22ffc, 0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed,
    0x53380d139d95b3df, 0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6, 0x92722c851482353b,
    0xa2bfe8a14cf10364, 0xa81a664bbc423001, 0xc24b8b70d0f89791, 0xc76c51a30654be30, 0xd192e819d6ef5218,
    0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8, 0x19a4c116b8d2d0c8, 0x1e376c085141ab53,
    0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8, 0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb, 0x5b9cca4f7763e373,
    0x682e6ff3d6b2b8a3, 0x748f82ee5defb2fc, 0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
    0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915, 0xc67178f2e372532b, 0xca273eceea26619c,
    0xd186b8c721c0c207, 0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178, 0x06f067aa72176fba, 0x0a637dc5a2c898a6,
    0x113f9804bef90dae, 0x1b710b35131c471b, 0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc,
    0x431d67c49c100d4c, 0x4cc5d4becb3e42b6, 0x597f299cfc657e2a, 0x5fcb6fab3ad6faec, 0x6c44198c4a475817,
};

/* The first 32 bits of these are the constants of SHA-256. */
static void sha256(uint32_t *h, const uint8_t *p) {
    uint32_t w[64], s[8];
    for (int i = 0; i < 16; i++) w[i] = read32(p + 4 * i);
    for (int i = 16; i < 64; i++) {
        uint32_t a = w[i - 15], b = w[i - 2];
        w[i] = w[i - 16] + (ROR(a, 7) ^ ROR(a, 18) ^ a >> 3) + w[i - 7] + (ROR(b, 17) ^ ROR(b, 19) ^ b >> 10);
    }
    memcpy(s, h, sizeof s);
    for (int i = 0; i < 64; i++) {
        uint32_t t = s[7] + (ROR(s[4], 6) ^ ROR(s[4], 11) ^ ROR(s[4], 25)) + ((s[4] & s[5]) ^ (~s[4] & s[6])) + (uint32_t)(K[i] >> 32) + w[i];
        uint32_t u = (ROR(s[0], 2) ^ ROR(s[0], 13) ^ ROR(s[0], 22)) + ((s[0] & s[1]) ^ (s[0] & s[2]) ^ (s[1] & s[2]));
        memmove(s + 1, s, 28);
        s[4] += t;
        s[0] = t + u;
    }
    for (int i = 0; i < 8; i++) h[i] += s[i];
}

static void sha512(uint64_t *h, const uint8_t *p) {
    uint64_t w[80], s[8];
    for (int i = 0; i < 16; i++) w[i] = read64(p + 8 * i);
    for (int i = 16; i < 80; i++) {
        uint64_t a = w[i - 15], b = w[i - 2];
        w[i] = w[i - 16] + (ROR64(a, 1) ^ ROR64(a, 8) ^ a >> 7) + w[i - 7] + (ROR64(b, 19) ^ ROR64(b, 61) ^ b >> 6);
    }
    memcpy(s, h, sizeof s);
    for (int i = 0; i < 80; i++) {
        uint64_t t = s[7] + (ROR64(s[4], 14) ^ ROR64(s[4], 18) ^ ROR64(s[4], 41)) + ((s[4] & s[5]) ^ (~s[4] & s[6])) + K[i] + w[i];
        uint64_t u = (ROR64(s[0], 28) ^ ROR64(s[0], 34) ^ ROR64(s[0], 39)) + ((s[0] & s[1]) ^ (s[0] & s[2]) ^ (s[1] & s[2]));
        memmove(s + 1, s, 56);
        s[4] += t;
        s[0] = t + u;
    }
    for (int i = 0; i < 8; i++) h[i] += s[i];
}

static void sha1(uint32_t *h, const uint8_t *p) {
    uint32_t w[80], a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
    for (int i = 0; i < 16; i++) w[i] = read32(p + 4 * i);
    for (int i = 16; i < 80; i++) w[i] = ROL(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
    for (int i = 0; i < 80; i++) {
        uint32_t f = i < 20 ? ((b & c) | (~b & d)) + 0x5a827999 : i < 40 ? (b ^ c ^ d) + 0x6ed9eba1
            : i < 60 ? ((b & c) | (b & d) | (c & d)) + 0x8f1bbcdc : (b ^ c ^ d) + 0xca62c1d6;
        uint32_t t = ROL(a, 5) + f + e + w[i];
        e = d; d = c; c = ROL(b, 30); b = a; a = t;
    }
    h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e;
}

static void md5(uint32_t *h, const uint8_t *p) {
    static const uint32_t table[64] = {
        0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
        0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
        0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
        0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
        0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
        0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
        0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
        0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391,
    };
    static const uint8_t turns[16] = {7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21};
    uint32_t a = h[0], b = h[1], c = h[2], d = h[3];
    for (int i = 0; i < 64; i++) {
        uint32_t f = i < 16 ? (b & c) | (~b & d) : i < 32 ? (d & b) | (~d & c) : i < 48 ? b ^ c ^ d : c ^ (b | ~d);
        const uint8_t *q = p + 4 * ((i < 16 ? i : i < 32 ? 5 * i + 1 : i < 48 ? 3 * i + 5 : 7 * i) % 16);
        f += a + table[i] + ((uint32_t)q[3] << 24 | (uint32_t)q[2] << 16 | (uint32_t)q[1] << 8 | q[0]);
        a = d; d = c; c = b; b += ROL(f, turns[i / 16 * 4 + i % 4]);
    }
    h[0] += a; h[1] += b; h[2] += c; h[3] += d;
}

#define UPDATE(c, data, count, size, compress) \
    const uint8_t *p = data; \
    size_t used = c->length % size, left = count; \
    c->length += left; \
    while (left) { \
        size_t part = left < size - used ? left : size - used; \
        memcpy(c->block + used, p, part); \
        p += part; left -= part; used += part; \
        if (used == size) { compress(c->state, c->block); used = 0; } \
    }

static void update32(_CCHash32 *c, const void *data, size_t count, void (*compress)(uint32_t *, const uint8_t *)) {
    UPDATE(c, data, count, 64, compress)
}

static void update64(_CCHash64 *c, const void *data, size_t count) { UPDATE(c, data, count, 128, sha512) }

static void final32(_CCHash32 *c, uint8_t *out, int size, void (*compress)(uint32_t *, const uint8_t *)) {
    static const uint8_t end[64] = {0x80};
    uint8_t bits[8];
    bool little = compress == md5;
    uint64_t length = c->length * 8;
    for (int i = 0; i < 8; i++) bits[i] = length >> 8 * (little ? i : 7 - i);
    update32(c, end, 1 + (119 - c->length % 64) % 64, compress);
    update32(c, bits, 8, compress);
    for (int i = 0; i < size; i++) out[i] = c->state[i / 4] >> 8 * (little ? i % 4 : 3 - i % 4);
}

static void final64(_CCHash64 *c, uint8_t *out, int size) {
    static const uint8_t end[136] = {0x80};
    uint8_t bits[8];
    uint64_t length = c->length * 8;
    for (int i = 0; i < 8; i++) bits[i] = length >> 8 * (7 - i);
    update64(c, end, 1 + (239 - c->length % 128) % 128 + 8);
    update64(c, bits, 8);
    for (int i = 0; i < size; i++) out[i] = c->state[i / 8] >> 8 * (7 - i % 8);
}

#define HASH(name, type, start, add, finish) \
    int CC_##name##_Init(type *c) { static const type first = {start, 0, {0}}; *c = first; return 1; } \
    int CC_##name##_Update(type *c, const void *data, CC_LONG len) { add; return 1; } \
    int CC_##name##_Final(unsigned char *md, type *c) { finish; return 1; } \
    unsigned char *CC_##name(const void *data, CC_LONG len, unsigned char *md) { \
        type c; \
        CC_##name##_Init(&c); \
        CC_##name##_Update(&c, data, len); \
        CC_##name##_Final(md, &c); \
        return md; \
    }
#define LIST(...) {__VA_ARGS__}

HASH(MD5, CC_MD5_CTX, LIST(0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476), update32(c, data, len, md5), final32(c, md, 16, md5))
HASH(SHA1, CC_SHA1_CTX, LIST(0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0), update32(c, data, len, sha1), final32(c, md, 20, sha1))
HASH(SHA224, CC_SHA256_CTX, LIST(0xc1059ed8, 0x367cd507, 0x3070dd17, 0xf70e5939, 0xffc00b31, 0x68581511, 0x64f98fa7, 0xbefa4fa4),
     update32(c, data, len, sha256), final32(c, md, 28, sha256))
HASH(SHA256, CC_SHA256_CTX, LIST(0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19),
     update32(c, data, len, sha256), final32(c, md, 32, sha256))
HASH(SHA384, CC_SHA512_CTX, LIST(0xcbbb9d5dc1059ed8, 0x629a292a367cd507, 0x9159015a3070dd17, 0x152fecd8f70e5939, 0x67332667ffc00b31,
     0x8eb44a8768581511, 0xdb0c2e0d64f98fa7, 0x47b5481dbefa4fa4), update64(c, data, len), final64(c, md, 48))
HASH(SHA512, CC_SHA512_CTX, LIST(0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1, 0x510e527fade682d1,
     0x9b05688c2b3e6c1f, 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179), update64(c, data, len), final64(c, md, 64))

/* MARK: HMAC and keys from passwords */

typedef struct {
    int (*init)(void *), (*update)(void *, const void *, CC_LONG), (*final)(unsigned char *, void *);
    size_t size, block;
} Hash;
#define ROW(name) {(void *)CC_##name##_Init, (void *)CC_##name##_Update, (void *)CC_##name##_Final, CC_##name##_DIGEST_LENGTH, CC_##name##_BLOCK_BYTES}
static const Hash hashes[] = {ROW(SHA1), ROW(MD5), ROW(SHA256), ROW(SHA384), ROW(SHA512), ROW(SHA224)};

static void feed(const Hash *hash, void *c, const void *data, size_t count) {
    for (const uint8_t *p = data; count;) {
        CC_LONG part = count < 1u << 30 ? count : 1u << 30;
        hash->update(c, p, part);
        p += part;
        count -= part;
    }
}

void CCHmacInit(CCHmacContext *ctx, CCHmacAlgorithm algorithm, const void *key, size_t keyLength) {
    if (algorithm > kCCHmacAlgSHA224) abort();
    const Hash *hash = &hashes[ctx->algorithm = algorithm];
    uint8_t inside[128] = {0};
    if (keyLength > hash->block) {
        hash->init(&ctx->inner);
        feed(hash, &ctx->inner, key, keyLength);
        hash->final(inside, &ctx->inner);
    } else if (keyLength) {
        memcpy(inside, key, keyLength);
    }
    for (size_t i = 0; i < hash->block; i++) {
        ctx->outer[i] = inside[i] ^ 0x5c;
        inside[i] ^= 0x36;
    }
    hash->init(&ctx->inner);
    hash->update(&ctx->inner, inside, hash->block);
}

void CCHmacUpdate(CCHmacContext *ctx, const void *data, size_t dataLength) { feed(&hashes[ctx->algorithm], &ctx->inner, data, dataLength); }

void CCHmacFinal(CCHmacContext *ctx, void *macOut) {
    const Hash *hash = &hashes[ctx->algorithm];
    uint8_t digest[64];
    hash->final(digest, &ctx->inner);
    hash->init(&ctx->inner);
    hash->update(&ctx->inner, ctx->outer, hash->block);
    hash->update(&ctx->inner, digest, hash->size);
    hash->final(macOut, &ctx->inner);
}

void CCHmac(CCHmacAlgorithm algorithm, const void *key, size_t keyLength, const void *data, size_t dataLength, void *macOut) {
    CCHmacContext ctx;
    CCHmacInit(&ctx, algorithm, key, keyLength);
    CCHmacUpdate(&ctx, data, dataLength);
    CCHmacFinal(&ctx, macOut);
}

int CCKeyDerivationPBKDF(CCPBKDFAlgorithm algorithm, const char *password, size_t passwordLen, const uint8_t *salt, size_t saltLen,
                         CCPseudoRandomAlgorithm prf, unsigned rounds, uint8_t *derivedKey, size_t derivedKeyLen) {
    static const CCHmacAlgorithm kinds[] = {0, kCCHmacAlgSHA1, kCCHmacAlgSHA224, kCCHmacAlgSHA256, kCCHmacAlgSHA384, kCCHmacAlgSHA512};
    if (algorithm != kCCPBKDF2 || !password && passwordLen || !salt && saltLen || !prf || prf > kCCPRFHmacAlgSHA512 || !rounds || !derivedKey || !derivedKeyLen)
        return kCCParamError;
    size_t size = hashes[kinds[prf]].size;
    CCHmacContext keyed, ctx;
    CCHmacInit(&keyed, kinds[prf], password, passwordLen);
    for (uint32_t n = 1; derivedKeyLen; n++) {
        uint8_t number[4] = {n >> 24, n >> 16, n >> 8, n}, last[64], sum[64];
        ctx = keyed;
        CCHmacUpdate(&ctx, salt, saltLen);
        CCHmacUpdate(&ctx, number, 4);
        CCHmacFinal(&ctx, last);
        memcpy(sum, last, size);
        for (unsigned i = 1; i < rounds; i++) {
            ctx = keyed;
            CCHmacUpdate(&ctx, last, size);
            CCHmacFinal(&ctx, last);
            for (size_t k = 0; k < size; k++) sum[k] ^= last[k];
        }
        size_t part = derivedKeyLen < size ? derivedKeyLen : size;
        memcpy(derivedKey, sum, part);
        derivedKey += part;
        derivedKeyLen -= part;
    }
    return kCCSuccess;
}

CCRNGStatus CCRandomGenerateBytes(void *bytes, size_t count) {
    for (uint8_t *p = bytes; count;) {
        size_t part = count < 256 ? count : 256;
        if (getentropy(p, part)) return kCCRNGFailure;
        p += part;
        count -= part;
    }
    return kCCSuccess;
}

/* MARK: AES */

struct _CCCryptor {
    CCOperation op;
    CCMode mode;
    bool pads;
    size_t held, turn;
    int rounds;
    uint8_t chain[16], pad[16], buffer[16], aes[240];
};

static uint8_t box[256], back[256];

static uint8_t twice(uint8_t x) { return x << 1 ^ (x >> 7) * 0x1b; }
static uint8_t times(uint8_t x, uint8_t y) {
    uint8_t sum = 0;
    for (; y; y >>= 1, x = twice(x)) if (y & 1) sum ^= x;
    return sum;
}

__attribute__((constructor)) static void make_boxes(void) {
    uint8_t p = 1, q = 1;
    do {
        p ^= twice(p);
        q ^= q << 1; q ^= q << 2; q ^= q << 4;
        if (q & 0x80) q ^= 0x09;
        uint8_t x = q ^ (q << 1 | q >> 7) ^ (q << 2 | q >> 6) ^ (q << 3 | q >> 5) ^ (q << 4 | q >> 4) ^ 0x63;
        box[p] = x;
        back[x] = p;
    } while (p != 1);
    box[0] = 0x63;
    back[0x63] = 0;
}

static void aes_key(CCCryptorRef c, const uint8_t *key, size_t size) {
    c->rounds = size / 4 + 6;
    memcpy(c->aes, key, size);
    uint8_t step = 1;
    for (size_t i = size; i < 16 * (size_t)(c->rounds + 1); i += 4) {
        uint8_t w[4];
        memcpy(w, c->aes + i - 4, 4);
        if (i % size == 0) {
            uint8_t first = w[0];
            w[0] = box[w[1]] ^ step; w[1] = box[w[2]]; w[2] = box[w[3]]; w[3] = box[first];
            step = twice(step);
        } else if (size == 32 && i % size == 16) {
            for (int k = 0; k < 4; k++) w[k] = box[w[k]];
        }
        for (int k = 0; k < 4; k++) c->aes[i + k] = c->aes[i + k - size] ^ w[k];
    }
}

static void add_key(uint8_t *s, const uint8_t *key) { for (int i = 0; i < 16; i++) s[i] ^= key[i]; }

static void aes_forward(CCCryptorRef c, uint8_t *s) {
    add_key(s, c->aes);
    for (int round = 1; round <= c->rounds; round++) {
        uint8_t t[16];
        for (int i = 0; i < 16; i++) t[i] = box[s[(i + i % 4 * 4) % 16]];
        for (int i = 0; i < 16; i += 4) {
            uint8_t all = t[i] ^ t[i + 1] ^ t[i + 2] ^ t[i + 3];
            for (int k = 0; k < 4; k++) s[i + k] = round == c->rounds ? t[i + k] : t[i + k] ^ all ^ twice(t[i + k] ^ t[i + (k + 1) % 4]);
        }
        add_key(s, c->aes + 16 * round);
    }
}

static void aes_backward(CCCryptorRef c, uint8_t *s) {
    for (int round = c->rounds; round; round--) {
        uint8_t t[16];
        add_key(s, c->aes + 16 * round);
        for (int i = 0; i < 16; i += 4)
            for (int k = 0; k < 4; k++)
                t[i + k] = round == c->rounds ? s[i + k]
                    : times(s[i + k], 14) ^ times(s[i + (k + 1) % 4], 11) ^ times(s[i + (k + 2) % 4], 13) ^ times(s[i + (k + 3) % 4], 9);
        for (int i = 0; i < 16; i++) s[(i + i % 4 * 4) % 16] = back[t[i]];
    }
    add_key(s, c->aes);
}

static void one_block(CCCryptorRef c, uint8_t *s) {
    uint8_t given[16];
    memcpy(given, s, 16);
    if (c->op == kCCEncrypt) {
        if (c->mode == kCCModeCBC) add_key(s, c->chain);
        aes_forward(c, s);
        memcpy(c->chain, s, 16);
    } else {
        aes_backward(c, s);
        if (c->mode == kCCModeCBC) add_key(s, c->chain);
        memcpy(c->chain, given, 16);
    }
}

/* The modes that make a stream of bytes from the cipher. */
static uint8_t one_byte(CCCryptorRef c, uint8_t given) {
    if (c->turn == 0 || c->mode == kCCModeCFB8) {
        memcpy(c->pad, c->chain, 16);
        aes_forward(c, c->pad);
        if (c->mode == kCCModeCTR) for (int i = 15; i >= 0 && !++c->chain[i]; i--) {}
        if (c->mode == kCCModeOFB) memcpy(c->chain, c->pad, 16);
    }
    uint8_t made = given ^ c->pad[c->mode == kCCModeCFB8 ? 0 : c->turn], kept = c->op == kCCEncrypt ? made : given;
    if (c->mode == kCCModeCFB) c->chain[c->turn] = kept;
    if (c->mode == kCCModeCFB8) {
        memmove(c->chain, c->chain + 1, 15);
        c->chain[15] = kept;
    }
    c->turn = (c->turn + 1) % 16;
    return made;
}

static bool in_blocks(CCCryptorRef c) { return c->mode == kCCModeECB || c->mode == kCCModeCBC; }

CCCryptorStatus CCCryptorCreateWithMode(CCOperation op, CCMode mode, CCAlgorithm alg, CCPadding padding, const void *iv, const void *key,
                                        size_t keyLength, const void *tweak, size_t tweakLength, int numRounds, CCModeOptions options,
                                        CCCryptorRef *cryptorRef) {
    if (!cryptorRef || !key || op > kCCDecrypt) return kCCParamError;
    *cryptorRef = NULL;
    if (alg != kCCAlgorithmAES || mode < kCCModeECB || mode > kCCModeCFB8 || (mode > kCCModeCTR && mode != kCCModeOFB && mode != kCCModeCFB8))
        return kCCUnimplemented;
    if (keyLength != 16 && keyLength != 24 && keyLength != 32) return kCCKeySizeError;
    CCCryptorRef c = calloc(1, sizeof *c);
    if (!c) return kCCMemoryFailure;
    c->op = op;
    c->mode = mode;
    c->pads = padding == ccPKCS7Padding && in_blocks(c);
    aes_key(c, key, keyLength);
    if (iv) memcpy(c->chain, iv, 16);
    *cryptorRef = c;
    return kCCSuccess;
}

CCCryptorStatus CCCryptorCreate(CCOperation op, CCAlgorithm alg, CCOptions options, const void *key, size_t keyLength, const void *iv,
                                CCCryptorRef *cryptorRef) {
    return CCCryptorCreateWithMode(op, options & kCCOptionECBMode ? kCCModeECB : kCCModeCBC, alg,
                                   options & kCCOptionPKCS7Padding ? ccPKCS7Padding : ccNoPadding, iv, key, keyLength, NULL, 0, 0, 0, cryptorRef);
}

CCCryptorStatus CCCryptorRelease(CCCryptorRef cryptorRef) {
    if (!cryptorRef) return kCCSuccess;
    memset(cryptorRef, 0, sizeof *cryptorRef);
    free(cryptorRef);
    return kCCSuccess;
}

size_t CCCryptorGetOutputLength(CCCryptorRef c, size_t inputLength, bool final) {
    if (!c) return 0;
    if (!in_blocks(c)) return inputLength;
    size_t all = c->held + inputLength;
    if (!c->pads) return all / 16 * 16;
    if (!final) return (all / 16 - (c->op == kCCDecrypt && all && all % 16 == 0)) * 16;
    return c->op == kCCEncrypt ? all / 16 * 16 + 16 : all;
}

CCCryptorStatus CCCryptorUpdate(CCCryptorRef c, const void *dataIn, size_t dataInLength, void *dataOut, size_t dataOutAvailable,
                                size_t *dataOutMoved) {
    if (!c || (!dataIn && dataInLength) || (!dataOut && dataOutAvailable)) return kCCParamError;
    const uint8_t *in = dataIn;
    uint8_t *out = dataOut;
    if (dataOutMoved) *dataOutMoved = 0;
    if (!in_blocks(c)) {
        if (dataOutAvailable < dataInLength) return kCCBufferTooSmall;
        for (size_t i = 0; i < dataInLength; i++) out[i] = one_byte(c, in[i]);
        if (dataOutMoved) *dataOutMoved = dataInLength;
        return kCCSuccess;
    }
    /* The last block stays back while it may hold the padding. */
    bool waits = c->pads && c->op == kCCDecrypt;
    size_t all = c->held + dataInLength, blocks = all / 16 - (waits && all && all % 16 == 0);
    if (dataOutAvailable < blocks * 16) return kCCBufferTooSmall;
    for (size_t n = 0; n < blocks; n++) {
        uint8_t block[16];
        memcpy(block, c->buffer, c->held);
        memcpy(block + c->held, in, 16 - c->held);
        in += 16 - c->held;
        dataInLength -= 16 - c->held;
        c->held = 0;
        one_block(c, block);
        memcpy(out + 16 * n, block, 16);
    }
    if (dataInLength) memcpy(c->buffer + c->held, in, dataInLength);
    c->held += dataInLength;
    if (dataOutMoved) *dataOutMoved = blocks * 16;
    return kCCSuccess;
}

CCCryptorStatus CCCryptorFinal(CCCryptorRef c, void *dataOut, size_t dataOutAvailable, size_t *dataOutMoved) {
    if (!c) return kCCParamError;
    if (dataOutMoved) *dataOutMoved = 0;
    if (!in_blocks(c)) return kCCSuccess;
    if (!c->pads) return c->held ? kCCAlignmentError : kCCSuccess;
    uint8_t block[16];
    size_t count = 16;
    memcpy(block, c->buffer, 16);
    if (c->op == kCCEncrypt) {
        memset(block + c->held, 16 - c->held, 16 - c->held);
        if (dataOutAvailable < 16) return kCCBufferTooSmall;
        one_block(c, block);
    } else {
        if (c->held != 16) return kCCSuccess; /* Apple drops an incomplete block without an error. */
        one_block(c, block);
        /* As recorded, Apple looks at the last byte only, and gives the whole block if that can't be padding. A wrong key is no error. */
        uint8_t last = block[15];
        count = last && last <= 16 ? 16 - last : 16;
        if (dataOutAvailable < count) return kCCBufferTooSmall;
    }
    c->held = 0;
    if (count) memcpy(dataOut, block, count);
    if (dataOutMoved) *dataOutMoved = count;
    return kCCSuccess;
}

CCCryptorStatus CCCryptorReset(CCCryptorRef c, const void *iv) {
    if (!c) return kCCParamError;
    if (c->mode != kCCModeCBC && c->mode != kCCModeCTR) return kCCUnimplemented; /* As recorded. */
    c->held = c->turn = 0;
    if (iv) memcpy(c->chain, iv, 16);
    else memset(c->chain, 0, 16);
    return kCCSuccess;
}

CCCryptorStatus CCCrypt(CCOperation op, CCAlgorithm alg, CCOptions options, const void *key, size_t keyLength, const void *iv,
                        const void *dataIn, size_t dataInLength, void *dataOut, size_t dataOutAvailable, size_t *dataOutMoved) {
    CCCryptorRef c;
    CCCryptorStatus status = CCCryptorCreate(op, alg, options, key, keyLength, iv, &c);
    if (status) return status;
    size_t needed = CCCryptorGetOutputLength(c, dataInLength, true), first = 0, rest = 0;
    if (needed > dataOutAvailable) {
        if (dataOutMoved) *dataOutMoved = needed;
        CCCryptorRelease(c);
        return kCCBufferTooSmall;
    }
    status = CCCryptorUpdate(c, dataIn, dataInLength, dataOut, dataOutAvailable, &first);
    if (!status) status = CCCryptorFinal(c, dataOut ? (uint8_t *)dataOut + first : NULL, dataOutAvailable - first, &rest);
    if (dataOutMoved) *dataOutMoved = first + rest;
    CCCryptorRelease(c);
    return status;
}
