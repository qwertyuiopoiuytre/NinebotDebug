import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main
struct NinebotDebugApp: App {
    @State private var accepted = false

    var body: some Scene {
        WindowGroup {
            if accepted {
                Dashboard()
            } else {
                NavigationStack {
                    Form {
                        Text("本工具用于个人设备调试与固件维护。固件写入可能导致仪表失效、车辆不可用或失去保修。")
                        Text("写入前请核对车型、板卡、固件版本及来源。")
                        Button("我已知晓并继续") { accepted = true }
                    }
                    .navigationTitle("免责声明")
                }
            }
        }
    }
}

private struct Dashboard: View {
    @StateObject private var vehicle = Vehicle()
    @State private var selected: [Board: Firmware] = [:]
    @State private var importBoard: Board?
    @State private var importing = false
    @State private var confirmation: Confirmation?
    @State private var profile: FirmwareProfile?
    @State private var profileV2 = false
    @State private var light = Color.white
    @State private var brightness = 1.0
    private let presets: [(String, Color)] = [("白", .white), ("红", .red), ("绿", .green), ("蓝", .blue), ("关闭", .black)]

    var body: some View {
        NavigationStack {
            List {
                connection
                firmwareProfile
                lights
                ForEach(Board.allCases) { board in firmwareSection(board) }
                diagnostics
            }
            .navigationTitle("九号调试")
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
                guard let board = importBoard else { return }
                do {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let firmware = try Firmware(name: url.lastPathComponent, board: board, data: Data(contentsOf: url))
                    selected[board] = firmware
                    vehicle.report("已选择 \(board.title) \(firmware.label)（\(firmware.data.count) 字节）\nSHA-256 \(firmware.hash)")
                } catch { vehicle.report(error.localizedDescription) }
            }
            .sheet(item: $confirmation) { request in
                ConfirmFlash(firmware: request.firmware, target: request.target) {
                    confirmation = nil
                    vehicle.flash(request.firmware)
                }
            }
            .onChange(of: vehicle.progress) { progress in
                UIApplication.shared.isIdleTimerDisabled = progress.map { $0 < 1 } ?? false
            }
            .onChange(of: vehicle.modelCode) { code in
                guard let code else {
                    profile = nil
                    return
                }
                if code != "2PDA" { profile = FirmwareProfile.match(code) }
            }
            .onChange(of: profile) { _ in selected.removeAll() }
        }
    }

    private var connection: some View {
        Section("车辆连接") {
            Text(vehicle.status)
            if let progress = vehicle.progress {
                ProgressView(value: progress) { Text("固件写入") } currentValueLabel: {
                    Text("\(Int(progress * 100))%")
                }
            }
            if vehicle.connected {
                if !vehicle.maskedSerial.isEmpty { LabeledContent("仪表序列号", value: vehicle.maskedSerial) }
                if let code = vehicle.modelCode {
                    LabeledContent("车型", value: VehicleModel.label(for: code) ?? code)
                }
                if vehicle.identified && !vehicle.authenticated {
                    Button("开始临时配对") { vehicle.pair() }.disabled(vehicle.busy)
                }
                Button("断开连接") { vehicle.disconnect() }.disabled(vehicle.busy)
            } else {
                if vehicle.scanning {
                    Button("停止扫描") { vehicle.stopScan() }
                } else {
                    Button("扫描九号仪表") { vehicle.scan(all: false) }.disabled(vehicle.busy)
                    Button("无过滤扫描") { vehicle.scan(all: true) }.disabled(vehicle.busy)
                }
                ForEach(vehicle.devices.sorted(by: { $0.rssi > $1.rssi })) { device in
                    Button {
                        vehicle.connect(device)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(VehicleModel.label(for: device.name) ?? (device.name.isEmpty ? "未命名 BLE 设备" : device.name))
                            Text("\(device.rssi) dBm · \(device.id.uuidString.prefix(8))")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(device.name.isEmpty)
                }
            }
        }
    }

    private var firmwareProfile: some View {
        Section("固件型号") {
            Picker("型号", selection: $profile) {
                Text("请选择").tag(nil as FirmwareProfile?)
                ForEach(FirmwareProfile.allCases) { option in
                    Text(option.rawValue).tag(Optional(option))
                }
            }
            .disabled(vehicle.busy)
            if profile == .mzMix2024 {
                Picker("时间电压方案", selection: $profileV2) {
                    Text("V1").tag(false)
                    Text("V2").tag(true)
                }
                .disabled(vehicle.busy)
            }
            if vehicle.modelCode == "26DA" {
                Text("Fz1 60 上游暂无内置固件").foregroundStyle(.secondary)
            }
        }
    }

    private var lights: some View {
        Section("RGB 灯条") {
            ColorPicker("两侧颜色", selection: $light, supportsOpacity: false)
            HStack {
                Text("亮度")
                Slider(value: $brightness, in: 0...1)
            }
            HStack {
                ForEach(presets.indices, id: \.self) { index in
                    Button(presets[index].0) { light = presets[index].1 }.buttonStyle(.borderless)
                }
            }
            Button("应用到两侧灯条") {
                var red: CGFloat = 0
                var green: CGFloat = 0
                var blue: CGFloat = 0
                var alpha: CGFloat = 0
                guard UIColor(light).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return }
                let colors = [red, green, blue].map { UInt8((min(1, max(0, $0)) * brightness * 255).rounded()) }
                vehicle.setLights(colors + [colors.allSatisfy { $0 == 255 } ? 255 : 0])
            }
            .disabled(!vehicle.authenticated || vehicle.busy)
        }
    }

    private func firmwareSection(_ board: Board) -> some View {
        let assets = FirmwareAsset.all.filter {
            $0.board == board && $0.profile == profile &&
                !(profileV2 ? $0.title.hasSuffix("V1") : $0.title.hasSuffix("V2"))
        }
        let target = profile?.target(for: board) ?? board.title
        return Section {
            if assets.isEmpty {
                Text("暂无内置固件").foregroundStyle(.secondary)
            }
            ForEach(assets) { asset in
                Button {
                    do { confirmation = Confirmation(firmware: try asset.load(), target: target) }
                    catch { vehicle.report(error.localizedDescription) }
                } label: {
                    VStack(alignment: .leading) {
                        Text(asset.title)
                        if asset.thirdParty {
                            Text("第三方用户上传固件").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(!vehicle.authenticated || vehicle.busy || !vehicle.canWrite(asset.profile))
            }
            if board == .dis || !assets.isEmpty {
                Button("选择 \(board.title) 自定义固件") {
                    importBoard = board
                    importing = true
                }
                .disabled(vehicle.busy)
                if let firmware = selected[board] {
                    Text(firmware.name).font(.callout)
                    Text(firmware.label).font(.caption).foregroundStyle(.secondary)
                    Button("写入所选 \(board.title) 固件") {
                        let confirmedTarget = firmware.asset?.profile.target(for: board) ?? target
                        confirmation = Confirmation(firmware: firmware, target: confirmedTarget)
                    }
                    .disabled(!vehicle.authenticated || vehicle.busy ||
                              (firmware.asset.map { !vehicle.canWrite($0.profile) } ?? false))
                }
            }
        } header: {
            Text(profile == nil ? board.title : "\(board.title) · \(target)")
        }
    }

    private var diagnostics: some View {
        Section("诊断日志") {
            let log = vehicle.logs.joined(separator: "\n")
            Text(log).font(.caption.monospaced()).textSelection(.enabled)
            ShareLink(item: log) { Label("分享日志", systemImage: "square.and.arrow.up") }
                .disabled(log.isEmpty)
        }
    }
}

private struct Confirmation: Identifiable {
    let id = UUID()
    let firmware: Firmware
    let target: String
}

private struct ConfirmFlash: View {
    @Environment(\.dismiss) private var dismiss
    @State private var reviewed = false
    let firmware: Firmware
    let target: String
    let write: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                LabeledContent("目标板", value: firmware.board.title + " · " + target)
                if firmware.asset?.thirdParty == true {
                    Text("第三方用户上传固件").foregroundStyle(.secondary)
                }
                Text(firmware.name)
                LabeledContent("文件大小", value: "\(firmware.data.count) 字节")
                Text(firmware.hash).font(.caption.monospaced())
                Text("请确认板卡与固件匹配。写入期间保持仪表上电和蓝牙连接。")
                if reviewed {
                    Button("最终确认并写入", role: .destructive, action: write)
                } else {
                    Button("继续核对并确认") { reviewed = true }
                }
            }
            .navigationTitle(reviewed ? "最终确认" : "确认固件")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}
