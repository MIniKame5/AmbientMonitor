import SwiftUI

struct ContentView: View {
    @StateObject private var model = AudioMonitorModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("AmbientMonitor").font(.title2.bold())
                Spacer()
                Circle().fill(model.isOn ? .green : .secondary).frame(width: 10, height: 10)
            }

            Button(action: model.toggle) {
                Text(model.isOn ? "外音 ON" : "外音 OFF")
                    .font(.system(size: 28, weight: .bold))
                    .frame(maxWidth: .infinity).padding(.vertical, 18)
            }
            .buttonStyle(.borderedProminent)
            .tint(model.isOn ? .green : .gray)

            VStack(alignment: .leading, spacing: 6) {
                HStack { Text("外音量"); Spacer(); Text(String(format: "%+.0f dB", model.gainDB)).monospacedDigit() }
                Slider(value: $model.gainDB, in: -48 ... 18, step: 1).onChange(of: model.gainDB) { _, _ in model.gainChanged() }
            }

            devicePicker("入力", selection: $model.selectedInput, devices: model.inputs)
            devicePicker("出力", selection: $model.selectedOutput, devices: model.outputs)

            Text(model.statusMessage).font(.callout).foregroundStyle(model.microphoneDenied ? .red : .secondary).fixedSize(horizontal: false, vertical: true)

            Divider()
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                statusRow("sample rate", model.sampleRate > 0 ? String(format: "%.0f Hz", model.sampleRate) : "—")
                statusRow("buffer frames", model.bufferFrames > 0 ? "\(model.bufferFrames)" : "—")
                statusRow("推定レイテンシー", model.estimatedLatency > 0 ? String(format: "%.1f ms", model.estimatedLatency) : "—")
                statusRow("xrun数", "\(model.xruns)")
                GridRow { Text("入力レベル").foregroundStyle(.secondary); ProgressView(value: min(Double(model.inputLevel) * 4, 1)).frame(width: 150) }
                statusRow("使用中の入力", model.activeInput)
                statusRow("使用中の出力", model.activeOutput)
            }.font(.caption)
        }
        .padding(24).frame(width: 460)
        .onDisappear { model.stop(reason: "外音はOFFです") }
    }

    private func devicePicker(_ title: String, selection: Binding<String>, devices: [AudioDevice]) -> some View {
        Picker(title, selection: selection) {
            ForEach(devices) { device in Text(device.name).tag(device.id) }
        }
        .onChange(of: selection.wrappedValue) { _, _ in model.selectionChanged() }
    }

    private func statusRow(_ name: String, _ value: String) -> some View {
        GridRow { Text(name).foregroundStyle(.secondary); Text(value).lineLimit(1).truncationMode(.middle) }
    }
}
