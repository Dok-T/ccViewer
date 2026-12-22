import Foundation

// The ciphers of the app against data made by other programs:
// - rclone v1.60.1 (crypt, password "test password", password2 "test salt")
// - gocryptfs 2.4.0
// - Cryptomator names, keys and version MAC: python cryptography 50.0.1, after docs.cryptomator.org
// - the vectors of RFC 7914 (scrypt), RFC 5297 (AES-SIV) and RFC 3394 (key wrap)

private func check(_ condition: Bool, _ message: String = "", line: Int = #line) {
    if !condition {
        print("FAIL line \(line): \(message)")
        exit(1)
    }
}

private func hex(_ text: String) -> [UInt8] {
    let digits = text.compactMap { $0.hexDigitValue }
    return stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] * 16 + digits[$0 + 1]) }
}

private func hex(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02x", $0) }.joined()
}

private func pad16(_ text: String) -> Data {
    let bytes = [UInt8](text.utf8), count = 16 - bytes.count % 16
    return Data(bytes + [UInt8](repeating: UInt8(count), count: count))
}

private func base32hex(_ data: Data) -> String {
    var result = "", buffer = 0, bits = 0
    for byte in data {
        buffer = buffer << 8 | Int(byte)
        bits += 8
        while bits >= 5 {
            bits -= 5
            result += String(buffer >> bits & 31, radix: 32)
        }
        buffer &= (1 << bits) - 1
    }
    return bits > 0 ? result + String(buffer << (5 - bits) & 31, radix: 32) : result
}

private func base64url(_ text: String) -> Data {
    let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    return Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4)) ?? Data()
}

@main struct CryptoFormatTests {
    static let fixtures = CommandLine.arguments[1]
    
    static func main() {
        scrypt()
        rclone()
        rcloneObfuscation()
        gocryptfs()
        cryptomator()
        print("CryptoFormatTests: ok")
    }
    
    static func scrypt() {
        let empty = SCrypt.ComputeDerivedKey(key: [], salt: [], cost: 16, blockSize: 1, derivedKeyLength: 64)
        check(hex(empty) == "77d6576238657b203b19ca42c18a0497f16b4844e3074ae8dfdffa3fede21442fcd0069ded0948f8326a753a0fc81f17e8d3e0fb2e0d3628cf35e20c38d18906", hex(empty))
        let sodium = SCrypt.ComputeDerivedKey(key: [UInt8]("pleaseletmein".utf8), salt: [UInt8]("SodiumChloride".utf8), cost: 16384, blockSize: 8, derivedKeyLength: 64)
        check(hex(sodium) == "7023bdcb3afd7348461c06cd81fd38ebfda8fbba904f8e3ea9b543f6545da1f2d5432955613f0fcf62d49705242a9af9e61e85dc0d651e40dfcf017b45575887", hex(sodium))
        // a vault file of a server must not make the app take gigabytes, or crash it
        check(!SCrypt.isValid(cost: 1 << 30, blockSize: 8, derivedKeyLength: 32), "cost")
        check(!SCrypt.isValid(cost: 1000, blockSize: 8, derivedKeyLength: 32), "cost that is no power of 2")
        check(!SCrypt.isValid(cost: 16384, blockSize: 0, derivedKeyLength: 32), "block size")
        check(SCrypt.ComputeDerivedKey(key: [1], salt: [1], cost: -1, blockSize: 8, derivedKeyLength: 32).isEmpty, "negative cost")
    }
    
    static func rclone() {
        let key = SCrypt.ComputeDerivedKey(key: [UInt8]("test password".utf8), salt: [UInt8]("test salt".utf8), cost: 16384, blockSize: 8, derivedKeyLength: 80)
        check(hex(key) == "4bec341bc36c20207eda27ad5b7e77744664acf1086e1f641537fb1fef8078094ef04f3f736a4c55d2d436d9a5e04ccdf4491c758a7b7c9a2f09a6d79db94a0255d89d553dc9ba17e9a81adcc2a9d9eb", "keys")
        let dataKey = Array(key[0..<32])
        let names = AES_EME(key: Array(key[32..<64]), IV: Array(key[64..<80]))
        for (plain, cipher) in [
            ("size20.bin", "l2q54pvpq82fofqqra6lbhffn0"),
            ("dir é", "7v1240e4dhuleutm7prvnkfa50"),
            (String(repeating: "a long name ", count: 9) + "é.txt", "mv89jl1qek1v5hokac9lrrtjgkq6iscbvq4lvb7e765f4j4o5sn3d7vjvk5grbp17g6u0iibqnvkccnt8tf4no9tk9l7d21sia6q58k5k3f7da6jt23mlcvvurvcmhns25vfbk5lb8jimj3ll4gmlklkjgmem9j54i9hatol76jdma2fa4hj75eqf64cm15fkm64r6v84vksa"),
        ] {
            let encoded = names.encode(input: pad16(plain))
            check(encoded.map(base32hex) == cipher, plain)
            check(encoded.flatMap(names.decode(input:)) == pad16(plain), "\(plain) back")
        }
        check(names.decode(input: Data(count: 17)) == nil, "name of a wrong size")
        
        // 20 bytes: a short last block, which crashed the app once
        for size in [0, 1, 20, 65556] {
            let bytes = (0..<size).map { (i: Int) -> UInt8 in
                UInt8(truncatingIfNeeded: i * 7 + i / 256)
            }
            let expected = Data(bytes)
            guard let file = try? Data(contentsOf: URL(fileURLWithPath: "\(fixtures)/rclone/size\(size).bin")) else {
                check(false, "no fixture for \(size)")
                return
            }
            check(file.prefix(8) == Data("RCLONE\0\0".utf8), "magic")
            var nonce = [UInt8](file[8..<32])
            var plain = Data()
            for start in stride(from: 32, to: file.count, by: 65552) {
                let box = file[start..<min(start + 65552, file.count)]
                guard let block = Secretbox.open(box: box, nonce: nonce, key: dataKey) else {
                    check(false, "size \(size): block at \(start)")
                    return
                }
                check(Secretbox.seal(message: block, nonce: nonce, key: dataKey) == box, "size \(size): sealed again")
                var changed = box
                changed[changed.endIndex - 1] ^= 1
                check(Secretbox.open(box: changed, nonce: nonce, key: dataKey) == nil, "size \(size): changed byte")
                plain.append(block)
                nonce[0] &+= 1
                check(nonce[0] != 0, "a fixture whose nonce carries needs a longer counter here")
            }
            check(plain == expected, "size \(size): content")
        }
        for size in 0..<16 {
            check(Secretbox.open(box: Data(count: size), nonce: [UInt8](repeating: 0, count: 24), key: dataKey) == nil, "block of \(size) bytes")
        }
    }
    
    /// filename_encryption = obfuscate. Compared by scalars: == takes "\u{e9}" and "e\u{301}" for the same.
    static func rcloneObfuscation() {
        let key = SCrypt.ComputeDerivedKey(key: [UInt8]("test password \u{e9}".utf8), salt: [UInt8]("salt".utf8), cost: 16384, blockSize: 8, derivedKeyLength: 80)
        let nameKey = Array(key[32..<64])
        for (plain, cipher) in [
            ("photo1.jpg", "202.zryDy3.tzq"),
            ("\u{e9}t\u{e9} \u{e0} No\u{eb}l.txt", "8.\u{d0}J\u{d0} \u{c7} dE\u{d2}B.JNJ"),
            ("\u{ff} \u{fe} \u{c0}.txt", "139.\u{ab} \u{aa} \u{cc}.PTP"),
            ("wow!!.txt", "45.zrz!!!!.wAw"),
            ("\u{65e5}\u{672c}\u{8a9e}\u{30d5}\u{30a1}\u{30a4}\u{30eb}.mp4", "243.\u{65ef}\u{6736}\u{8aa8}\u{30df}\u{30ab}\u{30ae}\u{30f5}.nq1"),
            ("e\u{301}te\u{301}.txt", "206.s\u{365}Hs\u{365}.HLH"),
            ("\u{1f469}\u{200d}\u{1f469}\u{200d}\u{1f467} famille.png", "192.\u{1f4bf}\u{2063}\u{1f4bf}\u{2063}\u{1f4bd} EzLHKKD.OMF"),
            ("Stra\u{df}e 99.doc", "212.mNLu\u{d4}y 22.xIw"),
            (" space~{}.x", "72. xufhj~{}.C"),
            ("\u{fb03}\u{ffff}.t", "164.\u{fb3d}\u{ff39}.P"),
            ("\u{a0}a\u{ff}", "0.\u{df}i\u{de}"),
            ("A\u{d}\u{a}B", "154.M\u{d}\u{a}N"),
            ("\u{1d4b3} z", "77.\u{1d415} J"),
        ] {
            let encoded = RcloneObfuscation.encrypt(plain, nameKey: nameKey)
            check(Array(encoded.unicodeScalars) == Array(cipher.unicodeScalars), "\(plain): \(encoded)")
            let decoded = RcloneObfuscation.decrypt(cipher, nameKey: nameKey)
            check(decoded.map { Array($0.unicodeScalars) } == Array(plain.unicodeScalars), "\(plain) back")
        }
        check(RcloneObfuscation.decrypt("!.\u{e9}", nameKey: nameKey) == "\u{e9}", "not rotated")
        // names that rclone did not make: a number out of range crashed the app
        for name in ["photo.jpg", "-300.txt", "300.txt", "9223372036854775807.txt", "no dot", ".hidden"] {
            check(RcloneObfuscation.decrypt(name, nameKey: nameKey) == nil, name)
        }
    }

    static func gocryptfs() {
        // HKDF-SHA256 without salt: the name key from the master key
        let masterKey = hex("e1db5b47c4d8f5f0baa87c1e50109cf7d8df894f2ac67bc75ef63b77434f676f")
        let extracted = HMACSign(masterKey, key: [UInt8](repeating: 0, count: 32), alg: "HS256")
        let names = AES_EME(key: HMACSign([UInt8]("EME filename encryption".utf8) + [1], key: extracted, alg: "HS256"))
        let dirIV = hex("be72fd75c1c7a3badc3348bf2cadf2b9")
        let long = String(repeating: "nom très long ", count: 14) + ".txt"
        for (cipher, plain) in [
            ("84t0gpyocHudYzHsmru56w", "dir é"),
            ("B2cocqf6WCoZ9ett5_fC_w", "size20.bin"),
            ("ybJjIoCn6BqpLNzwRuvK0g", "size65556.bin"),
            ("Pdi1VMEwoaLAKauMZmaK_GSaaWt8co3e3lvn8AfxAoaVO20jQceSQA69ni37Fx7mAbS1J0FUv27UGsDxaPmGpe3RvAmre6dbkzBamzY-i1MJ2M7IvcBAJzdYaXadzRe7wbT0tA1NbrIR_7ZzuuIbyX49vhRauT9OYAh181fJCRQwA8pXRgIaj6N_ZJm-0NXhgvDsME_2Sa2I0hPKu0TryQhG6cMmgAYCD9Aiec__NaZxw-LSG_p17sOPO6u-6Z-C3q72foVCasF8x63mg9Q5yjqCLqHwxI3b5fX8xkBzDHU", long),
        ] {
            check(names.decode(input: base64url(cipher), tweek: dirIV) == pad16(plain), plain)
            check(names.encode(input: pad16(plain), tweek: dirIV) == base64url(cipher), "\(plain) back")
        }
    }
    
    static func cryptomator() {
        // RFC 5297 A.1
        let sealed = try? AesSiv.encrypt(aesKey: hex("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff"), macKey: hex("fffefdfcfbfaf9f8f7f6f5f4f3f2f1f0"), plaintext: hex("112233445566778899aabbccddee"), ad: hex("101112131415161718191a1b1c1d1e1f2021222324252627"))
        check(sealed == hex("85632d07c6e8f37f950acd320a2ecc9340c02b9690c4dc04daef7f6afe5c"), "RFC 5297")
        
        let aesKey = [UInt8](0..<32), macKey = [UInt8](32..<64)
        let dirId = "0b5b7f4e-7e6e-4f5a-9d6c-5f3b2f1f8c11"
        for (plain, dir, cipher) in [
            ("photo é.jpg", "", "x0Cn-HZyj-y6Vfj2MPKY49N3VyOIvajc_O_mSQ=="),
            ("x", dirId, "MCwvpdNc8OSeWmApoCs31yk="),
            (String(repeating: "nom très long ", count: 14) + ".txt", dirId, "48bxDYKYXeXrNPuXLe72maGTUdcP9RbxG8kPg_BMGf5yzQa0qm4_nSUotiIEe2Wj5Vd5-diBeXmqJGSekn33diKTMwiQjiwPo1Uo_GPrNRs8cQgt8elaIaijq42qO4v10I_RQthC48ecND7GDcyOeMF6_cxnCM5z3fb4Itq9qTUlqUVleQ1GrCgASUz4Fd6DwW8UD9BA5zrYMsMTq938LJ-pSUgC8GnpzgujDsKCDWh-K3GOPR5EKqOnbp2RWz4C3MXem4nLAW0lJVTA8z5RiLU9C6nuN5HZH88LMxqc5pcxz02vYWs="),
        ] {
            let bytes = [UInt8](base64url(cipher)), ad = [UInt8](dir.utf8)
            check((try? AesSiv.encrypt(aesKey: aesKey, macKey: macKey, plaintext: [UInt8](plain.utf8), ad: ad)) == bytes, plain)
            check((try? AesSiv.decrypt(aesKey: aesKey, macKey: macKey, ciphertext: bytes, ad: ad)) == [UInt8](plain.utf8), "\(plain) back")
            check((try? AesSiv.decrypt(aesKey: aesKey, macKey: macKey, ciphertext: bytes, ad: ad + [0])) == nil, "\(plain) of another folder")
        }
        check((try? AesSiv.decrypt(aesKey: aesKey, macKey: macKey, ciphertext: [1, 2, 3])) == nil, "short name")
        // the folder of the root: SHA-1 of the encrypted empty id, in Base32
        check(BASE32.base32encode(input: Data(hex("637bbb8a07ec4b04bd40289961988b81defb6b10"))) == "MN53XCQH5RFQJPKAFCMWDGELQHPPW2YQ", "base32")
        
        // RFC 3394 4.6
        let kek = hex("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f")
        let raw = hex("00112233445566778899aabbccddeeff000102030405060708090a0b0c0d0e0f")
        let wrapped = hex("28c9f404c4b810f4cbccb35cfb87f8263f5786e2d80ed326cbc7f0e71a99f43bfb988b9b7a02dd21")
        check(wrapKey(raw, kek: kek) == wrapped, "wrap")
        check(unwrapKey(wrapped, kek: kek) == raw, "unwrap")
        check(unwrapKey(wrapped, kek: raw).isEmpty, "wrong password")
        
        let versionMac = "te38NaywQwzDL8JpI/7fH4rBjoqfEz4JpdlYujCZlz8="
        check(checkVaultVersion(versionMac: versionMac, version: 999, macKey: macKey), "version")
        check(!checkVaultVersion(versionMac: versionMac, version: 8, macKey: macKey), "changed version")
        check(!checkVaultVersion(versionMac: versionMac, version: -1, macKey: macKey), "negative version")
    }
}
