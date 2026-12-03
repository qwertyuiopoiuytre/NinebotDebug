import CoreBluetooth
import Foundation
import Security
import SwiftUI

final class Vehicle: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    struct Device: Identifiable {
        let peripheral: CBPeripheral
        let name: String
        let rssi: Int
        var id: UUID { peripheral.identifier }
    }

    private struct Identity {
        let saved: Bool
        let auth: [UInt8]
        let serialBytes: [UInt8]
        var serial: String { String(decoding: serialBytes, as: UTF8.self) }
    }

    private struct Request {
        let id: UUID
        let initial: Bool
        let match: ([UInt8]) -> Bool
        let continuation: CheckedContinuation<[UInt8], Error>
    }

    private struct Write {
        let bytes: [UInt8]
        var offset = 0
        let continuation: CheckedContinuation<Void, Error>
    }

    private static let suffixes = ["b5a3-f393-e0a9-e50e24dcca9e", "0000-0000-006e-696e65626f74"]

    @Published private(set) var devices: [Device] = []
    @Published private(set) var scanning = false
    @Published private(set) var connected = false
    @Published private(set) var identified = false
    @Published private(set) var authenticated = false
    @Published private(set) var cached = false
    @Published private(set) var busy = false
    @Published private(set) var status = "请扫描附近仪表"
    @Published private(set) var logs: [String] = []
    @Published private(set) var progress: Double?
    @Published private(set) var maskedSerial = ""

    private var manager: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var tx: CBCharacteristic?
    private var rx: CBCharacteristic?
    private var crypto: Encryption2?
    private var identity: Identity?
    private var counter = 2
    private var lastReceived = -1
    private var buffer: [UInt8] = []
    private var pending: Request?
    private var requestTimer: Task<Void, Never>?
    private var scanTimer: Task<Void, Never>?
    private var connectionTimer: Task<Void, Never>?
    private var writeTimer: Task<Void, Never>?
    private var operation: Task<Void, Never>?
    private var outgoing: Write?
    private var awaitingWriteAck = false
    private var sendGeneration = UUID()
    private var unfiltered = false

    override init() {
        super.init()
        manager = CBCentralManager(delegate: self, queue: .main)
    }

    func report(_ message: String) {
        status = message
        logs.append(message)
        if logs.count > 200 { logs.removeFirst() }
    }

    func scan(all: Bool) {
        guard manager?.state == .poweredOn, !connected, !busy else { return }
        stopScan()
        devices = []
        unfiltered = all
        scanning = true
        report(all ? "正在扫描全部 BLE 广播…" : "正在扫描九号 BLE 广播…")
        manager?.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        scanTimer = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            stopScan()
            report("扫描完成，发现 \(devices.count) 台设备")
        }
    }

    func stopScan() {
        manager?.stopScan()
        scanTimer?.cancel()
        scanning = false
    }

    func connect(_ device: Device) {
        guard !connected, !busy else { return }
        stopScan()
        do {
            guard !device.name.isEmpty else { throw VehicleError("蓝牙广播名称不可用") }
            crypto = try Encryption2(name: device.name)
            peripheral = device.peripheral
            device.peripheral.delegate = self
            connected = true
            report("正在连接 \(device.name)…")
            manager?.connect(device.peripheral)
            connectionTimer = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if !Task.isCancelled { disconnect("蓝牙连接或服务发现超时") }
            }
        } catch { report(error.localizedDescription) }
    }

    func disconnect(_ reason: String = "已断开车辆连接") {
        connectionTimer?.cancel()
        operation?.cancel()
        finishRequest(.failure(VehicleError(reason)))
        finishWrite(.failure(VehicleError(reason)))
        if let peripheral { manager?.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        tx = nil
        rx = nil
        crypto = nil
        identity = nil
        buffer = []
        counter = 2
        lastReceived = -1
        authenticated = false
        connected = false
        identified = false
        cached = false
        maskedSerial = ""
        report(reason)
    }

    func pair() {
        beginOperation {
            guard let identity = self.identity else { throw VehicleError("请先识别仪表") }
            var secret = [UInt8](repeating: 0, count: 32)
            guard secret.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }) == errSecSuccess else {
                throw VehicleError("随机数生成失败")
            }
            let key = Array(secret.prefix(16))
            try self.establish(key, auth: identity.auth)
            self.report("正在准备临时配对…")
            for _ in 0..<3 {
                try await self.send(Self.authorization + identity.serialBytes)
                try await Task.sleep(nanoseconds: 510_000_000)
            }
            try self.crypto?.establishPairing(auth: identity.auth)
            self.lastReceived = -1
            self.report("请在车辆按键上确认配对，最多等待 60 秒…")
            let reply = try await self.request([0x5a, 0xa5, 0x20, 0x3e, 0x04, 0x5c, 0] + secret,
                                               seconds: 60) { $0[3] == 4 && $0[5] == 0x5c && $0[6] != 0 }
            guard reply[6] == 1 else { throw VehicleError("车辆拒绝临时配对") }
            try self.crypto?.establish(password: key, auth: identity.auth)
            try await self.authenticate(identity)
            try PairingKeys.save(key, for: identity.serial)
            self.cached = true
        }
    }

    func login() {
        beginOperation {
            guard let identity = self.identity, identity.saved,
                  let key = PairingKeys.load(for: identity.serial) else {
                throw VehicleError("未找到本机密钥，请临时配对")
            }
            self.report("正在使用本机保存的密钥认证…")
            try self.establish(key, auth: identity.auth)
            try await self.authenticate(identity)
        }
    }

    private static let authorization: [UInt8] = [0x5a, 0xa5, 0x0e, 0x3e, 0x04, 0x5d, 0]

    private func establish(_ key: [UInt8], auth: [UInt8]) throws {
        try crypto?.establish(password: key, auth: auth)
        counter = 2
        lastReceived = -1
    }

    private func authenticate(_ identity: Identity) async throws {
        let reply = try await request(Self.authorization + identity.serialBytes, seconds: 6) {
            $0[3] == 4 && $0[5] == 0x5d
        }
        guard reply[6] == 1 else { throw VehicleError("车辆拒绝认证") }
        authenticated = true
        report("Encryption2 认证成功")
    }

    private func identify() async throws {
        let frame = try await request([0x5a, 0xa5, 0, 0x3e, 4, 0x5b, 0], seconds: 6, initial: true) {
            $0.count >= 37 && $0[3] == 4 && $0[5] == 0x5b
        }
        let identity = Identity(saved: frame[6] != 0, auth: Array(frame[7..<23]),
                                serialBytes: Array(frame[23..<37]))
        guard identity.serial.range(of: "^[A-Z0-9]{14}$", options: .regularExpression) != nil else {
            throw VehicleError("车辆未返回有效的 14 字节序列号")
        }
        self.identity = identity
        maskedSerial = "****" + String(identity.serial.suffix(4))
        cached = identity.saved && PairingKeys.load(for: identity.serial) != nil
        identified = true
        report("已识别仪表 \(maskedSerial)")
    }

    func beginOperation(_ action: @escaping @MainActor () async throws -> Void) {
        guard connected && !busy else { return }
        busy = true
        operation = Task { @MainActor in
            defer { busy = false }
            do { try await action() }
            catch { if connected && !Task.isCancelled { report(error.localizedDescription) } }
        }
    }

    func updateProgress(_ value: Double?) {
        progress = value
    }

    func request(_ plain: [UInt8], seconds: UInt64, initial: Bool = false,
                 match: @escaping ([UInt8]) -> Bool) async throws -> [UInt8] {
        try Task.checkCancellation()
        guard pending == nil else { throw VehicleError("上一条 BLE 请求尚未完成") }
        return try await withCheckedThrowingContinuation { continuation in
            let id = UUID()
            pending = Request(id: id, initial: initial, match: match, continuation: continuation)
            requestTimer = Task { @MainActor in
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                guard !Task.isCancelled, pending?.id == id else { return }
                disconnect("车辆响应超时，已断开连接")
            }
            Task { @MainActor in
                guard pending?.id == id else { return }
                do { try await send(plain, initial: initial) }
                catch { if pending?.id == id { finishRequest(.failure(error)) } }
            }
        }
    }

    private func finishRequest(_ result: Result<[UInt8], Error>) {
        guard let pending else { return }
        self.pending = nil
        requestTimer?.cancel()
        pending.continuation.resume(with: result)
    }

    func send(_ plain: [UInt8], initial: Bool = false) async throws {
        try Task.checkCancellation()
        guard let crypto, tx != nil, outgoing == nil else { throw VehicleError("蓝牙写入通道不可用") }
        let wire: [UInt8]
        if initial {
            wire = crypto.encryptInitial(plain)
        } else {
            guard counter <= 65535 else { throw VehicleError("Encryption2 计数器已用尽") }
            wire = try crypto.encrypt(plain, counter: counter)
            counter += 1
        }
        try await withCheckedThrowingContinuation { continuation in
            outgoing = Write(bytes: wire, continuation: continuation)
            let generation = UUID()
            sendGeneration = generation
            writeTimer = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if !Task.isCancelled && sendGeneration == generation { disconnect("蓝牙写入超时") }
            }
            drainWrites()
        }
    }

    private func drainWrites() {
        guard let peripheral, let tx, !awaitingWriteAck else { return }
        let type: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        let maximum = peripheral.maximumWriteValueLength(for: type)
        guard maximum > 0 else { disconnect("蓝牙写入长度无效"); return }
        while let write = outgoing {
            if write.offset == write.bytes.count {
                finishWrite(.success(()))
                return
            }
            if type == .withoutResponse && !peripheral.canSendWriteWithoutResponse { return }
            let end = min(write.offset + maximum, write.bytes.count)
            outgoing?.offset = end
            awaitingWriteAck = type == .withResponse
            peripheral.writeValue(Data(write.bytes[write.offset..<end]), for: tx, type: type)
            if awaitingWriteAck { return }
        }
    }

    private func finishWrite(_ result: Result<Void, Error>) {
        guard let outgoing else { return }
        self.outgoing = nil
        awaitingWriteAck = false
        writeTimer?.cancel()
        outgoing.continuation.resume(with: result)
    }

    private func receive(_ bytes: Data) throws {
        buffer.append(contentsOf: bytes)
        while buffer.count >= 3 {
            guard buffer[0] == 0x5a && buffer[1] == 0xa5 else {
                buffer.removeFirst()
                continue
            }
            let length = Int(buffer[2]) + 13
            guard buffer.count >= length else { return }
            let wire = Array(buffer.prefix(length))
            buffer.removeFirst(length)
            guard let pending, let crypto else { continue }
            let frame: [UInt8]
            if pending.initial {
                frame = crypto.decryptInitial(wire)
            } else {
                let decoded = try crypto.decrypt(wire)
                guard decoded.counter > lastReceived else { continue }
                lastReceived = decoded.counter
                counter = max(counter, decoded.counter + 1)
                frame = decoded.plain
            }
            guard frame.count >= 7, frame.count == Int(frame[2]) + 7 else {
                throw VehicleError("车辆响应长度字段不一致")
            }
            if pending.match(frame) { finishRequest(.success(frame)) }
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: if !connected { report("蓝牙已就绪") }
        case .poweredOff: stopScan(); disconnect("请开启蓝牙")
        case .unauthorized: stopScan(); disconnect("请在设置中允许蓝牙访问")
        case .unsupported: report("此设备不支持 BLE")
        default: break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard scanning else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let matches = Self.suffixes.contains { services.contains(CBUUID(string: "6e400001-" + $0)) }
        let nameMatches = name.range(of: "^0W[A-Z0-9]{12}$", options: .regularExpression) != nil
        guard unfiltered || matches || nameMatches else { return }
        let device = Device(peripheral: peripheral, name: name, rssi: RSSI.intValue)
        if let index = devices.firstIndex(where: { $0.id == device.id }) { devices[index] = device }
        else { devices.append(device) }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard self.peripheral === peripheral else { return }
        peripheral.discoverServices(Self.suffixes.map { CBUUID(string: "6e400001-" + $0) })
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        disconnect(error?.localizedDescription ?? "蓝牙连接失败")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        disconnect(error?.localizedDescription ?? "仪表已断开")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil, let suffix = Self.suffixes.first(where: { suffix in
            peripheral.services?.contains(where: { $0.uuid == CBUUID(string: "6e400001-" + suffix) }) == true
        }), let service = peripheral.services?.first(where: { $0.uuid == CBUUID(string: "6e400001-" + suffix) }) else {
            disconnect(error?.localizedDescription ?? "未找到 Ninebot GATT 服务")
            return
        }
        peripheral.discoverCharacteristics(["6e400002-", "6e400003-"].map { CBUUID(string: $0 + suffix) }, for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard self.peripheral === peripheral else { return }
        tx = service.characteristics?.first { $0.uuid.uuidString.hasPrefix("6E400002") }
        rx = service.characteristics?.first { $0.uuid.uuidString.hasPrefix("6E400003") }
        guard error == nil, tx != nil, let rx else {
            disconnect(error?.localizedDescription ?? "缺少 Ninebot 写入或通知特征")
            return
        }
        peripheral.setNotifyValue(true, for: rx)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral && characteristic === rx else { return }
        guard error == nil && characteristic.isNotifying else {
            disconnect(error?.localizedDescription ?? "启用仪表通知失败")
            return
        }
        connectionTimer?.cancel()
        report("蓝牙已连接，正在识别仪表…")
        beginOperation { try await self.identify() }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral && characteristic === rx else { return }
        if let error { disconnect(error.localizedDescription); return }
        guard let value = characteristic.value else { return }
        do { try receive(value) }
        catch { disconnect(error.localizedDescription) }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        if self.peripheral === peripheral { drainWrites() }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral && characteristic === tx else { return }
        if let error { disconnect(error.localizedDescription); return }
        awaitingWriteAck = false
        drainWrites()
    }
}

private enum PairingKeys {
    private static func query(_ serial: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "NinebotDebug.Encryption2",
         kSecAttrAccount as String: serial]
    }

    static func load(for serial: String) -> [UInt8]? {
        var query = query(serial)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, data.count == 16 else { return nil }
        return Array(data)
    }

    static func save(_ key: [UInt8], for serial: String) throws {
        let lookup = query(serial)
        let values = [kSecValueData as String: Data(key)]
        var status = SecItemUpdate(lookup as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            var item = lookup.merging(values) { _, newValue in newValue }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw VehicleError("认证成功，密钥存储失败（\(status)）") }
    }
}
