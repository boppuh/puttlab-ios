# PuttLab — Architecture Summary

## Executive Summary

PuttLab is a real-time golf putt analysis app for iOS (~1,400 LOC Swift across two repos). It uses the device's rear camera to track a golf ball, detect when a putt begins, capture the trajectory, and compute putting metrics.

Two repos compose the full system:
- **`~/dev/PuttLab`** — iOS application target (UI layer, 408 LOC)
- **`~/dev/puttlab_ios_starter/PuttLabKit`** — Local Swift package library (core engine, 995 LOC)

**Architectural style:** Layered pipeline with an event-driven state machine and protocol-based extension points.

**Key strengths:** Clean module separation, protocol-abstracted detector, immutable value types, deterministic simulation path for hardware-free testing.

**Key risks:** Placeholder ball detector (luma-threshold only), per-frame config sync at 60fps, minimal test coverage, no CI/CD.

---

## System Architecture Diagram

```
┌──────────────────────────────────────────────────────────────┐
│                        UI Layer (SwiftUI)                    │
│   RootView → LivePuttView / SimulationView → MetricsView    │
│                  PuttLabViewModel (@MainActor)               │
└─────────────────────────┬────────────────────────────────────┘
                          │  BallObservation (60fps, via Task)
┌─────────────────────────▼────────────────────────────────────┐
│                    PuttLabCore Library                       │
│   SessionEngine (8-state machine) ──► Analysis (metrics)    │
│                   Simulation (test data)                     │
└─────────────────────────▲────────────────────────────────────┘
                          │  BallObservation
┌─────────────────────────┴────────────────────────────────────┐
│                   PuttLabVision Library                      │
│   CameraController ──► ThresholdBallDetector ──► BallSmoother│
└──────────────────────────────────────────────────────────────┘
             ▲
             │  CVPixelBuffer (NV12) @ 60fps
      ┌──────┴──────┐
      │ AVFoundation │  (live mode only)
      │    Camera    │
      └─────────────┘
```

---

## Three-Tier Layer Breakdown

### Tier 1 — Vision Layer (`PuttLabVision`)
Responsible for turning raw camera frames into timestamped ball position observations.

- **`PuttLabCameraController`** — Configures AVCaptureSession at 60fps, receives `CMSampleBuffer` callbacks on a dedicated serial queue, orchestrates detection + smoothing, marshals results to MainActor.
- **`ThresholdBallDetector`** — Implements `BallDetector` protocol. Two-pass luma-threshold centroid algorithm. Placeholder/prototype quality.
- **`BallSmoother`** — Exponential moving average (alpha=0.35) applied to ball position and radius across frames.
- **`DetectorProtocol`** — `BallDetector` protocol decoupling detection algorithm from camera infrastructure. The designed extension point for future CoreML/Vision replacement.

### Tier 2 — Core Layer (`PuttLabCore`)
Pure logic: no UI, no AVFoundation, no external dependencies.

- **`SessionEngine`** — 8-state state machine driving the full capture lifecycle. Owns baseline locking, motion detection, capture timing, and analysis triggering.
- **`Analysis`** — Stateless enum of static functions computing all putt metrics (geometry, speed, depth) from a captured observation array.
- **`Types`** — All shared data contracts (`BallObservation`, `PuttLabMetrics`, `PuttLabConfig`, `PuttLabState`, etc.).
- **`Simulation`** — Generates deterministic synthetic `BallObservation` arrays for testing without hardware.

### Tier 3 — UI Layer (`PuttLab` app)
SwiftUI interface. No business logic; delegates entirely to PuttLabKit.

- **`PuttLabViewModel`** — `@MainActor ObservableObject` bridging the framework to the UI. Owns camera lifecycle, FPS tracking, config synchronization, and state publishing.
- **`RootView`** — Navigation host with mode picker (Live / Simulation).
- **`LivePuttView`** — Camera mode UI: Start Preview, Arm, Stop controls + live state display.
- **`SimulationView`** — Simulation mode UI: scenario buttons + state display.
- **`MetricsView`** — Read-only grid display of all `PuttLabMetrics` fields.

---

## State Machine

```
        startPreview()
             │
             ▼
          PREVIEW
             │  (first observation arrives)
             ▼
          ACQUIRE  ◄─── baseline accumulation loop
             │  (stable baseline locked + arm() called)
             ▼
           ARMED
             │  (motion detected for 3 consecutive frames)
             ▼
         CAPTURING ◄─── observation accumulation loop
             │  (speed < 1 in/s for 10 frames OR timeout 5s)
             ▼
         ANALYZING
             │  (metrics computed)
             ▼
          RESULTS
             │
             └──► ERROR  (on any failure)
```

---

## Key Runtime Flows

### Live Mode (Real Camera)
```
Camera → AVFoundation → CVPixelBuffer
  → ThresholdBallDetector.detect(pixelBuffer, hint)
  → BallSmoother.update(detection)
  → BallObservation
  → Task { @MainActor in } (thread bridge)
  → ViewModel.handleObservation(obs)
  → engine.process(obs, fps)
  → engine state transitions
  → @Published state/metrics
  → SwiftUI re-render
```

### Simulation Mode
```
User tap → ViewModel.runSimulation(scenario)
  → engine.stop() / startPreview() / arm()
  → Simulation.generateObservations()   // returns [BallObservation]
  → for obs in observations: engine.process(obs, fps=60)  // synchronous
  → @Published state/metrics → SwiftUI re-render
```

---

## Module Dependency Graph

```
PuttLab (App)
    └── PuttLabVision
            └── PuttLabCore
                    └── (no external deps)
    └── PuttLabCore (direct import for Simulation)
```

---

## Tech Stack

| Concern | Technology |
|---------|-----------|
| Language | Swift 5.9 |
| UI Framework | SwiftUI (iOS 16+) |
| Reactive State | `@ObservableObject` / `@Published` |
| Concurrency | Swift Concurrency (`@MainActor`, `Task`, `Sendable`) |
| Camera | AVFoundation (`AVCaptureSession`, `AVCaptureVideoDataOutput`) |
| Pixel Access | CoreVideo (`CVPixelBuffer`, NV12 luma plane) |
| Timestamps | `CACurrentMediaTime()` |
| Package Manager | Swift Package Manager (local package) |
| Build System | Xcode |
| Testing | Swift Testing framework + XCTest |
| CI/CD | None |
| Analytics/Logging | None |
| External APIs | None |

---

## Important Dependencies

| Dependency | Where Used | Purpose |
|------------|-----------|---------|
| AVFoundation | `PuttLabCameraController` | Camera session, frame delivery |
| CoreVideo | `ThresholdBallDetector` | Locking CVPixelBuffer for pixel access |
| CACurrentMediaTime | `PuttLabCameraController` | High-precision frame timestamps |
| Swift Concurrency | `PuttLabViewModel`, `PuttLabCameraController` | Thread-safe bridging |

**No external Swift packages.** The entire stack is self-contained.

---

## Major Risks

| Risk | Severity | Location |
|------|----------|---------|
| Placeholder detector (luma-threshold fails in real conditions) | High | `ThresholdBallDetector.swift` |
| Per-frame config sync on main thread at 60fps | Medium | `PuttLabViewModel.handleObservation()` |
| `Task { @MainActor in }` created per frame — ordering not guaranteed | Medium | `PuttLabCameraController.captureOutput()` |
| `SessionEngine` mixes 4+ concerns; hard to unit test | Medium | `SessionEngine.swift` |
| Depth metric is camera-relative proxy, not absolute | Medium | `Analysis.swift` |
| Minimal test coverage | Medium | All test files |
| `@unchecked Sendable` on BallSmoother | Low-Medium | `BallSmoother.swift` |
| `BallObservation.trackId` always 1 (dead infrastructure) | Low | `Types.swift` |
| No observability (no logging, crash reporting, metrics) | Low | Global |
