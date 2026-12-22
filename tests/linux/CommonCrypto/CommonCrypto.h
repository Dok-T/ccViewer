// The part of Apple's CommonCrypto that the tested files use, made from OpenSSL. For the tests on Linux only.
#ifndef TESTS_COMMONCRYPTO_H
#define TESTS_COMMONCRYPTO_H

#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/hmac.h>
#include <openssl/rand.h>

typedef int32_t CCCryptorStatus;
typedef uint32_t CCOperation, CCAlgorithm, CCOptions, CCMode, CCPadding, CCModeOptions;
typedef uint32_t CCPBKDFAlgorithm, CCPseudoRandomAlgorithm, CCHmacAlgorithm, CCWrappingAlgorithm;

enum { kCCSuccess = 0, kCCParamError = -4300, kCCDecodeError = -4304 };
enum { kCCEncrypt = 0, kCCDecrypt = 1 };
enum { kCCAlgorithmAES = 0 };
enum { kCCOptionECBMode = 2 };
enum { kCCModeCTR = 4 };
enum { ccNoPadding = 0 };
enum { kCCModeOptionCTR_BE = 2 };
enum { kCCKeySizeAES128 = 16, kCCKeySizeAES192 = 24, kCCKeySizeAES256 = 32, kCCBlockSizeAES128 = 16 };
enum { kCCPBKDF2 = 2 };
enum { kCCPRFHmacAlgSHA256 = 3 };
enum { kCCHmacAlgSHA256 = 2, kCCHmacAlgSHA384 = 3, kCCHmacAlgSHA512 = 4 };
enum { kCCWRAPAES = 1 };
#define CC_SHA256_DIGEST_LENGTH 32
#define CC_SHA384_DIGEST_LENGTH 48
#define CC_SHA512_DIGEST_LENGTH 64

// AES-ECB without padding
static inline CCCryptorStatus CCCrypt(CCOperation op, CCAlgorithm alg, CCOptions options, const void *key, size_t keyLength, const void *iv, const void *dataIn, size_t dataInLength, void *dataOut, size_t dataOutAvailable, size_t *dataOutMoved) {
    const EVP_CIPHER *cipher = keyLength == 16 ? EVP_aes_128_ecb() : keyLength == 24 ? EVP_aes_192_ecb() : keyLength == 32 ? EVP_aes_256_ecb() : NULL;
    if (!cipher || alg != kCCAlgorithmAES || options != kCCOptionECBMode || iv || dataInLength % 16 || dataOutAvailable < dataInLength) return kCCParamError;
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    int moved = 0;
    int ok = EVP_CipherInit_ex(ctx, cipher, NULL, (const unsigned char *)key, NULL, op == kCCEncrypt) && EVP_CIPHER_CTX_set_padding(ctx, 0)
        && EVP_CipherUpdate(ctx, (unsigned char *)dataOut, &moved, (const unsigned char *)dataIn, (int)dataInLength);
    EVP_CIPHER_CTX_free(ctx);
    if (dataOutMoved) *dataOutMoved = (size_t)moved;
    return ok ? kCCSuccess : kCCParamError;
}

typedef struct _CCCryptor *CCCryptorRef;

static inline CCCryptorStatus CCCryptorCreateWithMode(CCOperation op, CCMode mode, CCAlgorithm alg, CCPadding padding, const void *iv, const void *key, size_t keyLength, const void *tweak, size_t tweakLength, int numRounds, CCModeOptions options, CCCryptorRef *cryptorRef) {
    const EVP_CIPHER *cipher = keyLength == 16 ? EVP_aes_128_ctr() : keyLength == 32 ? EVP_aes_256_ctr() : NULL;
    if (!cipher || mode != kCCModeCTR) return kCCParamError;
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    if (!EVP_CipherInit_ex(ctx, cipher, NULL, (const unsigned char *)key, (const unsigned char *)iv, 1)) { EVP_CIPHER_CTX_free(ctx); return kCCParamError; }
    *cryptorRef = (CCCryptorRef)ctx;
    return kCCSuccess;
}
static inline size_t CCCryptorGetOutputLength(CCCryptorRef cryptor, size_t inputLength, bool final) { return inputLength; }
static inline CCCryptorStatus CCCryptorUpdate(CCCryptorRef cryptor, const void *dataIn, size_t dataInLength, void *dataOut, size_t dataOutAvailable, size_t *dataOutMoved) {
    int moved = 0;
    if (dataOutAvailable < dataInLength) return kCCParamError;
    int ok = dataInLength == 0 || EVP_CipherUpdate((EVP_CIPHER_CTX *)cryptor, (unsigned char *)dataOut, &moved, (const unsigned char *)dataIn, (int)dataInLength);
    *dataOutMoved = (size_t)moved;
    return ok ? kCCSuccess : kCCParamError;
}
static inline CCCryptorStatus CCCryptorFinal(CCCryptorRef cryptor, void *dataOut, size_t dataOutAvailable, size_t *dataOutMoved) { *dataOutMoved = 0; return kCCSuccess; }
static inline CCCryptorStatus CCCryptorRelease(CCCryptorRef cryptor) { EVP_CIPHER_CTX_free((EVP_CIPHER_CTX *)cryptor); return kCCSuccess; }

static inline int CCKeyDerivationPBKDF(CCPBKDFAlgorithm algorithm, const void *password, size_t passwordLen, const uint8_t *salt, size_t saltLen, CCPseudoRandomAlgorithm prf, unsigned rounds, uint8_t *derivedKey, size_t derivedKeyLen) {
    if (algorithm != kCCPBKDF2 || prf != kCCPRFHmacAlgSHA256) return kCCParamError;
    return PKCS5_PBKDF2_HMAC(passwordLen ? (const char *)password : "", (int)passwordLen, salt, (int)saltLen, (int)rounds, EVP_sha256(), (int)derivedKeyLen, derivedKey) ? kCCSuccess : kCCParamError;
}

typedef struct { HMAC_CTX *ctx; } CCHmacContext;
static inline const EVP_MD *tests_md(CCHmacAlgorithm algorithm) {
    return algorithm == kCCHmacAlgSHA256 ? EVP_sha256() : algorithm == kCCHmacAlgSHA384 ? EVP_sha384() : EVP_sha512();
}
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static inline void CCHmacInit(CCHmacContext *context, CCHmacAlgorithm algorithm, const void *key, size_t keyLength) {
    context->ctx = HMAC_CTX_new();
    HMAC_Init_ex(context->ctx, key, (int)keyLength, tests_md(algorithm), NULL);
}
static inline void CCHmacUpdate(CCHmacContext *context, const void *data, size_t dataLength) { HMAC_Update(context->ctx, (const unsigned char *)data, dataLength); }
static inline void CCHmacFinal(CCHmacContext *context, void *macOut) {
    unsigned length = 0;
    HMAC_Final(context->ctx, (unsigned char *)macOut, &length);
    HMAC_CTX_free(context->ctx);
}
#pragma clang diagnostic pop
static inline void CCHmac(CCHmacAlgorithm algorithm, const void *key, size_t keyLength, const void *data, size_t dataLength, void *macOut) {
    unsigned length = 0;
    HMAC(tests_md(algorithm), key, (int)keyLength, (const unsigned char *)data, dataLength, (unsigned char *)macOut, &length);
}

// AES key wrap (RFC 3394)
static const uint8_t CCrfc3394_ivBytes[8] = {0xA6, 0xA6, 0xA6, 0xA6, 0xA6, 0xA6, 0xA6, 0xA6};
static const uint8_t *const CCrfc3394_iv = CCrfc3394_ivBytes;
static const size_t CCrfc3394_ivLen = 8;
static inline size_t CCSymmetricWrappedSize(CCWrappingAlgorithm algorithm, size_t rawKeyLen) { return rawKeyLen + 8; }
static inline size_t CCSymmetricUnwrappedSize(CCWrappingAlgorithm algorithm, size_t wrappedKeyLen) { return wrappedKeyLen - 8; }
static inline int tests_wrap(int encrypt, const uint8_t *kek, size_t kekLen, const uint8_t *in, size_t inLen, uint8_t *out, size_t *outLen) {
    if (kekLen != 32) return kCCParamError;
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    EVP_CIPHER_CTX_set_flags(ctx, EVP_CIPHER_CTX_FLAG_WRAP_ALLOW);
    int moved = 0;
    int ok = EVP_CipherInit_ex(ctx, EVP_aes_256_wrap(), NULL, kek, NULL, encrypt) && EVP_CipherUpdate(ctx, out, &moved, in, (int)inLen) > 0 && moved > 0;
    EVP_CIPHER_CTX_free(ctx);
    *outLen = (size_t)(ok ? moved : 0);
    return ok ? kCCSuccess : kCCDecodeError;
}
static inline int CCSymmetricKeyWrap(CCWrappingAlgorithm algorithm, const uint8_t *iv, size_t ivLen, const uint8_t *kek, size_t kekLen, const uint8_t *rawKey, size_t rawKeyLen, uint8_t *wrappedKey, size_t *wrappedKeyLen) {
    return tests_wrap(1, kek, kekLen, rawKey, rawKeyLen, wrappedKey, wrappedKeyLen);
}
static inline int CCSymmetricKeyUnwrap(CCWrappingAlgorithm algorithm, const uint8_t *iv, size_t ivLen, const uint8_t *kek, size_t kekLen, const uint8_t *wrappedKey, size_t wrappedKeyLen, uint8_t *rawKey, size_t *rawKeyLen) {
    return tests_wrap(0, kek, kekLen, wrappedKey, wrappedKeyLen, rawKey, rawKeyLen);
}

// from Security and Darwin
#define errSecSuccess 0
static const void *const kSecRandomDefault = NULL;
static inline int SecRandomCopyBytes(const void *rnd, size_t count, void *bytes) { return RAND_bytes((unsigned char *)bytes, (int)count) == 1 ? 0 : -1; }
static inline int timingsafe_bcmp(const void *a, const void *b, size_t length) { return CRYPTO_memcmp(a, b, length); }

#endif
