import SwiftUI
import PuttLabCore

struct LivePuttView: View {
    @ObservedObject var vm: PuttLabViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Live mode runs on a real iPhone. The simulator won't provide camera frames.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button("Start Preview") { vm.startPreview() }
                Button("Arm") { vm.arm() }
                Button("Stop") { vm.stop() }
            }

            statusPanel

            if let m = vm.lastMetrics {
                MetricsView(metrics: m)
            } else {
                Text("No results yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            configPanel
        }
    }

    private var statusPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("State: \(vm.state.rawValue)")
            Text("Status: \(vm.statusText)")
        }
        .padding(10)
        .background(.thinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var configPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Config (demo)")
                .font(.headline)

            HStack {
                Text("Camera distance (in):")
                Spacer()
                TextField("12", value: $vm.config.cameraDistanceIn, format: .number)
                    .keyboardType(.decimalPad)
                    .frame(width: 90)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Text("Depth threshold (%):")
                Spacer()
                TextField("2", value: Binding(
                    get: { vm.config.depthRatioThreshold * 100.0 },
                    set: { vm.config.depthRatioThreshold = $0 / 100.0 }
                ), format: .number)
                .keyboardType(.decimalPad)
                .frame(width: 90)
                .textFieldStyle(.roundedBorder)
            }
        }
        .padding(10)
        .background(.thinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
