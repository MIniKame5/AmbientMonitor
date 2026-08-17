import Foundation
import SwiftUI

@main
struct AmbientMonitorApp: App {
    init() {
        if CommandLine.arguments.contains("--probe") {
            let engine = AMAudioEngine()
            let report: [String: Any] = [
                "inputs": engine.inputDevices(),
                "outputs": engine.outputDevices(),
                "defaultInputUID": engine.defaultInputUID() ?? "",
                "defaultOutputUID": engine.defaultOutputUID() ?? "",
                "builtInMicrophoneUID": engine.builtInMicrophoneUID() ?? ""
            ]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]),
               let text = String(data: data, encoding: .utf8) { FileHandle.standardOutput.write(Data(text.utf8)) }
            exit(0)
        }
        if CommandLine.arguments.contains("--self-test") {
            let engine = AMAudioEngine()
            let requestedInput = CommandLine.arguments
                .first(where: { $0.hasPrefix("--input-uid=") })?
                .replacingOccurrences(of: "--input-uid=", with: "")
            guard let input = requestedInput ?? engine.builtInMicrophoneUID(), let output = engine.defaultOutputUID(), !engine.isSpeakerOutputUID(output) else {
                FileHandle.standardError.write(Data("SELF_TEST_BLOCKED: 安全な入力・イヤホン出力が見つかりません。\n".utf8)); exit(2)
            }
            if let speaker = engine.outputDevices().compactMap({ $0["uid"] as? String }).first(where: engine.isSpeakerOutputUID) {
                do {
                    try engine.start(withInputUID: input, outputUID: speaker, gainDB: -48)
                    engine.stop()
                    FileHandle.standardError.write(Data("SELF_TEST_FAILED: 内蔵スピーカーへの出力が拒否されませんでした。\n".utf8)); exit(4)
                } catch { /* Expected safety refusal. */ }
            }
            var totalXRuns: UInt64 = 0
            do {
                for _ in 0..<5 {
                    try engine.start(withInputUID: input, outputUID: output, gainDB: -48)
                    Thread.sleep(forTimeInterval: 0.35)
                    totalXRuns += engine.xrunCount
                    engine.stop()
                }
                try engine.start(withInputUID: input, outputUID: output, gainDB: -48)
                let continuousTestSeconds = CommandLine.arguments.contains("--long-self-test") ? 180.0 : 30.0
                let end = Date().addingTimeInterval(continuousTestSeconds)
                var peak: Float = 0
                while Date() < end {
                    peak = max(peak, engine.inputLevel)
                    Thread.sleep(forTimeInterval: 0.05)
                }
                totalXRuns += engine.xrunCount
                let latency = String(format: "%.2f", engine.estimatedLatencyMilliseconds)
                let result = "SELF_TEST_OK sampleRate=\(Int(engine.sampleRate)) bufferFrames=\(engine.bufferFrames) estimatedLatencyMS=\(latency) xruns=\(totalXRuns) inputPeak=\(String(format: "%.5f", peak)) input=\(engine.activeInputName) output=\(engine.activeOutputName)\n"
                engine.stop()
                FileHandle.standardOutput.write(Data(result.utf8)); exit(totalXRuns == 0 ? 0 : 3)
            } catch {
                engine.stop()
                FileHandle.standardError.write(Data("SELF_TEST_FAILED: \(error.localizedDescription)\n".utf8)); exit(1)
            }
        }
    }

    var body: some Scene {
        WindowGroup { ContentView() }
            .windowResizability(.contentSize)
    }
}
