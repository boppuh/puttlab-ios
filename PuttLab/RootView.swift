import SwiftUI
import PuttLabCore
import PuttLabVision

struct RootView: View {
    @StateObject private var vm = PuttLabViewModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("PuttLab (iOS Demo)")
                    .font(.title2)
                    .bold()

                Picker("Mode", selection: $vm.mode) {
                    Text("Live").tag(PuttLabViewModel.Mode.live)
                    Text("Simulation").tag(PuttLabViewModel.Mode.simulation)
                }
                .pickerStyle(.segmented)

                if vm.mode == .live {
                    LivePuttView(vm: vm)
                } else {
                    SimulationView(vm: vm)
                }
            }
            .padding()
            .navigationTitle("PuttLab")
        }
    }
}
