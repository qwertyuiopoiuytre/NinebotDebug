import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main
struct NinebotDebugApp: App {
    var body: some Scene {
        WindowGroup { Dashboard() }
    }
}

private struct Dashboard: View {
    @StateObject private var vehicle = Vehicle()
    @State private var selected: [Board: Firmware] = [:]
    @State private var importBoard: Board?
    @State private var importing = false
    @State private var confirmation: Confirmation?
    @State private var profileV2 = false
    @State private var light = Color.white
    @State private var brightness = 1.0
    private let presets: [(String, Color)] = [("白", .white), ("红", .red), ("绿", .green), ("蓝", .blue), ("关闭", .black)]

    var body: some View {
        NavigationStack {
            List {
                connection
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
                ConfirmFlash(firmware: request.firmware) {
                    confirmation = nil
                    vehicle.flash(request.firmware)
                }
            }
            .onChange(of: vehicle.progress) { progress in
                UIApplication.shared.isIdleTimerDisabled = progress.map { $0 < 1 } ?? false
            }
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
                if vehicle.identified && !vehicle.authenticated {
                    Button("开始临时配对") { vehicle.pair() }.disabled(vehicle.busy)
                    Button("使用本机缓存密钥认证") { vehicle.login() }.disabled(vehicle.busy || !vehicle.cached)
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
                            Text(device.name.isEmpty ? "未命名 BLE 设备" : device.name)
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
        Section {
            if board == .dis {
                Picker("固件版本", selection: $profileV2) {
                    Text("MZMIX2024").tag(false)
                    Text("未测试固件").tag(true)
                }
                .disabled(vehicle.busy)
            }
            ForEach(FirmwareAsset.all.filter {
                $0.board == board && !(profileV2 ? $0.title.hasSuffix("V1") : $0.title.hasSuffix("V2"))
            }) { asset in
                Button(asset.title) {
                    do { confirmation = Confirmation(firmware: try asset.load()) }
                    catch { vehicle.report(error.localizedDescription) }
                }
                .disabled(!vehicle.authenticated || vehicle.busy)
            }
            Button("选择 \(board.title) 自定义固件") {
                importBoard = board
                importing = true
            }
            .disabled(vehicle.busy)
            if let firmware = selected[board] {
                Text(firmware.name).font(.callout)
                Text(firmware.label).font(.caption).foregroundStyle(.secondary)
                Button("写入所选 \(board.title) 固件") {
                    confirmation = Confirmation(firmware: firmware)
                }
                .disabled(!vehicle.authenticated || vehicle.busy)
            }
        } header: {
            Text("\(board.title) · \(board.target)")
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
}

private struct ConfirmFlash: View {
    @Environment(\.dismiss) private var dismiss
    @State private var reviewed = false
    let firmware: Firmware
    let write: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                LabeledContent("目标板", value: firmware.board.title + " · " + firmware.board.target)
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
