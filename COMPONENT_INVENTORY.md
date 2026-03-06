# PuttLab — Component Inventory

## Summary

| Repo | Module | LOC | Files |
|------|--------|-----|-------|
| `PuttLab` | App (UI) | 408 | 6 Swift |
| `puttlab_ios_starter/PuttLabKit` | PuttLabCore | 536 | 4 Swift |
| `puttlab_ios_starter/PuttLabKit` | PuttLabVision | 367 | 5 Swift |
| Both | Tests | 154 | 4 Swift |
| **Total** | | **~1,465** | **19 Swift** |

---

## Component Detail Table

| Component | File(s) | Purpose | Depends On | Depended On By | Centrality | Risk Level |
|-----------|---------|---------|------------|----------------|------------|------------|
| **PuttLabApp** | `PuttLab/PuttLabApp.swift` (10 LOC) | App entry point; creates `WindowGroup { RootView() }` | `RootView` | OS launcher | Peripheral | Low |
| **RootView** | `PuttLab/RootView.swift` (31 LOC) | Navigation host; mode picker (Live/Simulation); owns the single `PuttLabViewModel` via `@StateObject` | `PuttLabViewModel`, `LivePuttView`, `SimulationView` | `PuttLabApp` | Central (composition root) | Low |
| **LivePuttView** | `PuttLab/LivePuttView.swift` (73 LOC) | Camera mode UI; Start Preview / Arm / Stop buttons; config text fields; delegates all logic to ViewModel | `PuttLabViewModel`, `MetricsView` | `RootView` | Peripheral | Low |
| **SimulationView** | `PuttLab/SimulationView.swift` (33 LOC) | Simulation mode UI; two scenario buttons; delegates to ViewModel | `PuttLabViewModel`, `MetricsView` | `RootView` | Peripheral | Low |
| **MetricsView** | `PuttLab/MetricsView.swift` (53 LOC) | Read-only Grid display of all `PuttLabMetrics` fields; pure view, no state mutation | `PuttLabMetrics` (type only) | `LivePuttView`, `SimulationView` | Peripheral | **Safest to modify** |
| **PuttLabViewModel** | `PuttLab/PuttLabViewModel.swift` (117 LOC) | `@MainActor ObservableObject` bridging framework ↔ UI; owns camera lifecycle, FPS tracking, config sync, state publishing | `PuttLabCameraController`, `PuttLabSessionEngine`, `PuttLabSimulation` | All Views | **Central / Critical seam** | High |
| **SessionEngine** | `PuttLabCore/SessionEngine.swift` (237 LOC) | 8-state putt capture state machine; owns baseline locking, motion detection, capture timing, finishCapture | `Types`, `Analysis` | `PuttLabViewModel`, Tests | **Critical** | **High** |
| **Analysis** | `PuttLabCore/Analysis.swift` (171 LOC) | Stateless metrics computation (static enum); geometry, speed, depth, quality | `Types` | `SessionEngine` | Central | Medium |
| **Types** | `PuttLabCore/Types.swift` (135 LOC) | All shared data contracts: `BallObservation`, `PuttLabMetrics`, `PuttLabConfig`, `PuttLabState`, `DepthMotion`, `PuttLabQuality` | Nothing | **Everything** | **Critical contract layer** | **Critical — change breaks everything** |
| **Simulation** | `PuttLabCore/Simulation.swift` (93 LOC) | Generates deterministic synthetic `[BallObservation]` for two scenarios; easing function; no side effects | `Types` | `PuttLabViewModel`, Tests | Peripheral | **Safest to extend** |
| **PuttLabCameraController** | `PuttLabVision/PuttLabCameraController.swift` (129 LOC) | AVFoundation camera session management; per-frame detection + smoothing pipeline; thread bridge to MainActor | `AVFoundation`, `BallDetector`, `BallSmoother`, `Types` | `PuttLabViewModel` | Central | **High — threading boundary** |
| **ThresholdBallDetector** | `PuttLabVision/ThresholdBallDetector.swift` (112 LOC) | Implements `BallDetector`; 2-pass luma-threshold centroid detection; **prototype quality** | CoreVideo (`CVPixelBuffer`) | `PuttLabCameraController` | Central (only detector) | **High — fragile in real conditions** |
| **BallSmoother** | `PuttLabVision/BallSmoother.swift` (33 LOC) | Exponential moving average (alpha=0.35) on ball cx, cy, r across frames; resets on lost track | Nothing | `PuttLabCameraController` | Support | **Safest to modify** |
| **DetectorProtocol** | `PuttLabVision/DetectorProtocol.swift` (6 LOC) | `BallDetector` protocol: `detect(pixelBuffer:, hint:) -> BallDetection?`; designed extension point | `CVPixelBuffer` | `PuttLabCameraController`, any future detectors | Interface boundary | Medium |
| **VisionTypes** | `PuttLabVision/VisionTypes.swift` (16 LOC) | `BallDetection` struct (cxPx, cyPx, rPx, confidence); internal vision-layer type | Nothing | `BallSmoother`, `ThresholdBallDetector`, `CameraController` | Support | Low |

---

## Types Defined in `Types.swift`

| Type | Kind | Key Fields | Purpose |
|------|------|-----------|---------|
| `PuttLabState` | enum (8 cases) | off, preview, acquire, armed, capturing, analyzing, results, error | State machine states |
| `DepthMotion` | enum (4 cases) | towardCamera, awayFromCamera, neutral, unknown | Depth classification |
| `PuttLabSimScenario` | enum (2 cases) | perfect10ft, openFaceAway10ft | Simulation test cases |
| `PuttLabConfig` | struct (Sendable, Codable) | 12 configurable parameters | All tunable thresholds and constants |
| `BallObservation` | struct (Sendable, Codable, Equatable) | t, cxPx, cyPx, rPx, confidence, trackId | Single frame detection result |
| `PuttLabQuality` | struct (Sendable, Codable) | baselineLocked, baselineFrames, trackingCoverage, depthConfidence | Capture quality metadata |
| `PuttLabMetrics` | struct (Sendable, Codable) | 14 metric fields + quality | Final analysis output |

---

## Key `PuttLabConfig` Parameters

| Parameter | Default | Effect |
|-----------|---------|--------|
| `ballDiameterIn` | 1.68 in | Calibration anchor for scale lock |
| `baselineSeconds` | 0.60 s | Rolling window for baseline buffer |
| `stableMinSeconds` | 0.12 s | Minimum stable duration to lock baseline |
| `minBaselineDetections` | 8 frames | Minimum frames before lock |
| `motionThresholdBallDiamFrac` | 0.03 | 3% of ball diameter = motion threshold (pixels) |
| `motionConsecutiveFrames` | 3 | Consecutive frames above threshold to trigger capture |
| `stopSpeedInPerSec` | 1.0 in/s | Speed below which ball is "stopped" |
| `stopConsecutiveFrames` | 10 | Consecutive slow frames before capture ends |
| `maxCaptureSeconds` | 5.0 s | Safety timeout for capture |
| `cameraDistanceIn` | 12.0 in | Camera-to-green distance for depth calculation |
| `depthRatioThreshold` | 0.02 (2%) | Min radius change to classify depth motion |

---

## Threading Model

| Component | Thread | Mechanism |
|-----------|--------|-----------|
| `PuttLabCameraController` | `puttlab.camera.queue` (serial) | `DispatchQueue` |
| `captureOutput()` callback | `puttlab.camera.queue` | AVFoundation callback |
| `ThresholdBallDetector` | Camera queue (caller's) | No internal threading |
| `BallSmoother` | Camera queue (caller's) | `@unchecked Sendable` |
| `onObservation` callback delivery | MainActor | `Task { @MainActor in ... }` per frame |
| `PuttLabViewModel` | MainActor | `@MainActor final class` |
| `SessionEngine` | MainActor (by convention) | No actor annotation |
| SwiftUI Views | MainThread | Standard SwiftUI |

---

## Data Type Flow

```
CVPixelBuffer (NV12, raw camera frame)
    ↓  [ThresholdBallDetector.detect()]
BallDetection  (cxPx, cyPx, rPx, confidence)   // vision-layer internal
    ↓  [BallSmoother.update()]
BallDetection  (smoothed)
    ↓  [CameraController wrapping]
BallObservation  (t, cxPx, cyPx, rPx, confidence, trackId)   // shared contract
    ↓  [SessionEngine.process()]
PuttLabState + baseline state updates
    ↓  [Analysis.computeMetrics() on finishCapture]
PuttLabMetrics  (rollDistanceIn, peakSpeedInPerSec, launchDirectionDeg, ...)
    ↓  [ViewModel publishes]
SwiftUI view re-render → MetricsView display
```

---

## Test Coverage

| Test File | Framework | Real Tests | Notes |
|-----------|-----------|-----------|-------|
| `PuttLabCoreTests.swift` (63 LOC) | Swift Testing | **2** integration tests | Tests full simulation → results flow; only meaningful tests |
| `PuttLabTests.swift` (17 LOC) | Swift Testing | **0** | Placeholder only |
| `PuttLabUITests.swift` (41 LOC) | XCTest | **0** | Template only |
| `PuttLabUITestsLaunchTests.swift` (33 LOC) | XCTest | 1 launch performance | Boilerplate |

**Coverage gaps:** Baseline stability logic, motion detection threshold, capture stop conditions, Analysis helper functions, error states, config edge cases.
