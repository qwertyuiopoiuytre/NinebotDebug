import CryptoKit
import Foundation

enum Board: UInt8, CaseIterable, Identifiable {
    case dis = 1
    case tft = 0x23

    var id: UInt8 { rawValue }
    var title: String { self == .dis ? "DIS" : "TFT" }
    var target: String { self == .dis ? "WMDLB25FKA0960 v601" : "Z019CYX25E8C8297 v341" }
}

struct Firmware {
    let name: String
    let board: Board
    let data: Data
    let hash: String

    init(name: String, board: Board, data: Data) throws {
        guard !data.isEmpty && UInt32(exactly: data.count) != nil else { throw VehicleError("固件文件大小无效") }
        self.name = name
        self.board = board
        self.data = data
        hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if board == .tft && Self.unsupportedTFT.contains(hash) { throw VehicleError("该开机动画固件已被禁用") }
        if let asset, asset.board != board { throw VehicleError("固件与选择的板卡不匹配") }
    }

    private static let unsupportedTFT: Set<String> = [
        "118da1b5c89878569c3b4229da0189fb0aa76cfa2024732cd48f87e06ab3772b",
        "307c516bbffe4619661948175d943a4b8e32e494b2f229700e60fc4a478266c9",
        "f5c44dda8567b282472304ea97029e3a687de30df9f527a8e92e6b085e040389",
        "7888e9b90254df5e74bfef99e1c44c8ea9a76759ccf09da804af137222bf1929",
    ]

    var label: String {
        asset?.title ?? "自定义固件"
    }

    var asset: FirmwareAsset? { FirmwareAsset.all.first { $0.hash == hash } }
}

struct FirmwareAsset: Identifiable {
    let board: Board
    let title: String
    let name: String
    let hash: String
    var profile: FirmwareProfile = .mzMix2024
    var thirdParty = false
    var id: String { name }

    func load() throws -> Firmware {
        guard let url = Bundle.main.url(forResource: name, withExtension: "bin", subdirectory: "Firmware") else {
            throw VehicleError("找不到内置固件 \(name)")
        }
        let firmware = try Firmware(name: url.lastPathComponent, board: board, data: Data(contentsOf: url))
        guard firmware.hash == hash else { throw VehicleError("内置固件 SHA-256 不匹配") }
        return firmware
    }

    static let all: [Self] = [
        .init(board: .dis, title: "仅写入速度显示解锁", name: "DIS_WMDLB25FKA0960_v601_speed", hash: "896707acff852ba2c8902ad6c9b424690130e72b3b2f5094ea0f0b3939b99973"),
        .init(board: .dis, title: "显示解锁 + 时间电压 V1", name: "DIS_WMDLB25FKA0960_v601_display_full_v4_time_voltage_v1_blueEncrypt", hash: "aa3f4c55aab061a9b5f76fc685369572c4e5a19d352325501c93997c66763260"),
        .init(board: .dis, title: "显示解锁 + 时间电压 V2", name: "DIS_WMDLB25FKA0960_v601_display_full_v4_time_voltage_v2_index33_blueEncrypt", hash: "eefcb3c7a4a13f295e041a79b0ff09ac0cc434e37a0f8db7102446c5ae1c74dc"),
        .init(board: .dis, title: "原厂 + 时间电压 V1", name: "DIS_WMDLB25FKA0960_v601_time_voltage_v1_blueEncrypt", hash: "406b2d3bc67ca73159d2308975d3db827d80671427859fbf133c3147034d803a"),
        .init(board: .dis, title: "原厂 + 时间电压 V2", name: "DIS_WMDLB25FKA0960_v601_time_voltage_v2_index33_blueEncrypt", hash: "9374be930b5c176270a3c2e0001a9fbfe8b1ac5095c890a1db170822beaf23e5"),
        .init(board: .dis, title: "恢复 DIS 原厂固件", name: "DIS_WMDLB25FKA0960_v601_blueEncrypt", hash: "7b1fe3e991e46bd17ae0f5bfd817efcaa00b94a4c895b58752c1e3742321e6f5"),
        .init(board: .tft, title: "恢复 TFT 原厂固件", name: "TFT_Z019CYX25E8C8297_v341_blueEncrypt", hash: "6610f143cc2c11b0ede7815db923e775f0751aea42653995b7eb063c02583bfa"),
        .init(board: .dis, title: "恢复 DIS 原厂固件", name: "MZ3_30_original", hash: "05ce8df3d7e987291254e627da1e5dcac31f27fdbb03bb125ce5d23c099cd1ac", profile: .mz3),
        .init(board: .dis, title: "写入 DIS 速度解锁", name: "MZ3_30_speed", hash: "120cae28f60ea52fcf0f595800867916f84127822aebfc741eb09438649a6d24", profile: .mz3),
        .init(board: .dis, title: "恢复 DIS 原厂固件", name: "MMAX2_110P_stock", hash: "412b037f2ddc043316cfb90625535be7cca685c630ff4b65d0d29f38c536d28c", profile: .mmax2),
        .init(board: .dis, title: "写入 DIS 速度解锁", name: "MMAX2_110P_speed", hash: "0e463517e5e06d547525681e459807b21bc81496dd5c38d7d322e5e330a82641", profile: .mmax2, thirdParty: true),
        .init(board: .dis, title: "恢复 DIS 原厂固件", name: "MZMIX25_stock", hash: "10c06f9fb2fafeeefa9d6b5b5f2a23a571afa5b0392d961de9343c7299b835fe", profile: .mzMix2025),
        .init(board: .dis, title: "写入 DIS 速度解锁", name: "MZMIX25_speed", hash: "c0023c8fbddc0ad9cc258203511becc8228633adf437f8a322c0b1369bc519bc", profile: .mzMix2025, thirdParty: true),
    ]
}

extension Vehicle {
    func flash(_ firmware: Firmware) {
        guard authenticated else { return }
        guard firmware.asset.map({ canWrite($0.profile) }) ?? true else {
            report("当前车辆与所选固件型号不匹配")
            return
        }
        beginOperation {
            self.updateProgress(0)
            self.report("\(firmware.board.title) 写入 \(firmware.name)")
            do {
                try await self.writeFirmware(firmware)
                self.report("\(firmware.board.title) 写入完成，请等待仪表重启")
            } catch {
                self.updateProgress(nil)
                throw error
            }
        }
    }

    func canWrite(_ profile: FirmwareProfile) -> Bool {
        guard let modelCode else { return false }
        if modelCode == "2PDA" { return profile == .mmax2 }
        return FirmwareProfile.match(modelCode) == profile
    }

    func setLights(_ rgbw: [UInt8]) {
        guard authenticated, rgbw.count == 4 else { return }
        beginOperation {
            try await self.send(Self.boardFrame(.dis, command: 3, index: 142, data: rgbw))
            try await Task.sleep(nanoseconds: 120_000_000)
            try await self.send(Self.boardFrame(.dis, command: 3, index: 157, data: rgbw))
            self.report("已发送两侧 RGB 灯条指令")
        }
    }

    private func writeFirmware(_ firmware: Firmware) async throws {
        let board = firmware.board
        let contents = firmware.data
        let count = (contents.count + 127) / 128
        var begin = le32(UInt32(contents.count))
        if board == .tft { begin += Array(Insecure.MD5.hash(data: contents)) }
        report("\(board.title) IAP BEGIN，\(contents.count) 字节")
        let response = try await iap(board, 7, 0, begin, seconds: board == .dis ? 3 : 5)
        try requireSuccess(response, "IAP BEGIN")
        let details = Array(response.dropFirst(7))
        let newTFT = board == .tft && details.count >= 3
        let responseInterval = newTFT ? Int(details[1]) | Int(details[2]) << 8 : 0
        let resume = newTFT && details.count >= 7 && details[6] & 0x80 == 0 ? readInt(details, 3) : 0
        var index = resume > 0 ? resume + 1 : 0
        guard index <= count else { throw VehicleError("TFT 断点索引非法") }
        var retries = 0

        while index < count {
            let offset = index * 128
            var payload = Array(contents[offset..<min(offset + 128, contents.count)])
            if board == .dis { payload += [UInt8](repeating: 0, count: 128 - payload.count) }
            let field = newTFT ? (responseInterval > 0 ? index % responseInterval : 0) : index
            let wait = !newTFT || responseInterval == 0 || (index + 1) % responseInterval == 0 || index == count - 1
            if wait {
                let minimum = board == .dis ? -1 : max(0, index - max(1, responseInterval) + 1)
                let ack = try await iap(board, 8, field, payload, minimum: minimum)
                if ack[6] == 5 && retries < 3 {
                    retries += 1
                    if board == .tft {
                        let last = ack.count >= 11 ? readInt(ack, 7) : index
                        index = (0..<count).contains(last) ? last + 1 : index + 1
                    }
                    report("\(board.title) 请求重传（\(retries)/3）")
                    continue
                }
                try requireSuccess(ack, "IAP WRITE \(index)")
            } else {
                try await send(Self.boardFrame(board, command: 8, index: field, data: payload))
            }
            index += 1
            retries = 0
            updateProgress(min(0.99, Double(index) / Double(count)))
            if board == .tft && index < count { try await Task.sleep(nanoseconds: 10_000_000) }
        }

        report("\(board.title) 正在校验固件")
        let crc = ~contents.reduce(UInt32(0)) { $0 &+ UInt32($1) }
        let verified = try await iap(board, 9, 0, le32(crc))
        try requireSuccess(verified, "IAP CRC")
        try await send(Self.boardFrame(board, command: 10, index: 0, data: []))
        updateProgress(1)
    }

    private func iap(_ board: Board, _ command: UInt8, _ index: Int, _ data: [UInt8],
                     seconds: UInt64 = 5, minimum: Int = -1) async throws -> [UInt8] {
        try await request(Self.boardFrame(board, command: command, index: index, data: data), seconds: seconds) {
            $0[3] == board.rawValue && $0[4] == 0x3e && (7...11).contains($0[5]) &&
                (minimum < 0 || $0[6] != 0 || $0.count < 11 || readInt($0, 7) >= minimum)
        }
    }

    private func requireSuccess(_ ack: [UInt8], _ stage: String) throws {
        guard ack[6] == 0 else { throw VehicleError("\(stage) 被设备拒绝（状态 \(ack[6])）") }
    }

    private static func boardFrame(_ board: Board, command: UInt8, index: Int, data: [UInt8]) -> [UInt8] {
        [0x5a, 0xa5, byte(data.count), 0x3e, board.rawValue, command, byte(index)] + data
    }
}

private func le32(_ value: UInt32) -> [UInt8] {
    (0..<4).map { byte(value >> ($0 * 8)) }
}

private func readInt(_ bytes: [UInt8], _ offset: Int) -> Int {
    let value = (0..<4).reduce(UInt32(0)) { $0 | (UInt32(bytes[offset + $1]) << ($1 * 8)) }
    return Int(Int32(bitPattern: value))
}
