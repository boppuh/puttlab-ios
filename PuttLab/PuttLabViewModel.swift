import Foundation
import SwiftUI
import PuttLabCore
import PuttLabVision

@MainActor
final class PuttLabViewModel: ObservableObject {

    enum Mode: Hashable {
        case live
        case simulation
    }

    @Published var mode: Mode = .simulation

    @Published var state: PuttLabState = .off
    @Published var statusText: String = "Idle"
    @Published var lastMetrics: PuttLabMetrics?

    @Published var config = PuttLabConfig()

    // Live camera
    private var camera: PuttLabCameraController?
    private let engine = PuttLabSessionEngine()

    // FPS estimate
    private var lastT: Double?
    private var fpsEMA: Double = 60.0

    func startPreview() {
        engine.startPreview()
        state = engine.state
        statusText = "Previewing..."
        lastMetrics = nil

        if camera == nil {
            let cam = PuttLabCameraController(detector: ThresholdBallDetector())
            cam.onObservation = { [weak self] obs in
                guard let self else { return }
                Task { @MainActor in
                    self.handleObservation(obs)
                }
            }
            cam.onRuntimeError = { [weak self] msg in
                Task { @MainActor in
                    self?.statusText = "Camera error: \(msg)"
                    self?.state = .error
                }
            }
            camera = cam
        }

        camera?.start()
    }

    func arm() {
        engine.arm()
        state = engine.state
        statusText = "Armed: waiting for motion..."
    }

    func stop() {
        camera?.stop()
        engine.stop()
        state = engine.state
        statusText = "Stopped"
    }

    private func handleObservation(_ obs: BallObservation?) {
        // FPS from timestamps
        if let t = obs?.t, let last = lastT {
            let dt = max(1e-6, t - last)
            let inst = 1.0 / dt
            fpsEMA = 0.15 * inst + 0.85 * fpsEMA
        }
        if let t = obs?.t { lastT = t }

        engine.config = config
        engine.process(observation: obs, fps: fpsEMA)

        state = engine.state
        if engine.state == .results {
            lastMetrics = engine.lastMetrics
            statusText = "Done"
        } else if engine.state == .capturing {
            statusText = "Capturing..."
        } else if engine.state == .armed {
            statusText = "Armed"
        } else if engine.state == .preview || engine.state == .acquire {
            statusText = "Lock ball then Arm"
        } else if engine.state == .error {
            statusText = "Error"
        }
    }

    func runSimulation(_ scenario: PuttLabSimScenario) {
        engine.stop()
        engine.startPreview()
        engine.arm()

        let obs = PuttLabSimulation.generateObservations(
            scenario: scenario,
            fps: 60.0,
            frameWidthPx: 1280.0,
            frameHeightPx: 720.0,
            baselineRadiusPx: 8.0
        )

        for o in obs {
            engine.process(observation: o, fps: 60.0)
        }

        state = engine.state
        lastMetrics = engine.lastMetrics
        statusText = "Sim complete"
    }
}
