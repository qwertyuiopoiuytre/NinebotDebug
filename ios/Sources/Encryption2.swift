import CommonCrypto
import CryptoKit
import Foundation

struct VehicleError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Encryption2 {
    private static let seed: [UInt8] = [
        0x97, 0xcf, 0xb8, 0x02, 0x84, 0x41, 0x43, 0xde, 0x56, 0x00, 0x2b, 0x3b, 0x34, 0x78, 0x0a, 0x5d,
    ]
    private let initialMask: [UInt8]
    private let pairingPassword: [UInt8]
    private var sessionKey: [UInt8] = []
    private var authParameter: [UInt8] = []

    init(name: String) throws {
        let ascii = name.utf16.map { $0 < 128 ? UInt8($0) : 63 }
        let first = Self.pad(Array(ascii.prefix(16)))
        pairingPassword = ascii.count > 16 ? Array(ascii.suffix(16)) : first
        initialMask = try Self.aes(Self.seed, key: Self.derive(first + Self.seed))
    }

    mutating func establish(password: [UInt8], auth: [UInt8]) throws {
        guard password.count == 16 && auth.count == 16 else {
            throw VehicleError("Encryption2 密钥长度无效")
        }
        sessionKey = Self.derive(password + auth)
        authParameter = auth
    }

    mutating func establishPairing(auth: [UInt8]) throws {
        try establish(password: pairingPassword, auth: auth)
    }

    func encryptInitial(_ plain: [UInt8]) -> [UInt8] {
        let body = plain.dropFirst(3)
        let checksum = ~body.reduce(UInt16(0)) { $0 &+ UInt16($1) }
        let masked = body.enumerated().map { $0.element ^ initialMask[$0.offset % 16] }
        return Array(plain.prefix(3)) + masked + [0, 0, byte(checksum), byte(checksum >> 8), 0, 0]
    }

    func decryptInitial(_ wire: [UInt8]) -> [UInt8] {
        let body = wire.dropFirst(3).dropLast(6)
        return Array(wire.prefix(3)) + body.enumerated().map { $0.element ^ initialMask[$0.offset % 16] }
    }

    func encrypt(_ plain: [UInt8], counter: Int) throws -> [UInt8] {
        let masked = try cryptBody(Array(plain.dropFirst(3)), counter: counter)
        let tag = try mac(plain, counter: counter)
        return Array(plain.prefix(3)) + masked + tag + [byte(counter >> 8), byte(counter)]
    }

    func decrypt(_ wire: [UInt8]) throws -> (plain: [UInt8], counter: Int) {
        let counter = Int(wire[wire.count - 2]) << 8 | Int(wire[wire.count - 1])
        let body = try cryptBody(Array(wire.dropFirst(3).dropLast(6)), counter: counter)
        let plain = Array(wire.prefix(3)) + body
        let expected = try mac(plain, counter: counter)
        let received = wire.suffix(6).prefix(4)
        guard zip(expected, received).reduce(UInt8(0), { $0 | ($1.0 ^ $1.1) }) == 0 else {
            throw VehicleError("车辆响应 MAC 校验失败")
        }
        return (plain, counter)
    }

    private func cryptBody(_ body: [UInt8], counter: Int) throws -> [UInt8] {
        var block = try nonceBlock(counter: counter)
        block[0] = 1
        var result: [UInt8] = []
        for offset in stride(from: 0, to: body.count, by: 16) {
            block[15] = byte(offset / 16 + 1)
            let mask = try Self.aes(block, key: sessionKey)
            let chunk = body[offset ..< min(offset + 16, body.count)]
            result.append(contentsOf: zip(chunk, mask).map { $0.0 ^ $0.1 })
        }
        return result
    }

    private func mac(_ plain: [UInt8], counter: Int) throws -> [UInt8] {
        var block = try nonceBlock(counter: counter)
        block[0] = 0x59
        block[15] = byte(plain.count - 3)
        var state = try Self.aes(block, key: sessionKey)
        state = try mix(state, Array(plain.prefix(3)))
        for offset in stride(from: 3, to: plain.count, by: 16) {
            state = try mix(state, Array(plain[offset ..< min(offset + 16, plain.count)]))
        }
        block[0] = 1
        block[15] = 0
        let mask = try Self.aes(block, key: sessionKey)
        return zip(state, mask).prefix(4).map { $0.0 ^ $0.1 }
    }

    private func mix(_ state: [UInt8], _ block: [UInt8]) throws -> [UInt8] {
        try Self.aes(zip(state, Self.pad(block)).map { $0.0 ^ $0.1 }, key: sessionKey)
    }

    private func nonceBlock(counter: Int) throws -> [UInt8] {
        guard authParameter.count == 16 else { throw VehicleError("Encryption2 会话尚未建立") }
        var block = [UInt8](repeating: 0, count: 16)
        block[3] = byte(counter >> 8)
        block[4] = byte(counter)
        block.replaceSubrange(5..<13, with: authParameter.prefix(8))
        return block
    }

    private static func derive(_ bytes: [UInt8]) -> [UInt8] {
        Array(Insecure.SHA1.hash(data: Data(bytes)).prefix(16))
    }

    private static func pad(_ bytes: [UInt8]) -> [UInt8] {
        bytes + [UInt8](repeating: 0, count: 16 - bytes.count)
    }

    private static func aes(_ block: [UInt8], key: [UInt8]) throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: 16)
        var count = 0
        let status = output.withUnsafeMutableBytes { result in
            block.withUnsafeBytes { input in
                key.withUnsafeBytes { keyBytes in
                    CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                            keyBytes.baseAddress, keyBytes.count, nil, input.baseAddress, input.count,
                            result.baseAddress, result.count, &count)
                }
            }
        }
        guard status == kCCSuccess && count == 16 else { throw VehicleError("AES 运算失败") }
        return output
    }
}

func byte<T: BinaryInteger>(_ value: T) -> UInt8 {
    UInt8(truncatingIfNeeded: value)
}
