//
//  RcloneCrypto.swift
//  RemoteCloud
//
//  The ciphers of rclone: EME for names, XSalsa20-Poly1305 for contents, scrypt for the keys.
//  tests/run-crypto-formats.sh compiles this file on Linux: it may only import Foundation and CommonCrypto.
//

import Foundation
import CommonCrypto

class AES_EME {
    let key: [UInt8]
    let globalTweek: [UInt8]
    
    init(key: [UInt8], IV: [UInt8]) {
        self.key = key
        self.globalTweek = IV
    }

    init(key: [UInt8]) {
        self.key = key
        self.globalTweek = []
    }

    func encode(input: Data) -> Data? {
        return ([UInt8](input)).withUnsafeBufferPointer { inBuf in
            return transform(input: inBuf, tweek: globalTweek, decode: false)
        }
    }

    func encode(input: Data, tweek: [UInt8]) -> Data? {
        return ([UInt8](input)).withUnsafeBufferPointer { inBuf in
            return transform(input: inBuf, tweek: tweek, decode: false)
        }
    }

    func decode(input: Data) -> Data? {
        return ([UInt8](input)).withUnsafeBufferPointer { inBuf in
            return transform(input: inBuf, tweek: globalTweek, decode: true)
        }
    }

    func decode(input: Data, tweek: [UInt8]) -> Data? {
        return ([UInt8](input)).withUnsafeBufferPointer { inBuf in
            return transform(input: inBuf, tweek: tweek, decode: true)
        }
    }
    
    func transform(input: UnsafeBufferPointer<UInt8>, tweek: [UInt8], decode: Bool) -> Data? {
        let op = (decode) ? CCOperation(kCCDecrypt) : CCOperation(kCCEncrypt)
        
        guard tweek.count == 16 else {
            return nil
        }
        guard input.count % 16 == 0 else {
            return nil
        }
        let m = input.count / 16
        guard m > 0 && m <= 16 * 8 else {
            return nil
        }
        
        var C = [UInt8](repeating: 0, count: input.count)
        guard let LTable = TabulateL(m: m) else {
            return nil
        }
        
        let PPj = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 16)
        defer {
            PPj.deallocate()
        }
        C.withUnsafeMutableBufferPointer { (Cbytes: inout UnsafeMutableBufferPointer<UInt8>)->Void in
            tweek.withUnsafeBufferPointer { (T: UnsafeBufferPointer<UInt8>)->Void in
                key.withUnsafeBufferPointer { (keyBytes: UnsafeBufferPointer<UInt8>)->Void in
                    for j in 0..<m {
                        let Pj = UnsafeBufferPointer<UInt8>(rebasing: input[j*16..<(j+1)*16])
                        /* PPj = 2**(j-1)*L xor Pj */
                        LTable[j].withUnsafeBufferPointer {
                            XorBlocks(output: PPj, in1: Pj, in2: $0)
                        }
                        
                        /* PPPj = AESenc(K; PPj) */
                        var status: CCCryptorStatus = CCCryptorStatus(kCCSuccess)
                        var outLength = Int(0)
                        status = CCCrypt(op,
                                         CCAlgorithm(kCCAlgorithmAES),
                                         CCOptions(kCCOptionECBMode),
                                         keyBytes.baseAddress,
                                         key.count,
                                         nil,
                                         PPj.baseAddress,
                                         PPj.count,
                                         Cbytes.baseAddress! + j*16,
                                         16,
                                         &outLength)
                        
                        guard status == kCCSuccess else {
                            return
                        }
                    }
                    /* MP =(xorSum PPPj) xor T */
                    let MPt = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 16)
                    defer {
                        MPt.deallocate()
                    }
                    XorBlocks(output: MPt, in1: UnsafeBufferPointer<UInt8>(rebasing: Cbytes[0..<16]), in2: T)
                    for j in 1..<m {
                        XorBlocks(inout1: MPt, in2: UnsafeBufferPointer<UInt8>(rebasing: Cbytes[j*16..<(j+1)*16]))
                    }
                    let MP = UnsafeBufferPointer<UInt8>(MPt)
                    
                    /* MC = AESenc(K; MP) */
                    var status: CCCryptorStatus = CCCryptorStatus(kCCSuccess)
                    var outLength = Int(0)
                    let mcBytes = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 16)
                    defer {
                        mcBytes.deallocate()
                    }
                    status = CCCrypt(op,
                                     CCAlgorithm(kCCAlgorithmAES),
                                     CCOptions(kCCOptionECBMode),
                                     keyBytes.baseAddress,
                                     key.count,
                                     nil,
                                     MP.baseAddress,
                                     MP.count,
                                     mcBytes.baseAddress,
                                     mcBytes.count,
                                     &outLength)
                    guard status == kCCSuccess else {
                        print(status)
                        return
                    }
                    let MC = UnsafeBufferPointer<UInt8>(mcBytes)
                    
                    /* M = MP xor MC */
                    let M = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 16)
                    defer {
                        M.deallocate()
                    }
                    XorBlocks(output: M, in1: MP, in2: MC)
                    for j in 1..<m {
                        MultByTwo(inout1: M)
                        /* CCCj = 2**(j-1)*M xor PPPj */
                        XorBlocks(inout1: UnsafeMutableBufferPointer<UInt8>(rebasing: Cbytes[j*16..<(j+1)*16]), in2: UnsafeBufferPointer<UInt8>(M))
                    }
                    
                    /* CCC1 = (xorSum CCCj) xor T xor MC */
                    let CCC1 = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 16)
                    defer {
                        CCC1.deallocate()
                    }
                    XorBlocks(output: CCC1, in1: MC, in2: T)
                    for j in 1..<m {
                        XorBlocks(inout1: CCC1, in2: UnsafeBufferPointer<UInt8>(rebasing: Cbytes[j*16..<(j+1)*16]))
                    }
                    for i in 0..<16 {
                        Cbytes[i] = CCC1[i]
                    }
                    
                    for j in 0..<m {
                        var status: CCCryptorStatus = CCCryptorStatus(kCCSuccess)
                        var outLength = Int(0)
                        var outBytes = [UInt8](repeating: 0, count: 16)
                        status = CCCrypt(op,
                                         CCAlgorithm(kCCAlgorithmAES),
                                         CCOptions(kCCOptionECBMode),
                                         keyBytes.baseAddress,
                                         key.count,
                                         nil,
                                         Cbytes.baseAddress! + j*16,
                                         16,
                                         &outBytes,
                                         outBytes.count,
                                         &outLength)
                        guard status == kCCSuccess else {
                            print(status)
                            return
                        }
                        outBytes.withUnsafeBufferPointer { outBuf in
                            LTable[j].withUnsafeBufferPointer { Lt in
                                XorBlocks(output: UnsafeMutableBufferPointer<UInt8>(rebasing: Cbytes[j*16..<(j+1)*16]), in1: outBuf, in2: Lt)
                            }
                        }
                    }
                }
            }
        }
        return Data(C)
    }
    
    func XorBlocks(output: UnsafeMutableBufferPointer<UInt8>, in1: UnsafeBufferPointer<UInt8>, in2: UnsafeBufferPointer<UInt8>) {
        guard in1.count == in2.count else {
            return
        }
        for i in 0..<in1.count {
            output[i] = in1[i] ^ in2[i]
        }
    }

    func XorBlocks(inout1: UnsafeMutableBufferPointer<UInt8>, in2: UnsafeBufferPointer<UInt8>) {
        guard inout1.count == in2.count else {
            return
        }
        for i in 0..<inout1.count {
            inout1[i] ^= in2[i]
        }
    }

    func MultByTwo(output: UnsafeMutableBufferPointer<UInt8>, input: UnsafeBufferPointer<UInt8>) {
        guard input.count == 16, output.count == 16 else {
            return
        }
        
        output[0] = 2 &* input[0]
        if (input[15] >= 128)
        {
            output[0] = output[0] ^ 135
        }
        for j in 1..<16 {
            output[j] = 2 &* input[j]
            if (input[j - 1] >= 128)
            {
                output[j] += 1;
            }
        }
    }

    func MultByTwo(inout1: UnsafeMutableBufferPointer<UInt8>) {
        guard inout1.count == 16 else {
            return
        }
        var tmpout = [UInt8](repeating: 0, count: 16)
        tmpout.withUnsafeMutableBufferPointer { output in
            output[0] = 2 &* inout1[0]
            if (inout1[15] >= 128)
            {
                output[0] = output[0] ^ 135
            }
            for j in 1..<16 {
                output[j] = 2 &* inout1[j]
                if (inout1[j - 1] >= 128)
                {
                    output[j] += 1;
                }
            }
            for j in 0..<16 {
                inout1[j] = output[j]
            }
        }
    }

    // tabulateL - calculate L_i for messages up to a length of m cipher blocks
    func TabulateL(m: Int) -> [[UInt8]]? {
        
        /* set L0 = 2*AESenc(K; 0) */
        let eZero = [UInt8](repeating: 0, count: 16)
        
        var outLength = Int(0)
        var outBytes = [UInt8](repeating: 0, count: eZero.count)
        var status: CCCryptorStatus = CCCryptorStatus(kCCSuccess)
        key.withUnsafeBytes { keyBytes in
            status = CCCrypt(CCOperation(kCCEncrypt),
                             CCAlgorithm(kCCAlgorithmAES),
                             CCOptions(kCCOptionECBMode),
                             keyBytes.baseAddress,
                             key.count,
                             nil,
                             eZero,
                             eZero.count,
                             &outBytes,
                             outBytes.count,
                             &outLength)
        }
        guard status == kCCSuccess else {
            return nil
        }
        var ret: [[UInt8]] = (0..<m).map { _ in [UInt8](repeating: 0, count: outLength) }
        var Li = Array(outBytes[0..<outLength])
        Li.withUnsafeMutableBufferPointer { LiBuf in
            for i in 0..<m {
                ret[i].withUnsafeMutableBufferPointer {
                    MultByTwo(output: $0, input: UnsafeBufferPointer(LiBuf))
                }
                for j in 0..<16 {
                    LiBuf[j] = ret[i][j]
                }
            }
        }
        return ret
    }
}

class Poly1305 {
    static let TagSize = 16
    
    class func poly1305(tag: inout [UInt8], msg: [UInt8], key: [UInt8]) {
        poly1305(tag: &tag[0..<tag.count], msg: msg[0..<msg.count], key: key)
    }
    
    class func poly1305(tag: inout ArraySlice<UInt8>, msg: ArraySlice<UInt8>, key: [UInt8]) {
        let len = msg.endIndex - msg.startIndex
        var h0, h1, h2, h3, h4: UInt32
        var r0, r1, r2, r3, r4: UInt64
        h0 = 0
        h1 = 0
        h2 = 0
        h3 = 0
        h4 = 0
        r0 = 0
        r1 = 0
        r2 = 0
        r3 = 0
        r4 = 0

        key.withUnsafeBytes { kp in
            r0 = UInt64(kp.loadUnaligned(fromByteOffset: 0, as: UInt32.self) & 0x3ffffff)
            r1 = UInt64((kp.loadUnaligned(fromByteOffset: 3, as: UInt32.self) >> 2) & 0x3ffff03)
            r2 = UInt64((kp.loadUnaligned(fromByteOffset: 6, as: UInt32.self) >> 4) & 0x3ffc0ff)
            r3 = UInt64((kp.loadUnaligned(fromByteOffset: 9, as: UInt32.self) >> 6) & 0x3f03fff)
            r4 = UInt64((kp.loadUnaligned(fromByteOffset: 12, as: UInt32.self) >> 8) & 0x00fffff)
        }
        
        let R1 = r1 * 5
        let R2 = r2 * 5
        let R3 = r3 * 5
        let R4 = r4 * 5
        
        var offset = 0
        while len - offset >= TagSize {
            // h += msg
            msg.withUnsafeBytes { mp in
                h0 += mp.loadUnaligned(fromByteOffset: offset, as: UInt32.self) & 0x3ffffff
                h1 += (mp.loadUnaligned(fromByteOffset: offset + 3, as: UInt32.self) >> 2) & 0x3ffffff
                h2 += (mp.loadUnaligned(fromByteOffset: offset + 6, as: UInt32.self) >> 4) & 0x3ffffff
                h3 += (mp.loadUnaligned(fromByteOffset: offset + 9, as: UInt32.self) >> 6) & 0x3ffffff
                h4 += (mp.loadUnaligned(fromByteOffset: offset + 12, as: UInt32.self) >> 8) | (1 << 24)
            }

            // h *= r
            let d0 = ((UInt64)(h0) * r0) + ((UInt64)(h1) * R4) + ((UInt64)(h2) * R3) + ((UInt64)(h3) * R2) + ((UInt64)(h4) * R1)
            let d1 = (d0 >> 26) + ((UInt64)(h0) * r1) + ((UInt64)(h1) * r0) + ((UInt64)(h2) * R4) + ((UInt64)(h3) * R3) + ((UInt64)(h4) * R2)
            let d2 = (d1 >> 26) + ((UInt64)(h0) * r2) + ((UInt64)(h1) * r1) + ((UInt64)(h2) * r0) + ((UInt64)(h3) * R4) + ((UInt64)(h4) * R3)
            let d3 = (d2 >> 26) + ((UInt64)(h0) * r3) + ((UInt64)(h1) * r2) + ((UInt64)(h2) * r1) + ((UInt64)(h3) * r0) + ((UInt64)(h4) * R4)
            let d4 = (d3 >> 26) + ((UInt64)(h0) * r4) + ((UInt64)(h1) * r3) + ((UInt64)(h2) * r2) + ((UInt64)(h3) * r1) + ((UInt64)(h4) * r0)
            
            // h %= p
            h0 = (UInt32)(d0 & 0x3ffffff)
            h1 = (UInt32)(d1 & 0x3ffffff)
            h2 = (UInt32)(d2 & 0x3ffffff)
            h3 = (UInt32)(d3 & 0x3ffffff)
            h4 = (UInt32)(d4 & 0x3ffffff)
            
            h0 += (UInt32)(d4 >> 26) * 5
            h1 += h0 >> 26
            h0 = h0 & 0x3ffffff
            
            offset += TagSize
        }
        if len - offset > 0 {
            var block = [UInt8](repeating: 0, count: TagSize)
            block.replaceSubrange(0..<(len-offset), with: msg[msg.startIndex+offset..<msg.endIndex])
            block[len-offset] = 0x01
            
            // h += msg
            block.withUnsafeBytes { u in
                h0 += u.loadUnaligned(fromByteOffset: 0, as: UInt32.self) & 0x3ffffff
                h1 += (u.loadUnaligned(fromByteOffset: 3, as: UInt32.self) >> 2) & 0x3ffffff
                h2 += (u.loadUnaligned(fromByteOffset: 6, as: UInt32.self) >> 4) & 0x3ffffff
                h3 += (u.loadUnaligned(fromByteOffset: 9, as: UInt32.self) >> 6) & 0x3ffffff
                h4 += (u.loadUnaligned(fromByteOffset: 12, as: UInt32.self) >> 8)
            }

            // h *= r
            let d0 = ((UInt64)(h0) * r0) + ((UInt64)(h1) * R4) + ((UInt64)(h2) * R3) + ((UInt64)(h3) * R2) + ((UInt64)(h4) * R1)
            let d1 = (d0 >> 26) + ((UInt64)(h0) * r1) + ((UInt64)(h1) * r0) + ((UInt64)(h2) * R4) + ((UInt64)(h3) * R3) + ((UInt64)(h4) * R2)
            let d2 = (d1 >> 26) + ((UInt64)(h0) * r2) + ((UInt64)(h1) * r1) + ((UInt64)(h2) * r0) + ((UInt64)(h3) * R4) + ((UInt64)(h4) * R3)
            let d3 = (d2 >> 26) + ((UInt64)(h0) * r3) + ((UInt64)(h1) * r2) + ((UInt64)(h2) * r1) + ((UInt64)(h3) * r0) + ((UInt64)(h4) * R4)
            let d4 = (d3 >> 26) + ((UInt64)(h0) * r4) + ((UInt64)(h1) * r3) + ((UInt64)(h2) * r2) + ((UInt64)(h3) * r1) + ((UInt64)(h4) * r0)
            
            // h %= p
            h0 = (UInt32)(d0 & 0x3ffffff)
            h1 = (UInt32)(d1 & 0x3ffffff)
            h2 = (UInt32)(d2 & 0x3ffffff)
            h3 = (UInt32)(d3 & 0x3ffffff)
            h4 = (UInt32)(d4 & 0x3ffffff)
            
            h0 += (UInt32)(d4 >> 26) * 5
            h1 += h0 >> 26
            h0 = h0 & 0x3ffffff
        }
        
        // h %= p reduction
        h2 += h1 >> 26
        h1 &= 0x3ffffff
        h3 += h2 >> 26
        h2 &= 0x3ffffff
        h4 += h3 >> 26
        h3 &= 0x3ffffff
        h0 += 5 * (h4 >> 26)
        h4 &= 0x3ffffff
        h1 += h0 >> 26
        h0 &= 0x3ffffff
        
        // h - p
        var t0 = h0 &+ 5
        var t1 = h1 &+ (t0 >> 26)
        var t2 = h2 &+ (t1 >> 26)
        var t3 = h3 &+ (t2 >> 26)
        let t4 = h4 &+ (t3 >> 26) &- (1 << 26)
        t0 &= 0x3ffffff
        t1 &= 0x3ffffff
        t2 &= 0x3ffffff
        t3 &= 0x3ffffff

        // select h if h < p else h - p
        let t_mask = (t4 >> 31) - 1
        let h_mask = ~t_mask
        h0 = (h0 & h_mask) | (t0 & t_mask)
        h1 = (h1 & h_mask) | (t1 & t_mask)
        h2 = (h2 & h_mask) | (t2 & t_mask)
        h3 = (h3 & h_mask) | (t3 & t_mask)
        h4 = (h4 & h_mask) | (t4 & t_mask)

        // h %= 2^128
        h0 |= h1 << 26
        h1 = ((h1 >> 6) | (h2 << 20))
        h2 = ((h2 >> 12) | (h3 << 14))
        h3 = ((h3 >> 18) | (h4 << 8))

        // s: the s part of the key
        // tag = (h + s) % (2^128)
        key.withUnsafeBytes { kp in
            var t = UInt64(h0) + UInt64(kp.loadUnaligned(fromByteOffset: 16, as: UInt32.self))
            h0 = UInt32(t & 0xffffffff)
            
            t = UInt64(h1) + UInt64(kp.loadUnaligned(fromByteOffset: 20, as: UInt32.self)) + (t >> 32)
            h1 = UInt32(t & 0xffffffff)
            
            t = UInt64(h2) + UInt64(kp.loadUnaligned(fromByteOffset: 24, as: UInt32.self)) + (t >> 32)
            h2 = UInt32(t & 0xffffffff)
            
            t = UInt64(h3) + UInt64(kp.loadUnaligned(fromByteOffset: 28, as: UInt32.self)) + (t >> 32)
            h3 = UInt32(t & 0xffffffff)
        }
        
        tag.withUnsafeMutableBytes { tp in
            tp.storeBytes(of: h0, toByteOffset: 0, as: UInt32.self)
            tp.storeBytes(of: h1, toByteOffset: 4, as: UInt32.self)
            tp.storeBytes(of: h2, toByteOffset: 8, as: UInt32.self)
            tp.storeBytes(of: h3, toByteOffset: 12, as: UInt32.self)
        }
    }
    
    class func Verify(mac: [UInt8], msg: [UInt8], key: [UInt8]) -> Bool {
        guard key.count == 32 else {
            return false
        }
        guard mac.count == TagSize else {
            return false
        }
        var tag = [UInt8](repeating: 0, count: TagSize)
        poly1305(tag: &tag, msg: msg, key: key)
        return tag.elementsEqual(mac)
    }
}

class Secretbox {
    static let Sigma = [UInt8]("expand 32-byte k".data(using: .ascii)!)
    static let Overhead = 16
    
    class func HSalsa20(input: [UInt8], k: [UInt8], c: [UInt8]) -> [UInt8]? {
        let round = 20
        guard input.count == 16 else {
            return nil
        }
        guard k.count == 32 else {
            return nil
        }
        guard c.count == 16 else {
            return nil
        }

        var x0: UInt32 = 0
        var x1: UInt32 = 0
        var x2: UInt32 = 0
        var x3: UInt32 = 0
        var x4: UInt32 = 0
        var x5: UInt32 = 0
        var x6: UInt32 = 0
        var x7: UInt32 = 0
        var x8: UInt32 = 0
        var x9: UInt32 = 0
        var x10: UInt32 = 0
        var x11: UInt32 = 0
        var x12: UInt32 = 0
        var x13: UInt32 = 0
        var x14: UInt32 = 0
        var x15: UInt32 = 0
        input.withUnsafeBytes { inputBytes in
            k.withUnsafeBytes { kBytes in
                c.withUnsafeBytes { cBytes in
                    x0 = cBytes.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
                    x1 = kBytes.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
                    x2 = kBytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
                    x3 = kBytes.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
                    x4 = kBytes.loadUnaligned(fromByteOffset: 12, as: UInt32.self)
                    x5 = cBytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
                    x6 = inputBytes.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
                    x7 = inputBytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
                    x8 = inputBytes.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
                    x9 = inputBytes.loadUnaligned(fromByteOffset: 12, as: UInt32.self)
                    x10 = cBytes.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
                    x11 = kBytes.loadUnaligned(fromByteOffset: 16, as: UInt32.self)
                    x12 = kBytes.loadUnaligned(fromByteOffset: 20, as: UInt32.self)
                    x13 = kBytes.loadUnaligned(fromByteOffset: 24, as: UInt32.self)
                    x14 = kBytes.loadUnaligned(fromByteOffset: 28, as: UInt32.self)
                    x15 = cBytes.loadUnaligned(fromByteOffset: 12, as: UInt32.self)
                }
            }
        }

        for _ in stride(from: 0, to: round, by: 2) {
            var u: UInt32
            u = x0 &+ x12
            x4 ^= u << 7 | u >> (32 - 7)
            u = x4 &+ x0
            x8 ^= u << 9 | u >> (32 - 9)
            u = x8 &+ x4
            x12 ^= u << 13 | u >> (32 - 13)
            u = x12 &+ x8
            x0 ^= u << 18 | u >> (32 - 18)
            
            u = x5 &+ x1
            x9 ^= u << 7 | u >> (32 - 7)
            u = x9 &+ x5
            x13 ^= u << 9 | u >> (32 - 9)
            u = x13 &+ x9
            x1 ^= u << 13 | u >> (32 - 13)
            u = x1 &+ x13
            x5 ^= u << 18 | u >> (32 - 18)
            
            u = x10 &+ x6
            x14 ^= u << 7 | u >> (32 - 7)
            u = x14 &+ x10
            x2 ^= u << 9 | u >> (32 - 9)
            u = x2 &+ x14
            x6 ^= u << 13 | u >> (32 - 13)
            u = x6 &+ x2
            x10 ^= u << 18 | u >> (32 - 18)
            
            u = x15 &+ x11
            x3 ^= u << 7 | u >> (32 - 7)
            u = x3 &+ x15
            x7 ^= u << 9 | u >> (32 - 9)
            u = x7 &+ x3
            x11 ^= u << 13 | u >> (32 - 13)
            u = x11 &+ x7
            x15 ^= u << 18 | u >> (32 - 18)
            
            u = x0 &+ x3
            x1 ^= u << 7 | u >> (32 - 7)
            u = x1 &+ x0
            x2 ^= u << 9 | u >> (32 - 9)
            u = x2 &+ x1
            x3 ^= u << 13 | u >> (32 - 13)
            u = x3 &+ x2
            x0 ^= u << 18 | u >> (32 - 18)
            
            u = x5 &+ x4
            x6 ^= u << 7 | u >> (32 - 7)
            u = x6 &+ x5
            x7 ^= u << 9 | u >> (32 - 9)
            u = x7 &+ x6
            x4 ^= u << 13 | u >> (32 - 13)
            u = x4 &+ x7
            x5 ^= u << 18 | u >> (32 - 18)
            
            u = x10 &+ x9
            x11 ^= u << 7 | u >> (32 - 7)
            u = x11 &+ x10
            x8 ^= u << 9 | u >> (32 - 9)
            u = x8 &+ x11
            x9 ^= u << 13 | u >> (32 - 13)
            u = x9 &+ x8
            x10 ^= u << 18 | u >> (32 - 18)
            
            u = x15 &+ x14
            x12 ^= u << 7 | u >> (32 - 7)
            u = x12 &+ x15
            x13 ^= u << 9 | u >> (32 - 9)
            u = x13 &+ x12
            x14 ^= u << 13 | u >> (32 - 13)
            u = x14 &+ x13
            x15 ^= u << 18 | u >> (32 - 18)
        }

        var ret = [UInt8](repeating: 0, count: 32)
        ret.withUnsafeMutableBytes { retBytes in
            retBytes.storeBytes(of: x0, toByteOffset: 0, as: UInt32.self)
            retBytes.storeBytes(of: x5, toByteOffset: 4, as: UInt32.self)
            retBytes.storeBytes(of: x10, toByteOffset: 8, as: UInt32.self)
            retBytes.storeBytes(of: x15, toByteOffset: 12, as: UInt32.self)
            retBytes.storeBytes(of: x6, toByteOffset: 16, as: UInt32.self)
            retBytes.storeBytes(of: x7, toByteOffset: 20, as: UInt32.self)
            retBytes.storeBytes(of: x8, toByteOffset: 24, as: UInt32.self)
            retBytes.storeBytes(of: x9, toByteOffset: 28, as: UInt32.self)
        }
        return ret
    }
    
    class func SalsaCore(input: [UInt8], k: [UInt8], c: [UInt8]) -> [UInt8]? {
        let round = 20
        guard input.count == 16 else {
            return nil
        }
        guard k.count == 32 else {
            return nil
        }
        guard c.count == 16 else {
            return nil
        }
        
        var x0: UInt32 = 0
        var x1: UInt32 = 0
        var x2: UInt32 = 0
        var x3: UInt32 = 0
        var x4: UInt32 = 0
        var x5: UInt32 = 0
        var x6: UInt32 = 0
        var x7: UInt32 = 0
        var x8: UInt32 = 0
        var x9: UInt32 = 0
        var x10: UInt32 = 0
        var x11: UInt32 = 0
        var x12: UInt32 = 0
        var x13: UInt32 = 0
        var x14: UInt32 = 0
        var x15: UInt32 = 0
        input.withUnsafeBytes { inputBytes in
            k.withUnsafeBytes { kBytes in
                c.withUnsafeBytes { cBytes in
                    x0 = cBytes.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
                    x1 = kBytes.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
                    x2 = kBytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
                    x3 = kBytes.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
                    x4 = kBytes.loadUnaligned(fromByteOffset: 12, as: UInt32.self)
                    x5 = cBytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
                    x6 = inputBytes.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
                    x7 = inputBytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
                    x8 = inputBytes.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
                    x9 = inputBytes.loadUnaligned(fromByteOffset: 12, as: UInt32.self)
                    x10 = cBytes.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
                    x11 = kBytes.loadUnaligned(fromByteOffset: 16, as: UInt32.self)
                    x12 = kBytes.loadUnaligned(fromByteOffset: 20, as: UInt32.self)
                    x13 = kBytes.loadUnaligned(fromByteOffset: 24, as: UInt32.self)
                    x14 = kBytes.loadUnaligned(fromByteOffset: 28, as: UInt32.self)
                    x15 = cBytes.loadUnaligned(fromByteOffset: 12, as: UInt32.self)
                }
            }
        }
        let j0 = x0
        let j1 = x1
        let j2 = x2
        let j3 = x3
        let j4 = x4
        let j5 = x5
        let j6 = x6
        let j7 = x7
        let j8 = x8
        let j9 = x9
        let j10 = x10
        let j11 = x11
        let j12 = x12
        let j13 = x13
        let j14 = x14
        let j15 = x15

        for _ in stride(from: 0, to: round, by: 2) {
            var u: UInt32
            u = x0 &+ x12
            x4 ^= u << 7 | u >> (32 - 7)
            u = x4 &+ x0
            x8 ^= u << 9 | u >> (32 - 9)
            u = x8 &+ x4
            x12 ^= u << 13 | u >> (32 - 13)
            u = x12 &+ x8
            x0 ^= u << 18 | u >> (32 - 18)
            
            u = x5 &+ x1
            x9 ^= u << 7 | u >> (32 - 7)
            u = x9 &+ x5
            x13 ^= u << 9 | u >> (32 - 9)
            u = x13 &+ x9
            x1 ^= u << 13 | u >> (32 - 13)
            u = x1 &+ x13
            x5 ^= u << 18 | u >> (32 - 18)
            
            u = x10 &+ x6
            x14 ^= u << 7 | u >> (32 - 7)
            u = x14 &+ x10
            x2 ^= u << 9 | u >> (32 - 9)
            u = x2 &+ x14
            x6 ^= u << 13 | u >> (32 - 13)
            u = x6 &+ x2
            x10 ^= u << 18 | u >> (32 - 18)
            
            u = x15 &+ x11
            x3 ^= u << 7 | u >> (32 - 7)
            u = x3 &+ x15
            x7 ^= u << 9 | u >> (32 - 9)
            u = x7 &+ x3
            x11 ^= u << 13 | u >> (32 - 13)
            u = x11 &+ x7
            x15 ^= u << 18 | u >> (32 - 18)
            
            u = x0 &+ x3
            x1 ^= u << 7 | u >> (32 - 7)
            u = x1 &+ x0
            x2 ^= u << 9 | u >> (32 - 9)
            u = x2 &+ x1
            x3 ^= u << 13 | u >> (32 - 13)
            u = x3 &+ x2
            x0 ^= u << 18 | u >> (32 - 18)
            
            u = x5 &+ x4
            x6 ^= u << 7 | u >> (32 - 7)
            u = x6 &+ x5
            x7 ^= u << 9 | u >> (32 - 9)
            u = x7 &+ x6
            x4 ^= u << 13 | u >> (32 - 13)
            u = x4 &+ x7
            x5 ^= u << 18 | u >> (32 - 18)
            
            u = x10 &+ x9
            x11 ^= u << 7 | u >> (32 - 7)
            u = x11 &+ x10
            x8 ^= u << 9 | u >> (32 - 9)
            u = x8 &+ x11
            x9 ^= u << 13 | u >> (32 - 13)
            u = x9 &+ x8
            x10 ^= u << 18 | u >> (32 - 18)
            
            u = x15 &+ x14
            x12 ^= u << 7 | u >> (32 - 7)
            u = x12 &+ x15
            x13 ^= u << 9 | u >> (32 - 9)
            u = x13 &+ x12
            x14 ^= u << 13 | u >> (32 - 13)
            u = x14 &+ x13
            x15 ^= u << 18 | u >> (32 - 18)
        }
        
        x0 &+= j0
        x1 &+= j1
        x2 &+= j2
        x3 &+= j3
        x4 &+= j4
        x5 &+= j5
        x6 &+= j6
        x7 &+= j7
        x8 &+= j8
        x9 &+= j9
        x10 &+= j10
        x11 &+= j11
        x12 &+= j12
        x13 &+= j13
        x14 &+= j14
        x15 &+= j15

        var ret = [UInt8](repeating: 0, count: 64)
        ret.withUnsafeMutableBytes { retBytes in
            retBytes.storeBytes(of: x0, toByteOffset: 0, as: UInt32.self)
            retBytes.storeBytes(of: x1, toByteOffset: 4, as: UInt32.self)
            retBytes.storeBytes(of: x2, toByteOffset: 8, as: UInt32.self)
            retBytes.storeBytes(of: x3, toByteOffset: 12, as: UInt32.self)
            retBytes.storeBytes(of: x4, toByteOffset: 16, as: UInt32.self)
            retBytes.storeBytes(of: x5, toByteOffset: 20, as: UInt32.self)
            retBytes.storeBytes(of: x6, toByteOffset: 24, as: UInt32.self)
            retBytes.storeBytes(of: x7, toByteOffset: 28, as: UInt32.self)
            retBytes.storeBytes(of: x8, toByteOffset: 32, as: UInt32.self)
            retBytes.storeBytes(of: x9, toByteOffset: 36, as: UInt32.self)
            retBytes.storeBytes(of: x10, toByteOffset: 40, as: UInt32.self)
            retBytes.storeBytes(of: x11, toByteOffset: 44, as: UInt32.self)
            retBytes.storeBytes(of: x12, toByteOffset: 48, as: UInt32.self)
            retBytes.storeBytes(of: x13, toByteOffset: 52, as: UInt32.self)
            retBytes.storeBytes(of: x14, toByteOffset: 56, as: UInt32.self)
            retBytes.storeBytes(of: x15, toByteOffset: 60, as: UInt32.self)
        }
        return ret
    }
    
    /// The Salsa20 core on 16 words: 8 rounds for scrypt, 20 for the key stream
    @inline(__always)
    class func SalsaCore(round: Int, intext: UnsafeMutableBufferPointer<UInt32>, outtext: UnsafeMutableBufferPointer<UInt32>) {
        guard intext.count == 16, outtext.count == 16 else {
            return
        }
        
        var x0 = intext[0]
        var x1 = intext[1]
        var x2 = intext[2]
        var x3 = intext[3]
        var x4 = intext[4]
        var x5 = intext[5]
        var x6 = intext[6]
        var x7 = intext[7]
        var x8 = intext[8]
        var x9 = intext[9]
        var x10 = intext[10]
        var x11 = intext[11]
        var x12 = intext[12]
        var x13 = intext[13]
        var x14 = intext[14]
        var x15 = intext[15]
        let j0 = x0
        let j1 = x1
        let j2 = x2
        let j3 = x3
        let j4 = x4
        let j5 = x5
        let j6 = x6
        let j7 = x7
        let j8 = x8
        let j9 = x9
        let j10 = x10
        let j11 = x11
        let j12 = x12
        let j13 = x13
        let j14 = x14
        let j15 = x15
        
        for _ in stride(from: 0, to: round, by: 2) {
            var u: UInt32
            u = x0 &+ x12
            x4 ^= u << 7 | u >> (32 - 7)
            u = x4 &+ x0
            x8 ^= u << 9 | u >> (32 - 9)
            u = x8 &+ x4
            x12 ^= u << 13 | u >> (32 - 13)
            u = x12 &+ x8
            x0 ^= u << 18 | u >> (32 - 18)
            
            u = x5 &+ x1
            x9 ^= u << 7 | u >> (32 - 7)
            u = x9 &+ x5
            x13 ^= u << 9 | u >> (32 - 9)
            u = x13 &+ x9
            x1 ^= u << 13 | u >> (32 - 13)
            u = x1 &+ x13
            x5 ^= u << 18 | u >> (32 - 18)
            
            u = x10 &+ x6
            x14 ^= u << 7 | u >> (32 - 7)
            u = x14 &+ x10
            x2 ^= u << 9 | u >> (32 - 9)
            u = x2 &+ x14
            x6 ^= u << 13 | u >> (32 - 13)
            u = x6 &+ x2
            x10 ^= u << 18 | u >> (32 - 18)
            
            u = x15 &+ x11
            x3 ^= u << 7 | u >> (32 - 7)
            u = x3 &+ x15
            x7 ^= u << 9 | u >> (32 - 9)
            u = x7 &+ x3
            x11 ^= u << 13 | u >> (32 - 13)
            u = x11 &+ x7
            x15 ^= u << 18 | u >> (32 - 18)
            
            u = x0 &+ x3
            x1 ^= u << 7 | u >> (32 - 7)
            u = x1 &+ x0
            x2 ^= u << 9 | u >> (32 - 9)
            u = x2 &+ x1
            x3 ^= u << 13 | u >> (32 - 13)
            u = x3 &+ x2
            x0 ^= u << 18 | u >> (32 - 18)
            
            u = x5 &+ x4
            x6 ^= u << 7 | u >> (32 - 7)
            u = x6 &+ x5
            x7 ^= u << 9 | u >> (32 - 9)
            u = x7 &+ x6
            x4 ^= u << 13 | u >> (32 - 13)
            u = x4 &+ x7
            x5 ^= u << 18 | u >> (32 - 18)
            
            u = x10 &+ x9
            x11 ^= u << 7 | u >> (32 - 7)
            u = x11 &+ x10
            x8 ^= u << 9 | u >> (32 - 9)
            u = x8 &+ x11
            x9 ^= u << 13 | u >> (32 - 13)
            u = x9 &+ x8
            x10 ^= u << 18 | u >> (32 - 18)
            
            u = x15 &+ x14
            x12 ^= u << 7 | u >> (32 - 7)
            u = x12 &+ x15
            x13 ^= u << 9 | u >> (32 - 9)
            u = x13 &+ x12
            x14 ^= u << 13 | u >> (32 - 13)
            u = x14 &+ x13
            x15 ^= u << 18 | u >> (32 - 18)
        }
        
        x0 &+= j0
        x1 &+= j1
        x2 &+= j2
        x3 &+= j3
        x4 &+= j4
        x5 &+= j5
        x6 &+= j6
        x7 &+= j7
        x8 &+= j8
        x9 &+= j9
        x10 &+= j10
        x11 &+= j11
        x12 &+= j12
        x13 &+= j13
        x14 &+= j14
        x15 &+= j15
        
        outtext[0] = x0
        outtext[1] = x1
        outtext[2] = x2
        outtext[3] = x3
        outtext[4] = x4
        outtext[5] = x5
        outtext[6] = x6
        outtext[7] = x7
        outtext[8] = x8
        outtext[9] = x9
        outtext[10] = x10
        outtext[11] = x11
        outtext[12] = x12
        outtext[13] = x13
        outtext[14] = x14
        outtext[15] = x15
    }

    class func XORKeyStream(output: inout [UInt8], input: [UInt8], counter: [UInt8], key: [UInt8]) {
        XORKeyStream(output: &output[0..<output.count], input: input[0..<input.count], counter: counter, key: key)
    }
    
    class func XORKeyStream(output: inout ArraySlice<UInt8>, input: ArraySlice<UInt8>, counter: [UInt8], key: [UInt8]) {
        guard key.count == 32, counter.count == 16, output.count >= input.count else {
            return
        }
        // one buffer for all blocks: this runs for each 64 bytes of a file
        let state = UnsafeMutableBufferPointer<UInt32>.allocate(capacity: 16)
        let stream = UnsafeMutableBufferPointer<UInt32>.allocate(capacity: 16)
        defer {
            state.deallocate()
            stream.deallocate()
        }
        func word(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
            UInt32(littleEndian: bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) })
        }
        for i in 0..<4 {
            state[5 * i] = word(Sigma, 4 * i)
            state[1 + i] = word(key, 4 * i)
            state[11 + i] = word(key, 16 + 4 * i)
        }
        state[6] = word(counter, 0)
        state[7] = word(counter, 4)
        var blockNo = UInt64(word(counter, 8)) | UInt64(word(counter, 12)) << 32
        
        input.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { target in
                var offset = 0
                while offset < source.count {
                    state[8] = UInt32(truncatingIfNeeded: blockNo)
                    state[9] = UInt32(truncatingIfNeeded: blockNo >> 32)
                    blockNo &+= 1
                    SalsaCore(round: 20, intext: state, outtext: stream)
                    if source.count - offset >= 64 {
                        for i in 0..<16 {
                            let word = source.loadUnaligned(fromByteOffset: offset + 4 * i, as: UInt32.self) ^ stream[i].littleEndian
                            target.storeBytes(of: word, toByteOffset: offset + 4 * i, as: UInt32.self)
                        }
                    }
                    else {
                        let bytes = UnsafeRawBufferPointer(stream)
                        for i in 0..<source.count - offset {
                            target[offset + i] = source[offset + i] ^ bytes[i]
                        }
                    }
                    offset += 64
                }
            }
        }
    }
    
    class func setup(nonce: [UInt8], key: [UInt8]) -> ([UInt8], [UInt8])? {
        guard nonce.count == 24 else {
            return nil
        }
        guard key.count == 32 else {
            return nil
        }
        
        guard let subkey = HSalsa20(input: Array(nonce[0..<16]), k: key, c: Sigma) else {
            return nil
        }
        var counter = [UInt8](repeating: 0, count: 16)
        counter.replaceSubrange(0..<8, with: nonce[16..<24])
        return (subkey, counter)
    }

    class func seal(message: Data, nonce: [UInt8], key: [UInt8]) -> Data? {
        let msg = [UInt8](message)
        guard nonce.count == 24 else {
            return nil
        }
        guard key.count == 32 else {
            return nil
        }
        
        guard let (subkey, counter) = setup(nonce: nonce, key: key) else {
            return nil
        }

        let zeroInput = [UInt8](repeating: 0, count: 64)
        var firstBlock = [UInt8](repeating: 0, count: 64)
        var out = [UInt8](repeating: 0, count: Poly1305.TagSize+msg.count)
        
        XORKeyStream(output: &firstBlock, input: zeroInput, counter: counter, key: subkey)
        
        let poly1305Key = Array(firstBlock[0..<32])
        let firstMessageBlock: [UInt8]
        if msg.count < 32 {
            firstMessageBlock = msg
        }
        else {
            firstMessageBlock = Array(msg[0..<32])
        }
        
        for i in 0..<firstMessageBlock.count {
            out[i+Poly1305.TagSize] = firstBlock[i+32] ^ firstMessageBlock[i]
        }
        
        if msg.count > 32 {
            var counter2 = counter
            counter2[8] = 1
            XORKeyStream(output: &out[Poly1305.TagSize+firstMessageBlock.count..<out.count], input: msg[32..<message.count], counter: counter2, key: subkey)
        }
        
        Poly1305.poly1305(tag: &out[0..<Poly1305.TagSize], msg: out[Poly1305.TagSize..<out.count], key: poly1305Key)

        return Data(out)
    }
    
    class func open(box: Data, nonce: [UInt8], key: [UInt8]) -> Data? {
        let boxmsg = [UInt8](box)
        // a file that was cut in the middle of a tag
        guard boxmsg.count >= Poly1305.TagSize else {
            return nil
        }
        guard nonce.count == 24 else {
            print("nonce error")
            return nil
        }
        guard key.count == 32 else {
            print("key error")
            return nil
        }
        
        guard let (subkey, counter) = setup(nonce: nonce, key: key) else {
            print("setup error")
            return nil
        }

        let zeroInput = [UInt8](repeating: 0, count: 64)
        var firstBlock = [UInt8](repeating: 0, count: 64)
        var out = [UInt8](repeating: 0, count: boxmsg.count - Poly1305.TagSize)

        XORKeyStream(output: &firstBlock, input: zeroInput, counter: counter, key: subkey)
        
        let poly1305Key = Array(firstBlock[0..<32])
        let tag = Array(boxmsg[0..<Poly1305.TagSize])
        let boxBody = Array(boxmsg[Poly1305.TagSize..<boxmsg.count])
        
        guard Poly1305.Verify(mac: tag, msg: boxBody, key: poly1305Key) else {
            print("verify error")
            return nil
        }
        
        let firstMessageBlock: [UInt8]
        if boxBody.count < 32 {
            firstMessageBlock = boxBody
        }
        else {
            firstMessageBlock = Array(boxBody[0..<32])
        }
        
        for i in 0..<firstMessageBlock.count {
            out[i] = firstBlock[i+32] ^ firstMessageBlock[i]
        }
        
        if boxBody.count > 32 {
            var counter2 = counter
            counter2[8] = 1
            XORKeyStream(output: &out[firstMessageBlock.count..<out.count], input: boxBody[32..<boxBody.count], counter: counter2, key: subkey)
        }
        return Data(out)
    }
}

class SCrypt {
    /// The parameters can come from the vault file of a server. More than 1 GiB of memory cannot work on a phone.
    class func isValid(cost: Int, blockSize: Int, derivedKeyLength: Int) -> Bool {
        guard cost > 1, cost <= 1 << 24, cost & (cost - 1) == 0 else { return false }
        guard (1...64).contains(blockSize), (16...1024).contains(derivedKeyLength) else { return false }
        return 128 * blockSize * cost <= 1 << 30
    }
    
    /// The derived key, or an empty one when the parameters are not usable.
    class func ComputeDerivedKey(key: [UInt8], salt: [UInt8], cost: Int, blockSize: Int, derivedKeyLength: Int) -> [UInt8] {
        guard isValid(cost: cost, blockSize: blockSize, derivedKeyLength: derivedKeyLength) else {
            return []
        }
        let B = MFcrypt(P: key, S: salt, cost: cost, blockSize: blockSize)
        
        var result = [UInt8](repeating: 0, count: derivedKeyLength)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            key, key.count,
            B, B.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            1, // iterations
            &result, result.count
        )
        
        guard status == kCCSuccess else {
            print("PBKDF2 Error in ComputeDerivedKey: \(status)")
            return []
        }
        return result
    }
    
    class func MFcrypt(P: [UInt8], S: [UInt8], cost: Int, blockSize: Int) -> [UInt8] {
        let uint32Count = (blockSize * 128) / 4
        var B_uint32 = [UInt32](repeating: 0, count: uint32Count)

        let status = B_uint32.withUnsafeMutableBytes { bBytes -> Int32 in
            return CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                P, P.count,
                S, S.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                1, // iterations
                bBytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                bBytes.count
            )
        }
        
        guard status == kCCSuccess else {
            print("PBKDF2 Error in MFcrypt: \(status)")
            return []
        }
        
        B_uint32.withUnsafeMutableBufferPointer { uint32Buffer in
            SMix(B: uint32Buffer, N: UInt32(cost), r: blockSize)
        }
        var finalB = [UInt8](repeating: 0, count: blockSize * 128)
        finalB.withUnsafeMutableBytes { finalBytes in
            B_uint32.withUnsafeBytes { bBytes in
                finalBytes.copyMemory(from: bBytes)
            }
        }
        return finalB
    }
    
    class func SMix(B: UnsafeMutableBufferPointer<UInt32>, N: UInt32, r: Int) {
        let Nmask = N - 1
        let Bs = 16 * 2 * r
        
        let v = (0..<Int(N)).map { _ in UnsafeMutableBufferPointer<UInt32>.allocate(capacity: Bs) }
        let x = UnsafeMutableBufferPointer<UInt32>.allocate(capacity: Bs)
        let sc1 = UnsafeMutableBufferPointer<UInt32>.allocate(capacity: 16)
        let scx = UnsafeMutableBufferPointer<UInt32>.allocate(capacity: 16)
        let scy = UnsafeMutableBufferPointer<UInt32>.allocate(capacity: Bs)
        let scz = UnsafeMutableBufferPointer<UInt32>.allocate(capacity: Bs)
        defer {
            let _ = v.map( { $0.deallocate() } )
            x.deallocate()
            sc1.deallocate()
            scx.deallocate()
            scy.deallocate()
            scz.deallocate()
        }
        for j in 0..<Bs {
            x[j] = B[j]
        }
        for i in 0..<Int(N) {
            for j in 0..<Bs {
                v[i][j] = x[j]
            }
            BlockMix(B: x, Bp: x, r: r, x: scx, y: scy, sc: sc1)
        }
        for _ in 0..<Int(N) {
            let j = x[Bs - 16] & Nmask
            let vj = v[Int(j)]
            for k in 0..<Bs {
                scz[k] = x[k] ^ vj[k]
            }
            BlockMix(B: scz, Bp: x, r: r, x: scx, y: scy, sc: sc1)
        }
        for j in 0..<Bs {
            B[j] = x[j]
        }
    }
    
    class func BlockMix(B: UnsafeMutableBufferPointer<UInt32>, Bp: UnsafeMutableBufferPointer<UInt32>, r: Int, x: UnsafeMutableBufferPointer<UInt32>, y: UnsafeMutableBufferPointer<UInt32>, sc: UnsafeMutableBufferPointer<UInt32>) {
        for i in 0..<16 {
            x[i] = B[(2 * r - 1) * 16 + i]
        }
        
        let n = 16 * r
        var k = 0
        var m = 0
        for _ in 0..<r {
            for i in 0..<sc.count {
                sc[i] = B[k+i] ^ x[i]
            }
            Secretbox.SalsaCore(round: 8, intext: sc, outtext: x)
            for i in 0..<16 {
                y[m+i] = x[i]
            }
            k += 16
            
            for i in 0..<sc.count {
                sc[i] = B[k+i] ^ x[i]
            }
            Secretbox.SalsaCore(round: 8, intext: sc, outtext: x)
            for i in 0..<16 {
                y[m+n+i] = x[i]
            }
            k += 16
            m += 16
        }
        for i in 0..<y.count {
            Bp[i] = y[i]
        }
    }
}

/// The names of rclone's filename encryption "obfuscate": each character is rotated within its own range.
/// It works on Unicode scalars, as rclone does: an accented letter or an emoji can be several of them.
enum RcloneObfuscation {
    private static let quote: Unicode.Scalar = "!"

    static func encrypt(_ name: String, nameKey: [UInt8]) -> String {
        if name.isEmpty { return "" }
        let sum = name.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 256 }
        let dir = nameKey.reduce(sum) { $0 + Int($1) }
        var out = String.UnicodeScalarView()
        for rune in name.unicodeScalars {
            if rune == quote {
                out.append(quote)
                out.append(quote)
            }
            else if let new = rotated(rune, dir: dir, back: false) {
                out.append(new)
            }
            else {
                out.append(quote)
                out.append(rune)
            }
        }
        return "\(sum)." + String(out)
    }

    /// nil when rclone did not make this name: it starts with a number from 0 to 255 and a dot.
    static func decrypt(_ name: String, nameKey: [UInt8]) -> String? {
        if name.isEmpty { return "" }
        let runes = name.unicodeScalars
        guard let dot = runes.firstIndex(of: ".") else { return nil }
        let number = String(runes[..<dot])
        let rest = runes[runes.index(after: dot)...]
        if number == "!" { return String(rest) }
        guard let sum = UInt8(number) else { return nil }
        let dir = nameKey.reduce(Int(sum)) { $0 + Int($1) }
        var out = String.UnicodeScalarView()
        var quoted = false
        for rune in rest {
            if quoted {
                out.append(rune)
                quoted = false
            }
            else if rune == quote {
                quoted = true
            }
            else {
                out.append(rotated(rune, dir: dir, back: true) ?? rune)
            }
        }
        return String(out)
    }

    private static func rotated(_ rune: Unicode.Scalar, dir: Int, back: Bool) -> Unicode.Scalar? {
        let value = Int(rune.value)
        func turn(_ pos: Int, _ size: Int, _ shift: Int) -> Int {
            (pos + (back ? size - shift : shift)) % size
        }
        let new: Int
        switch value {
        case 0x30...0x39:
            new = 0x30 + turn(value - 0x30, 10, dir % 9 + 1)
        case 0x41...0x5A, 0x61...0x7A:
            // A-Z and a-z are one range of 52 letters
            let pos = turn(value < 0x61 ? value - 0x41 : value - 0x61 + 26, 52, dir % 25 + 1)
            new = pos < 26 ? 0x41 + pos : 0x61 + pos - 26
        case 0xA0...0xFF:
            new = 0xA0 + turn(value - 0xA0, 96, dir % 95 + 1)
        case 0x100...:
            new = value - value % 256 + turn(value % 256, 256, dir % 127 + 1)
        default:
            new = value
        }
        return Unicode.Scalar(UInt32(new))
    }
}
