# PuttLab — Refactor Notes

---

## Recommended Order of Attack

**Rule:** Do not modify any core logic before adding tests that exercise it.

```
1. Add unit tests for SessionEngine (prerequisite for everything else)
2. Extract hardcoded constants into PuttLabConfig / VisionConfig
3. Fix config-per-frame sync
4. Add actor isolation to SessionEngine
5. Replace ThresholdBallDetector (behind existing protocol)
6. Fix simulation/live arm() asymmetry
7. Improve depth measurement
8. Decompose SessionEngine (only if codebase grows significantly)
```

---

## Quick Wins (Low Risk, High Value)

### QW-1: Extract hardcoded vision constants into config
**Problem:** `BallSmoother.alpha = 0.35` and `CameraController.lostBufferFrames = 30` are baked into source code. They can't be tuned without editing library code, and they can't be varied in tests.

**Files:** `BallSmoother.swift`, `PuttLabCameraController.swift`

**Fix:**
```swift
// Option A: Add to PuttLabConfig
public var ballSmootherAlpha: Double = 0.35
public var cameraLostBufferFrames: Int = 30

// Option B: Separate VisionConfig struct passed to CameraController init
```

**Risk:** Low. No behavior change, just parameterization.

---

### QW-2: Fix config-per-frame sync
**Problem:** In `PuttLabViewModel.handleObservation()`, `engine.config = config` runs on every frame at 60fps. This is unnecessary mutation — config rarely changes — and adds work on the main thread per frame.

**File:** `PuttLab/PuttLabViewModel.swift`

**Fix:**
```swift
// In PuttLabViewModel, add a didSet or Combine sink on config:
var config: PuttLabConfig = PuttLabConfig() {
    didSet { engine.config = config }
}

// Remove from handleObservation()
```

**Risk:** Low. Behavior is equivalent; config changes still propagate before the next frame starts.

---

### QW-3: Add meaningful unit tests before any refactoring
**Problem:** `PuttLabTests.swift` is a placeholder. Only 2 integration tests exist in `PuttLabCoreTests.swift`. There are zero tests for:
- Baseline stability conditions (edge cases)
- Motion detection threshold
- Capture stop logic
- Analysis helper functions individually
- Error states

**Files:** `PuttLabTests/PuttLabTests.swift`, `puttlab_ios_starter/PuttLabKit/Tests/PuttLabCoreTests/PuttLabCoreTests.swift`

**Suggested test cases:**
```swift
// Baseline stability
testBaselineRequiresMinDetections()       // < 8 frames → not stable
testBaselineRequiresMinDuration()         // < 0.12s → not stable
testBaselineRejectsUnstablePosition()     // moving ball → not locked
testBaselineLocksOnStableBall()           // happy path

// Motion detection
testNoMotionWhenBelowThreshold()          // d < 3% diameter → no trigger
testMotionRequiresConsecutiveFrames()     // 2 frames not enough

// Capture stop
testCaptureStopsOnLowSpeed()             // below 1 in/s for 10 frames
testCaptureStopsOnTimeout()              // 5s max

// Analysis
testLaunchDirectionStraightPutt()        // should be ~0°
testLaunchDirectionDiagonalPutt()        // known angle
testRollDistanceVsPathLength()           // curved path: path > roll
```

**Risk:** Zero (additive only).

---

### QW-4: Clarify `BallObservation.trackId` dead field
**Problem:** `trackId: Int = 1` is always 1. It implies multi-track infrastructure that doesn't exist, adding confusion.

**File:** `puttlab_ios_starter/PuttLabKit/Sources/PuttLabCore/Types.swift`

**Fix:** Either remove it, or add a comment: `// Reserved for future multi-candidate tracking (ByteTrack-style)`

**Risk:** Near-zero. Changing a default value on a struct field is safe; removing it requires updating all callsites (only `PuttLabCameraController` creates `BallObservation`).

---

## Architectural Improvements (Medium Risk)

### AM-1: Add actor isolation to SessionEngine
**Problem:** `SessionEngine` is a plain `final class` with mutable state. It's always called from `@MainActor` via `PuttLabViewModel`, but this is enforced only by convention. Nothing prevents calling it from another thread, which would be a data race.

**File:** `puttlab_ios_starter/PuttLabKit/Sources/PuttLabCore/SessionEngine.swift`

**Fix:**
```swift
@MainActor
public final class PuttLabSessionEngine {
    // All methods implicitly @MainActor
    // Swift compiler enforces: cannot call from non-MainActor context
}
```

This also makes the ViewModel relationship explicit in types.

**Risk:** Low-Medium. Requires all callers to be in an async context or `@MainActor`. Tests using `SessionEngine` directly need `@MainActor` annotation. No logic changes.

---

### AM-2: Typed error for Analysis failure
**Problem:** `Analysis.computeMetrics()` returns `nil` on failure with no indication of why. `SessionEngine.finishCapture()` transitions to `.error` but has no error message.

**Files:** `Analysis.swift`, `SessionEngine.swift`, `Types.swift`

**Fix:**
```swift
public enum PuttLabAnalysisError: Error, Sendable {
    case insufficientObservations(count: Int, minimum: Int)
    case baselineNotLocked
    case zeroTimeDelta
}

// Analysis returns Result<PuttLabMetrics, PuttLabAnalysisError>
// SessionEngine stores the error on the .error state
// ViewModel can surface it in statusText
```

**Risk:** Medium. Touches `Analysis.swift`, `SessionEngine.swift`, `Types.swift`, `PuttLabViewModel.swift`. Test updates needed.

---

### AM-3: Fix simulation/live arm() timing asymmetry
**Problem:** Simulation calls `engine.arm()` *before* observations. Live mode calls `arm()` after baseline is locked. This means:
1. Simulation doesn't exercise `.preview → .acquire → arm()` path
2. When simulation processes baseline frames with the engine in `.armed` state, the engine runs a different code path than live mode

**Files:** `Simulation.swift`, `PuttLabViewModel.swift`

**Fix (Option A):** Have simulation call `arm()` only after baseline is locked by processing the baseline frames first in `.acquire` state:
```swift
// In runSimulation():
engine.startPreview()  // state = .preview
// Process baseline frames until baseline locks
let baselineObs = observations.prefix(36)
for obs in baselineObs { engine.process(obs, fps: 60) }
// Now arm
engine.arm()
// Process remaining frames
let motionObs = observations.dropFirst(36)
for obs in motionObs { engine.process(obs, fps: 60) }
```

**Fix (Option B):** Add a `PuttLabSimScenario` parameter that controls how arm() is called, making both paths testable.

**Risk:** Medium. Behavioral change to simulation; tests must be updated and verified.

---

### AM-4: Improve depth metric API
**Problem:** `PuttLabMetrics.depthDeltaIn: Double?` is nil either because camera distance wasn't configured OR because computation failed. These are different situations but indistinguishable to the caller.

**Files:** `Types.swift`, `Analysis.swift`, `MetricsView.swift`

**Fix:**
```swift
public enum DepthDeltaResult: Sendable, Codable {
    case notConfigured         // cameraDistanceIn == 0
    case computed(Double)      // actual delta in inches
    case unreliable            // radii too close to zero
}
// Replace: depthDeltaIn: Double? with depthDelta: DepthDeltaResult
```

**Risk:** Medium. Breaking change to `PuttLabMetrics` — requires updating `Analysis.swift`, `MetricsView.swift`.

---

## High-Risk Areas (Do Not Touch Without Tests)

### HR-1: `SessionEngine.lockBaseline()` and `isBaselineStable()`
**Why dangerous:** `inPerPxLocked = 1.68 / (2 * baselineRadiusPx)` is the single scale calibration used by every downstream metric. A 10% error here propagates to 10% error in all distances and speeds — silently.

**Danger actions:**
- Changing the stability tolerance formula
- Changing from median to mean for baseline center
- Adjusting the rolling window pruning
- Changing `motionThresholdBallDiamFrac` constant (used for both stability AND motion detection)

**Required before any change:** Simulation-verified tests asserting `inPerPxLocked` is within tolerance and that metrics match expected values.

---

### HR-2: `PuttLabCameraController.captureOutput()` threading model
**Why dangerous:** This creates one `Task { @MainActor in }` per camera frame (60/sec). Swift Tasks are not guaranteed to execute in the order they're scheduled — they're dispatched to the MainActor's cooperative pool. Under main thread pressure:
1. Observations may be processed out of timestamp order
2. Speed calculations (which depend on `last.t - prev.t`) could produce negative Δt
3. SessionEngine state transitions could happen in wrong order

**Better pattern:**
```swift
// Option A: AsyncStream (ordered)
let stream = AsyncStream<BallObservation?>(...)
// ViewModel processes via for-await-in loop (ordered by construction)

// Option B: Dedicated serial actor (ordered)
actor ObservationProcessor {
    func process(_ obs: BallObservation?) async { ... }
}
```

**Risk of change:** High. Requires rearchitecting the camera → ViewModel bridge. Any mistake creates data races. Must be done with thorough testing.

---

### HR-3: `Analysis.computeMetrics()` coordinate conventions
**Why dangerous:** The function converts pixel coordinates to inches by subtracting the baseline center:
```swift
xIn = (obs.cxPx - baselineCenterPx.0) * inPerPxLocked
yIn = (obs.cyPx - baselineCenterPx.1) * inPerPxLocked
```

The pixel Y axis increases downward (standard iOS). After this transform, the inch Y axis also increases downward. The launch direction uses `atan2(slope, 1.0)` where slope is the linear fit `Δy/Δx`. Whether the resulting angle is positive or negative for a rightward putt depends on this convention.

**Danger actions:**
- Adding any Y-flip (to make Y increase upward)
- Changing the `atan2` argument order
- Normalizing coordinates before fitting

All of these would change the sign convention of `launchDirectionDeg` and break the existing tests that assert specific values.

---

### HR-4: `Types.swift` — PuttLabMetrics and BallObservation fields
**Why dangerous:** Both types are `Codable`. Any field rename, type change, or removal is a breaking change for:
1. `Analysis.computeMetrics()` — assembles `PuttLabMetrics`
2. `SessionEngine.finishCapture()` — reads/writes metrics
3. `PuttLabViewModel` — reads `engine.lastMetrics`
4. `MetricsView` — displays every field
5. Simulation — creates `BallObservation`
6. Tests — assert specific field values
7. Any persisted data (if Codable is used for storage in future)

**Safe to add:** New optional fields with defaults (backwards-compatible).
**Dangerous:** Renaming or removing fields, changing field types.

---

## Bottlenecks & Scalability Notes

### Main Thread Load
- `handleObservation()` runs at 60fps on the main thread
- Currently: FPS calc + config sync + `engine.process()` + `@Published` updates
- Each `@Published` change triggers SwiftUI diffing
- If more work is added to `handleObservation()`, UI jank will appear

**Mitigation:** Move engine processing off MainActor (requires SessionEngine to be its own actor).

### Detector Performance
- `ThresholdBallDetector` is fast (O(n/16) per pass with stride=4)
- A future CoreML detector could be slower; may need frame dropping logic
- CameraController has no frame-drop mechanism currently

### Memory
- `captureObservations` grows unbounded during capture (capped only by `maxCaptureSeconds * fps`)
- At 60fps for 5s: 300 `BallObservation` structs — negligible (~24 KB)
- `baselineBuffer` is pruned to max 36 frames — fine

---

## Dead Code & Cleanup

| Item | Location | Action |
|------|----------|--------|
| `BallObservation.trackId` (always 1) | `Types.swift` | Comment or remove |
| Placeholder `PuttLabTests` | `PuttLabTests/PuttLabTests.swift` | Replace with real tests |
| Placeholder `PuttLabUITests` | `PuttLabUITests/PuttLabUITests.swift` | Add real UI test assertions |
| Unused `DepthMotion.unknown` case display | `MetricsView.swift` | Verify it's handled in display |

---

## Summary Table

| Item | File(s) | Effort | Risk | Value |
|------|---------|--------|------|-------|
| Add unit tests | PuttLabTests.swift, PuttLabCoreTests.swift | Medium | None | Critical |
| Extract vision constants | BallSmoother.swift, CameraController.swift | Low | Low | Medium |
| Fix config-per-frame sync | PuttLabViewModel.swift | Low | Low | Medium |
| Add `@MainActor` to SessionEngine | SessionEngine.swift | Low | Low | Medium |
| Remove/comment trackId | Types.swift | Trivial | Low | Low |
| Typed Analysis error | Analysis.swift, Types.swift, 3 others | Medium | Medium | Medium |
| Fix sim/live arm() asymmetry | Simulation.swift, PuttLabViewModel.swift | Medium | Medium | High |
| Better depth metric API | Types.swift, Analysis.swift, MetricsView.swift | Medium | Medium | Low |
| Fix Task-per-frame ordering | PuttLabCameraController.swift, PuttLabViewModel.swift | High | High | High |
| Replace ThresholdBallDetector | New file, DetectorProtocol | High | Low | Critical |
| Decompose SessionEngine | SessionEngine.swift | High | High | Medium |
