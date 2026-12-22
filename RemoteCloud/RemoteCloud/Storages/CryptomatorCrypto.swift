//
//  CryptomatorCrypto.swift
//  RemoteCloud
//
//  The ciphers of Cryptomator: AES-SIV for names, key wrapping and the checks of the vault file.
//  tests/run-crypto-formats.sh compiles this file on Linux: it may only import Foundation and CommonCrypto.
//

import Foundation
import CommonCrypto
#if canImport(Security)
import Security
#endif

class BASE32 {
    // https://github.com/norio-nomura/Base32/blob/master/Sources/Base32/Base32.swift
    static let alphabetEncodeTable: [Int8] = ["A","B","C","D","E","F","G","H","I","J","K","L","M","N","O","P","Q","R","S","T","U","V","W","X","Y","Z","2","3","4","5","6","7"].map { (c: UnicodeScalar) -> Int8 in Int8(c.value) }

    public class func base32encode(input: Data) -> String? {
        let table = alphabetEncodeTable
        if input.count == 0 {
            return ""
        }
        let resultBufferSize = Int(ceil(Double(input.count) / 5)) * 8 + 1    // need null termination
        var resultBuffer = [Int8](repeating: 0, count: resultBufferSize)
        var base32Encoded: String?
        input.withUnsafeBytes { data in
            let bytes = data.bindMemory(to: UInt8.self)
            var encoded = [Int8](repeating: 0, count: 9)
            
            var length = input.count
            var inOffset = 0
            var outOffset = 0
            
            // encode regular blocks
            while length >= 5 {
                encoded[0] = table[Int(bytes[inOffset] >> 3)]
                encoded[1] = table[Int((bytes[inOffset] & 0b00000111) << 2 | bytes[inOffset+1] >> 6)]
                encoded[2] = table[Int((bytes[inOffset+1] & 0b00111110) >> 1)]
                encoded[3] = table[Int((bytes[inOffset+1] & 0b00000001) << 4 | bytes[inOffset+2] >> 4)]
                encoded[4] = table[Int((bytes[inOffset+2] & 0b00001111) << 1 | bytes[inOffset+3] >> 7)]
                encoded[5] = table[Int((bytes[inOffset+3] & 0b01111100) >> 2)]
                encoded[6] = table[Int((bytes[inOffset+3] & 0b00000011) << 3 | bytes[inOffset+4] >> 5)]
                encoded[7] = table[Int((bytes[inOffset+4] & 0b00011111))]
                
                length -= 5
                inOffset += 5
                resultBuffer[outOffset..<(outOffset+8)] = encoded[0..<8]
                outOffset += 8
            }
            
            // encode last block
            var byte0, byte1, byte2, byte3, byte4: UInt8
            (byte0, byte1, byte2, byte3, byte4) = (0,0,0,0,0)
            switch length {
            case 4:
                byte3 = bytes[inOffset+3]
                encoded[6] = table[Int((byte3 & 0b00000011) << 3 | byte4 >> 5)]
                encoded[5] = table[Int((byte3 & 0b01111100) >> 2)]
                fallthrough
            case 3:
                byte2 = bytes[inOffset+2]
                encoded[4] = table[Int((byte2 & 0b00001111) << 1 | byte3 >> 7)]
                fallthrough
            case 2:
                byte1 = bytes[inOffset+1]
                encoded[3] = table[Int((byte1 & 0b00000001) << 4 | byte2 >> 4)]
                encoded[2] = table[Int((byte1 & 0b00111110) >> 1)]
                fallthrough
            case 1:
                byte0 = bytes[inOffset]
                encoded[1] = table[Int((byte0 & 0b00000111) << 2 | byte1 >> 6)]
                encoded[0] = table[Int(byte0 >> 3)]
            default: break
            }
            
            // padding
            let pad = Int8(UnicodeScalar("=").value)
            switch length {
            case 0:
                encoded[0] = 0
                resultBuffer[outOffset..<(outOffset+1)] = encoded[0..<1]
            case 1:
                encoded[2] = pad
                encoded[3] = pad
                fallthrough
            case 2:
                encoded[4] = pad
                fallthrough
            case 3:
                encoded[5] = pad
                encoded[6] = pad
                fallthrough
            case 4:
                encoded[7] = pad
                fallthrough
            default:
                encoded[8] = 0
                resultBuffer[outOffset..<(outOffset+9)] = encoded[0..<9]
                break
            }
            base32Encoded = String(validatingUTF8: resultBuffer)
        }
        return base32Encoded
    }
    
    static let __: UInt8 = 255
    static let alphabetDecodeTable: [UInt8] = [
        __,__,__,__, __,__,__,__, __,__,__,__, __,__,__,__,  // 0x00 - 0x0F
        __,__,__,__, __,__,__,__, __,__,__,__, __,__,__,__,  // 0x10 - 0x1F
        __,__,__,__, __,__,__,__, __,__,__,__, __,__,__,__,  // 0x20 - 0x2F
        __,__,26,27, 28,29,30,31, __,__,__,__, __,__,__,__,  // 0x30 - 0x3F
        __, 0, 1, 2,  3, 4, 5, 6,  7, 8, 9,10, 11,12,13,14,  // 0x40 - 0x4F
        15,16,17,18, 19,20,21,22, 23,24,25,__, __,__,__,__,  // 0x50 - 0x5F
        __, 0, 1, 2,  3, 4, 5, 6,  7, 8, 9,10, 11,12,13,14,  // 0x60 - 0x6F
        15,16,17,18, 19,20,21,22, 23,24,25,__, __,__,__,__,  // 0x70 - 0x7F
        __,__,__,__, __,__,__,__, __,__,__,__, __,__,__,__,  // 0x80 - 0x8F
        __,__,__,__, __,__,__,__, __,__,__,__, __,__,__,__,  // 0x90 - 0x9F
        __,__,__,__, __,__,__,__, __,__,__,__, __,__,__,__,  // 0xA0 - 0xAF
        __,__,__,__, __,__,__,__, __,__,__,__, __,__,__,__,  // 0xB0 - 0xBF
        __,__,__,__, __,__,__,__, __,__,__,__, __,__,__,__,  // 0xC0 - 0xCF
        __,__,__,__, __,__,__,__, __,__,__,__, __,__,__,__,  // 0xD0 - 0xDF
        __,__,__,__, __,__,__,__, __,__,__,__, __,__,__,__,  // 0xE0 - 0xEF
        __,__,__,__, __,__,__,__, __,__,__,__, __,__,__,__,  // 0xF0 - 0xFF
    ]
    
    public class func base32decode(input: String) -> Data? {
        let table = alphabetDecodeTable
        
        // calc padding length
        func getLeastPaddingLength(_ string: String) -> Int {
            if string.hasSuffix("======") {
                return 6
            } else if string.hasSuffix("====") {
                return 4
            } else if string.hasSuffix("===") {
                return 3
            } else if string.hasSuffix("=") {
                return 1
            } else {
                return 0
            }
        }

        let leastPaddingLength = getLeastPaddingLength(input)
        
        var remainEncodedLength = input.count - leastPaddingLength
        var additionalBytes = 0
        switch remainEncodedLength % 8 {
        // valid
        case 0: break
        case 2: additionalBytes = 1
        case 4: additionalBytes = 2
        case 5: additionalBytes = 3
        case 7: additionalBytes = 4
        default:
            print("string length is invalid.")
            return nil
        }
        
        var result = Data()
        
        let inputdata = input.map { UInt8($0.unicodeScalars.first!.value) }
        return inputdata.withUnsafeBytes { indata in
            let encoded = indata.bindMemory(to: UInt8.self)
            var decoded = [UInt8](repeating: 0, count: 5)
            
            // decode regular blocks
            var value = [UInt8](repeating: 0, count: 8)
            var inOffset = 0

            while remainEncodedLength >= 8 {
                value[0] = table[Int(encoded[inOffset])]
                value[1] = table[Int(encoded[inOffset+1])]
                value[2] = table[Int(encoded[inOffset+2])]
                value[3] = table[Int(encoded[inOffset+3])]
                value[4] = table[Int(encoded[inOffset+4])]
                value[5] = table[Int(encoded[inOffset+5])]
                value[6] = table[Int(encoded[inOffset+6])]
                value[7] = table[Int(encoded[inOffset+7])]
                
                guard value.allSatisfy({ $0 < 32 }) else {
                    return nil
                }
                
                decoded[0] = value[0] << 3 | value[1] >> 2
                decoded[1] = value[1] << 6 | value[2] << 1 | value[3] >> 4
                decoded[2] = value[3] << 4 | value[4] >> 1
                decoded[3] = value[4] << 7 | value[5] << 2 | value[6] >> 3
                decoded[4] = value[6] << 5 | value[7]
                
                remainEncodedLength -= 8
                inOffset += 8
                result.append(contentsOf: decoded)
            }
            
            // decode last block
            var value0, value1, value2, value3, value4, value5, value6: UInt8
            (value0, value1, value2, value3, value4, value5, value6) = (0,0,0,0,0,0,0)
            switch remainEncodedLength {
            case 7:
                value6 = table[Int(encoded[inOffset+6])]
                value5 = table[Int(encoded[inOffset+5])]
                guard value6 < 32, value5 < 32 else {
                    return nil
                }
                fallthrough
            case 5:
                value4 = table[Int(encoded[inOffset+4])]
                guard value4 < 32 else {
                    return nil
                }
                fallthrough
            case 4:
                value3 = table[Int(encoded[inOffset+3])]
                value2 = table[Int(encoded[inOffset+2])]
                guard value3 < 32, value2 < 32 else {
                    return nil
                }
                fallthrough
            case 2:
                value1 = table[Int(encoded[inOffset+1])]
                value0 = table[Int(encoded[inOffset+0])]
                guard value1 < 32, value0 < 32 else {
                    return nil
                }
            default: break
            }
            switch remainEncodedLength {
            case 7:
                decoded[3] = value4 << 7 | value5 << 2 | value6 >> 3
                fallthrough
            case 5:
                decoded[2] = value3 << 4 | value4 >> 1
                fallthrough
            case 4:
                decoded[1] = value1 << 6 | value2 << 1 | value3 >> 4
                fallthrough
            case 2:
                decoded[0] = value0 << 3 | value1 >> 2
            default: break
            }
            
            if additionalBytes > 0 {
                result.append(contentsOf: decoded[0..<additionalBytes])
            }
            return result
        }
    }
}

public enum CryptoError: Error, Equatable {
    case invalidParameter(_ reason: String)
    case ccCryptorError(_ status: CCCryptorStatus)
    case unauthenticCiphertext
    case csprngError
    case ioError
}

class AesCtr {
    /**
     High-level AES-CTR wrapper around CommonCrypto primitives. Can be used for encryption and decryption (it is the same in CTR mode).

     - Parameter key: 128 or 256 bit encryption key
     - Parameter iv: 128 bit initialization vector (must not be reused!)
     - Parameter data: data to be encrypted/decrypted
     - Returns: encrypted/decrypted data
     */
    static func compute(key: [UInt8], iv: [UInt8], data: [UInt8]) throws -> [UInt8] {
        assert(key.count == kCCKeySizeAES256 || key.count == kCCKeySizeAES128, "key expected to be 128 or 256 bit")
        assert(iv.count == kCCBlockSizeAES128, "iv expected to be 128 bit")

        var cryptor: CCCryptorRef?
        var status = CCCryptorCreateWithMode(CCOperation(kCCEncrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding), iv, key, key.count, nil, 0, 0, CCModeOptions(kCCModeOptionCTR_BE), &cryptor)
        guard status == kCCSuccess, cryptor != nil else {
            throw CryptoError.invalidParameter("failed to initialize cryptor")
        }
        defer {
            CCCryptorRelease(cryptor)
        }

        let outlen = CCCryptorGetOutputLength(cryptor, data.count, true)
        var ciphertext = [UInt8](repeating: 0x00, count: outlen)

        var numEncryptedBytes = 0
        status = CCCryptorUpdate(cryptor, data, data.count, &ciphertext, ciphertext.count, &numEncryptedBytes)
        guard status == kCCSuccess else {
            throw CryptoError.ccCryptorError(status)
        }

        status = CCCryptorFinal(cryptor, &ciphertext, ciphertext.count, &numEncryptedBytes)
        guard status == kCCSuccess else {
            throw CryptoError.ccCryptorError(status)
        }

        return ciphertext
    }
}

class CryptoSupport {
    /**
     Creates an array of cryptographically secure random bytes.

     - Parameter size: The number of random bytes to return in the array.
     - Returns: An array with cryptographically secure random bytes.
     */
    func createRandomBytes(size: Int) throws -> [UInt8] {
        var randomBytes = [UInt8](repeating: 0x00, count: size)
        guard SecRandomCopyBytes(kSecRandomDefault, randomBytes.count, &randomBytes) == errSecSuccess else {
            throw CryptoError.csprngError
        }
        return randomBytes
    }

    /**
     Compares byte arrays in constant-time.

     The running time of this method is independent of the byte arrays compared, making it safe to use for comparing secret values such as cryptographic MACs.

     The byte arrays are expected to be of same length.

     - Parameter expected: Expected bytes for comparison.
     - Parameter actual: Actual bytes for comparison.
     - Returns: `true` if `expected` and `actual` are equal, otherwise `false`.
     */
    func compareBytes(expected: [UInt8], actual: [UInt8]) -> Bool {
        assert(expected.count == actual.count, "parameters should be of same length")
        return timingsafe_bcmp(expected, actual, expected.count) == 0
    }
}

class AesSiv {
    static let cryptoSupport = CryptoSupport()
    static let zero = [UInt8](repeating: 0x00, count: 16)
    static let dblConst: UInt8 = 0x87

    /**
     Encrypts plaintext using SIV mode.

     - Parameter aesKey: SIV mode requires two separate keys. You can use one long key, which is splitted in half. See [RFC 5297 Section 2.2](https://tools.ietf.org/html/rfc5297#section-2.2).
     - Parameter macKey: SIV mode requires two separate keys. You can use one long key, which is splitted in half. See [RFC 5297 Section 2.2](https://tools.ietf.org/html/rfc5297#section-2.2).
     - Parameter plaintext: Your plaintext, which shall be encrypted. It must not be longer than 2^32 - 16 bytes.
     - Parameter ad: Associated data, which gets authenticated but not encrypted.
     - Returns: IV + Ciphertext as a concatenated byte array.
     */
    static func encrypt(aesKey: [UInt8], macKey: [UInt8], plaintext: [UInt8], ad: [UInt8]...) throws -> [UInt8] {
        guard plaintext.count <= UInt32.max - 16 else {
            throw CryptoError.invalidParameter("plaintext must not be longer than 2^32 - 16 bytes")
        }
        let iv = try s2v(macKey: macKey, plaintext: plaintext, ad: ad)
        let ciphertext = try ctr(aesKey: aesKey, iv: iv, plaintext: plaintext)
        return iv + ciphertext
    }

    /**
     Decrypts ciphertext using SIV mode.

     - Parameter aesKey: SIV mode requires two separate keys. You can use one long key, which is splitted in half. See [RFC 5297 Section 2.2](https://tools.ietf.org/html/rfc5297#section-2.2).
     - Parameter macKey: SIV mode requires two separate keys. You can use one long key, which is splitted in half. See [RFC 5297 Section 2.2](https://tools.ietf.org/html/rfc5297#section-2.2).
     - Parameter ciphertext: Your ciphertext, which shall be decrypted. It must be at least 16 bytes.
     - Parameter ad: Associated data, which needs to be authenticated during decryption.
     - Returns: Plaintext byte array.
     */
    static func decrypt(aesKey: [UInt8], macKey: [UInt8], ciphertext: [UInt8], ad: [UInt8]...) throws -> [UInt8] {
        guard ciphertext.count >= 16 else {
            throw CryptoError.invalidParameter("ciphertext must be at least 16 bytes")
        }
        let iv = Array(ciphertext[..<16])
        let actualCiphertext = Array(ciphertext[16...])
        let plaintext = try ctr(aesKey: aesKey, iv: iv, plaintext: actualCiphertext)
        let control = try s2v(macKey: macKey, plaintext: plaintext, ad: ad)
        guard cryptoSupport.compareBytes(expected: control, actual: iv) else {
            throw CryptoError.unauthenticCiphertext
        }
        return plaintext
    }

    // MARK: - Internal

    static func ctr(aesKey key: [UInt8], iv: [UInt8], plaintext: [UInt8]) throws -> [UInt8] {
        // clear out the 31st and 63rd bit (see https://tools.ietf.org/html/rfc5297#section-2.5)
        var ctr = iv
        ctr[8] &= 0x7F
        ctr[12] &= 0x7F
        return try AesCtr.compute(key: key, iv: ctr, data: plaintext)
    }

    static func s2v(macKey: [UInt8], plaintext: [UInt8], ad: [[UInt8]]) throws -> [UInt8] {
        // Maximum permitted AD length is the block size in bits - 2
        assert(ad.count <= 126, "too many ad")

        // RFC 5297 defines a n == 0 case here. Where n is the length of the input vector:
        // S1 = associatedData1, S2 = associatedData2, ... Sn = plaintext
        // Since this method is invoked only by encrypt/decrypt, we always have a plaintext.
        // Thus n > 0

        var d = try cmac(macKey: macKey, data: zero)
        for s in ad {
            d = try xor(dbl(d), cmac(macKey: macKey, data: s))
        }

        let t: [UInt8]
        if plaintext.count >= 16 {
            t = xorend(plaintext, d)
        } else {
            t = xor(dbl(d), pad(plaintext))
        }

        return try cmac(macKey: macKey, data: t)
    }

    static func cmac(macKey key: [UInt8], data: [UInt8]) throws -> [UInt8] {
        // subkey generation:
        let l = try aes(key: key, plaintext: zero)
        let k1 = l[0] & 0x80 == 0x00 ? shiftLeft(l) : dbl(l)
        let k2 = k1[0] & 0x80 == 0x00 ? shiftLeft(k1) : dbl(k1)

        // determine number of blocks:
        let n = (data.count + 15) / 16
        let lastBlockIdx: Int
        let lastBlockComplete: Bool
        if n == 0 {
            lastBlockIdx = 0
            lastBlockComplete = false
        } else {
            lastBlockIdx = n - 1
            lastBlockComplete = data.count % 16 == 0
        }

        // blocks 0..<n:
        var mac = [UInt8](repeating: 0x00, count: 16)
        for i in 0 ..< lastBlockIdx {
            let block = Array(data[(16 * i) ..< (16 * (i + 1))])
            let y = xor(mac, block)
            mac = try aes(key: key, plaintext: y)
        }

        // block n:
        var lastBlock = Array(data[(16 * lastBlockIdx)...])
        if lastBlockComplete {
            lastBlock = xor(lastBlock, k1)
        } else {
            lastBlock = xor(pad(lastBlock), k2)
        }
        let y = xor(mac, lastBlock)
        mac = try aes(key: key, plaintext: y)

        return mac
    }

    private static func aes(key: [UInt8], plaintext: [UInt8]) throws -> [UInt8] {
        assert(key.count == kCCKeySizeAES128 || key.count == kCCKeySizeAES192 || key.count == kCCKeySizeAES256)
        assert(plaintext.count == kCCBlockSizeAES128, "Attempt to run AES-ECB for plaintext != one single block")

        var ciphertext = [UInt8](repeating: 0x00, count: kCCBlockSizeAES128)
        var ciphertextLen = 0
        let status = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode), key, key.count, nil, plaintext, plaintext.count, &ciphertext, kCCBlockSizeAES128, &ciphertextLen)

        guard status == kCCSuccess else {
            throw CryptoError.ccCryptorError(status)
        }

        return ciphertext
    }

    private static func shiftLeft(_ input: [UInt8]) -> [UInt8] {
        var output = [UInt8](repeating: 0x00, count: input.count)
        var bit: UInt8 = 0
        for i in (0 ..< input.count).reversed() {
            let b = input[i] & 0xFF
            output[i] = (b << 1) | bit
            bit = (b >> 7) & 1
        }
        return output
    }

    private static func dbl(_ block: [UInt8]) -> [UInt8] {
        var result = shiftLeft(block)
        if block[0] & 0x80 != 0x00 {
            result[block.count - 1] ^= dblConst
        }
        return result
    }

    private static func xor(_ data1: [UInt8], _ data2: [UInt8]) -> [UInt8] {
        assert(data1.count <= data2.count, "Length of first input must be <= length of second input.")
        var result = [UInt8](repeating: 0x00, count: data1.count)
        for i in 0 ..< data1.count {
            result[i] = data1[i] ^ data2[i]
        }
        return result
    }

    private static func xorend(_ data1: [UInt8], _ data2: [UInt8]) -> [UInt8] {
        assert(data1.count >= data2.count, "Length of first input must be >= length of second input.")
        var result = data1
        let diff = data1.count - data2.count
        for i in 0 ..< data2.count {
            result[i + diff] = data1[i + diff] ^ data2[i]
        }
        return result
    }

    // ISO/IEC 7816-4:2005 Padding: First bit 1, following bits 0
    private static func pad(_ data: [UInt8]) -> [UInt8] {
        var result = data
        if result.count < 16 {
            result.append(0x80)
        }
        while result.count < 16 {
            result.append(0x00)
        }
        return result
    }
}

class AES_CMAC {
    public class func digest(key: [UInt8], message: [UInt8]) -> [UInt8]? {
        guard [128,192,256].contains(key.count * 8) else {
            return nil
        }
        var sum = [UInt8](repeating: 0, count: 16)
        let mlen = message.count
        let mblocks = (mlen + 15) / 16
        if mblocks > 0 {
            for i in 0..<mblocks-1 {
                let w = zip(sum, message[i*16..<(i+1)*16]).map() { $0 ^ $1 }
                guard let c = AES(key: key, data: w) else {
                    return nil
                }
                sum = c
            }
        }
        guard let el = AES(key: key, data: [UInt8](repeating: 0, count: 16)) else {
            return nil
        }
        let key1 = generateSubkey(el: el)
        let key2 = generateSubkey(el: key1)
        
        if mlen > 0 && mlen % 16 == 0 {
            var w = [UInt8](repeating: 0, count: 16)
            for i in 0..<16 {
                w[i] = sum[i] ^ key1[i] ^ message[mlen-16+i]
            }
            guard let c = AES(key: key, data: w) else {
                return nil
            }
            sum = c
        }
        else {
            var m = mblocks > 0 ? Array(message[((mblocks-1)*16)...]) : [UInt8]()
            m.append(0x80)
            for _ in (m.count % 16)..<16 {
                m.append(0)
            }
            var w = [UInt8](repeating: 0, count: 16)
            for i in 0..<16 {
                w[i] = sum[i] ^ key2[i] ^ m[i]
            }
            guard let c = AES(key: key, data: w) else {
                return nil
            }
            sum = c
        }
        return sum
    }
    
    class func generateSubkey(el: [UInt8]) -> [UInt8] {
        let Rb: UInt8 = 0x87
        let lsb: Bool = (el[0] & 0x80) != 0
        var key = [UInt8](repeating: 0, count: 16)
        for i in 0..<15 {
            key[i] = (el[i] << 1) | (el[i + 1] >> 7)
        }
        key[15] = (el[15] << 1) ^ (lsb ? Rb : 0)
        return key
     }
    
    class func AES(key: [UInt8], data: [UInt8], decode: Bool = false) -> [UInt8]? {
        guard [128,192,256].contains(key.count * 8) else {
            return nil
        }
        var outBytes = [UInt8](repeating: 0, count: data.count)
        var status: CCCryptorStatus = CCCryptorStatus(kCCSuccess)
        var outLength = Int(0)
        status = CCCrypt(CCOperation(decode ? kCCDecrypt : kCCEncrypt),
                         CCAlgorithm(kCCAlgorithmAES),
                         CCOptions(kCCOptionECBMode),
                         key,
                         key.count,
                         nil,
                         data,
                         data.count,
                         &outBytes,
                         outBytes.count,
                         &outLength)
        guard status == kCCSuccess else {
            return nil
        }
        return outBytes
    }
}

func HMACSign(_ message: [UInt8], key: [UInt8], alg: String) -> [UInt8] {
    guard ["HS256", "HS384", "HS512"].contains(alg) else {
        return []
    }
    
    var commonCryptoAlgorithm: CCHmacAlgorithm {
        switch alg {
        case "HS256":
            return CCHmacAlgorithm(kCCHmacAlgSHA256)
        case "HS384":
            return CCHmacAlgorithm(kCCHmacAlgSHA384)
        case "HS512":
            return CCHmacAlgorithm(kCCHmacAlgSHA512)
        default:
            fatalError()
        }
    }

    var commonCryptoDigestLength: Int32 {
        switch alg {
        case "HS256":
            return CC_SHA256_DIGEST_LENGTH
        case "HS384":
            return CC_SHA384_DIGEST_LENGTH
        case "HS512":
            return CC_SHA512_DIGEST_LENGTH
        default:
            fatalError()
        }
    }
    
    var context = CCHmacContext()

    CCHmacInit(&context, commonCryptoAlgorithm, key, size_t(key.count))
    CCHmacUpdate(&context, message, size_t(message.count))
    var hmac = [UInt8](repeating: 0, count: Int(commonCryptoDigestLength))
    CCHmacFinal(&context, &hmac)

    return hmac
}

func wrapKey(_ rawKey: [UInt8], kek: [UInt8]) -> [UInt8] {
    var wrappedKeyLen = CCSymmetricWrappedSize(CCWrappingAlgorithm(kCCWRAPAES), rawKey.count)
    var wrappedKey = [UInt8](repeating: 0x00, count: wrappedKeyLen)
    let status = CCSymmetricKeyWrap(CCWrappingAlgorithm(kCCWRAPAES), CCrfc3394_iv, CCrfc3394_ivLen, kek, kek.count, rawKey, rawKey.count, &wrappedKey, &wrappedKeyLen)
    if status == kCCSuccess {
        return wrappedKey
    } else {
        return []
    }
}

func unwrapKey(_ wrappedKey: [UInt8], kek: [UInt8]) -> [UInt8] {
    var unwrappedKeyLen = CCSymmetricUnwrappedSize(CCWrappingAlgorithm(kCCWRAPAES), wrappedKey.count)
    var unwrappedKey = [UInt8](repeating: 0x00, count: unwrappedKeyLen)
    let status = CCSymmetricKeyUnwrap(CCWrappingAlgorithm(kCCWRAPAES), CCrfc3394_iv, CCrfc3394_ivLen, kek, kek.count, wrappedKey, wrappedKey.count, &unwrappedKey, &unwrappedKeyLen)
    if status == kCCSuccess {
        assert(unwrappedKeyLen == kCCKeySizeAES256)
        return unwrappedKey
    } else {
        return []
    }
}

func checkVaultVersion(versionMac: String, version: Int, macKey: [UInt8]) -> Bool {
    guard let storedVersionMac = Data(base64Encoded: versionMac), storedVersionMac.count == CC_SHA256_DIGEST_LENGTH else {
        return false
    }
    var calculatedVersionMac = [UInt8](repeating: 0x00, count: Int(CC_SHA256_DIGEST_LENGTH))
    guard let version32 = UInt32(exactly: version) else { return false }
    let versionBytes = withUnsafeBytes(of: version32.bigEndian, Array.init)
    CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256), macKey, macKey.count, versionBytes, versionBytes.count, &calculatedVersionMac)
    var diff: UInt8 = 0x00
    for i in 0 ..< calculatedVersionMac.count {
        diff |= calculatedVersionMac[i] ^ storedVersionMac[i]
    }
    return diff == 0x00
}

public extension FixedWidthInteger {
    func byteArray() -> [UInt8] {
        return withUnsafeBytes(of: self, { [UInt8]($0) })
    }
}
