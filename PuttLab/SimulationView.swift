import SwiftUI
import PuttLabCore

struct SimulationView: View {
    @ObservedObject var vm: PuttLabViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Simulation mode (works on simulator).")
                .font(.footnote)
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button("Perfect 10ft") { vm.runSimulation(.perfect10ft) }
                Button("Open-face (away) 10ft") { vm.runSimulation(.openFaceAway10ft) }
            }

            Text("State: \(vm.state.rawValue)")
            Text("Status: \(vm.statusText)")

            if let m = vm.lastMetrics {
                MetricsView(metrics: m)
            } else {
                Text("Run a simulation to see metrics.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(.thinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
