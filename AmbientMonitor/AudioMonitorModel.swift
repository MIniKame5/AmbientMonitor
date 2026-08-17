import AVFoundation
import Foundation
import SwiftUI

struct AudioDevice: Identifiable, Hashable {
    let id: String
    let name: String
    let channels: Int
}

@MainActor
final class AudioMonitorModel: ObservableObject {
    @Published var isOn = false
    @Published var gainDB: Double = -24
    @Published var inputs: [AudioDevice] = []
    @Published var outputs: [AudioDevice] = []
    @Published var selectedInput = ""
    @Published var selectedOutput = ""
    @Published var statusMessage = "外音はOFFです"
    @Published var microphoneDenied = false
    @Published var sampleRate = 0.0
    @Published var bufferFrames: UInt32 = 0
    @Published var estimatedLatency = 0.0
    @Published var xruns: UInt64 = 0
    @Published var inputLevel: Float = 0
    @Published var activeInput = "—"
    @Published var activeOutput = "—"

    private let engine = AMAudioEngine()
    private var timer: Timer?

    init() {
        refreshDevices()
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshStatus() }
        }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                guard !granted else { return }
                Task { @MainActor in self?.permissionWasDenied() }
            }
        }
    }

    func refreshDevices() {
        inputs = engine.inputDevices().compactMap(Self.device)
        outputs = engine.outputDevices().compactMap(Self.device)
        let oldInput = selectedInput, oldOutput = selectedOutput
        selectedInput = inputs.contains(where: { $0.id == oldInput }) ? oldInput : (engine.builtInMicrophoneUID() ?? inputs.first?.id ?? "")
        selectedOutput = outputs.contains(where: { $0.id == oldOutput }) ? oldOutput : (engine.defaultOutputUID() ?? outputs.first?.id ?? "")
        if isOn && (!inputs.contains(where: { $0.id == selectedInput }) || !outputs.contains(where: { $0.id == selectedOutput })) {
            stop(reason: "選択した音声デバイスが切断されたため、安全に停止しました。")
        }
    }

    private static func device(_ raw: [AnyHashable: Any]) -> AudioDevice? {
        guard let uid = raw["uid"] as? String, let name = raw["name"] as? String else { return nil }
        return AudioDevice(id: uid, name: name, channels: (raw["channels"] as? NSNumber)?.intValue ?? 0)
    }

    func toggle() {
        isOn ? stop(reason: "外音はOFFです") : requestPermissionAndStart()
    }

    func gainChanged() { engine.setGainDB(Float(gainDB)) }

    func selectionChanged() {
        guard isOn else { return }
        stop(reason: "デバイスが変更されました。安全のためOFFにしました。")
    }

    private func requestPermissionAndStart() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: start()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor in granted ? self?.start() : self?.permissionWasDenied() }
            }
        default: permissionWasDenied()
        }
    }

    private func permissionWasDenied() {
        microphoneDenied = true
        statusMessage = "マイクが許可されていません。システム設定 ＞ プライバシーとセキュリティ ＞ マイクで許可してください。"
        isOn = false
    }

    private func start() {
        microphoneDenied = false
        guard !selectedInput.isEmpty, !selectedOutput.isEmpty else { statusMessage = "入力または出力デバイスがありません。"; return }
        if engine.isSpeakerOutputUID(selectedOutput) {
            statusMessage = "スピーカーへの出力は安全のため開始できません。イヤホンまたはDACを選択してください。"
            return
        }
        do {
            try engine.start(withInputUID: selectedInput, outputUID: selectedOutput, gainDB: Float(gainDB))
            isOn = true
            statusMessage = "外音モニター動作中"
        } catch {
            isOn = false
            statusMessage = error.localizedDescription
        }
    }

    func stop(reason: String) {
        engine.stop(); isOn = false; statusMessage = reason; refreshStatus()
    }

    private func refreshStatus() {
        if isOn && !engine.running { isOn = false; statusMessage = "音声デバイスが切断されたため、安全に停止しました。"; refreshDevices() }
        sampleRate = engine.sampleRate
        bufferFrames = engine.bufferFrames
        estimatedLatency = engine.estimatedLatencyMilliseconds
        xruns = engine.xrunCount
        inputLevel = engine.inputLevel
        activeInput = engine.activeInputName
        activeOutput = engine.activeOutputName
    }
}
