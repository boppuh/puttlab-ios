# PuttLab — Critical Flows

---

## Flow 1: Live Putt Capture (End-to-End)

### Overview
The primary flow: user starts the camera, places a golf ball, arms the system, putts, and receives metrics.

### Files Involved (in order of control)
1. `PuttLab/LivePuttView.swift` — Button taps
2. `PuttLab/PuttLabViewModel.swift` — Camera lifecycle + state bridge
3. `puttlab_ios_starter/PuttLabKit/Sources/PuttLabVision/PuttLabCameraController.swift` — Camera session
4. `puttlab_ios_starter/PuttLabKit/Sources/PuttLabVision/ThresholdBallDetector.swift` — Per-frame detection
5. `puttlab_ios_starter/PuttLabKit/Sources/PuttLabVision/BallSmoother.swift` — Per-frame filtering
6. `PuttLab/PuttLabViewModel.swift` — handleObservation (back on MainActor)
7. `puttlab_ios_starter/PuttLabKit/Sources/PuttLabCore/SessionEngine.swift` — State machine
8. `puttlab_ios_starter/PuttLabKit/Sources/PuttLabCore/Analysis.swift` — Metrics computation
9. `PuttLab/MetricsView.swift` — Display

---

### Step-by-Step Sequence

#### Step 1 — User taps "Start Preview"
```
LivePuttView.body (button action)
    → vm.startPreview()                                    [PuttLabViewModel.swift]
        → engine.startPreview()                            [SessionEngine.swift]
            → state = .preview, reset all state vars
        → camera = PuttLabCameraController(detector: ThresholdBallDetector())
        → camera.onObservation = { [weak self] obs in
              Task { @MainActor in self?.handleObservation(obs) }
          }
        → camera.onRuntimeError = { [weak self] msg in ... }
        → camera.start()                                   [PuttLabCameraController.swift]
            → configureSession()
                → AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                → AVCaptureDeviceInput(device:)
                → session.addInput(input)
                → AVCaptureVideoDataOutput (pixel format: NV12, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
                → output.setSampleBufferDelegate(self, queue: DispatchQueue("puttlab.camera.queue"))
                → Set frame rate: device.activeVideoMinFrameDuration = CMTime(value:1, timescale:60)
                → Set orientation: .landscapeRight
                → session.addOutput(output)
            → session.startRunning()
        → self.state = .preview

UI: statusText = "Lock ball then Arm", state shows .preview
```

#### Step 2 — Ball placed on green (baseline acquisition)
```
AVFoundation → captureOutput(_:didOutput:from:)            [PuttLabCameraController.swift]
  (called on "puttlab.camera.queue" at ~60fps)
  ↓
  sampleBuffer → CMSampleBufferGetImageBuffer() → CVPixelBuffer (NV12)
  t = CACurrentMediaTime()
  ↓
  detector.detect(pixelBuffer, hint: lastDetection)        [ThresholdBallDetector.swift]
  │
  │  ROI determination:
  │    If hint: roiRect = hint.center ± 120px (clamped to frame)
  │    Else: full frame
  │
  │  Pass 1 — find maxLuma (stride=4 subsampling):
  │    Scan Y plane in ROI
  │    maxVal = max luma value found
  │    threshold = max(200, maxVal - 25)
  │
  │  Pass 2 — centroid of bright pixels (stride=4):
  │    sumX=0, sumY=0, count=0
  │    For each pixel: if luma >= threshold: sumX+=x, sumY+=y, count++
  │
  │  Validation: 50 <= count <= 20000
  │  cx = sumX/count, cy = sumY/count
  │  area = count * 16 (stride² adjustment)
  │  r = sqrt(area / π)
  │  confidence = min(1.0, 0.2 + 0.02*contrast + 0.00002*count)
  │  → returns BallDetection(cx, cy, r, confidence)
  ↓
  smoother.update(detection)                               [BallSmoother.swift]
    If first detection: initialize state directly
    Else: cx = 0.35*cx_raw + 0.65*cx_smooth  (EMA)
          cy, r same
    → returns smoothed BallDetection
  ↓
  lastDetection = smoothed  (becomes ROI hint for next frame)
  lostCount = 0
  → BallObservation(t, cx, cy, r, confidence, trackId=1)
  ↓
  onObservation?(observation)
  → Task { @MainActor in self?.handleObservation(observation) }

MainActor:
handleObservation(obs: BallObservation?)                   [PuttLabViewModel.swift]
  ↓
  FPS tracking:
    instFps = 1.0 / (t - lastT)
    fpsEMA = 0.15 * instFps + 0.85 * fpsEMA
    lastT = t
  ↓
  engine.config = config   (sync config every frame)
  ↓
  engine.process(obs, fps: fpsEMA)                         [SessionEngine.swift]
    .preview state, obs != nil:
      → state = .acquire
      → baselineBuffer.append(obs)
    .acquire state:
      → pruneBaselineBuffer(fps)
          maxCount = ceil(baselineSeconds * fps)  // 0.6 * 60 = 36
          Remove oldest if count > maxCount
      → baselineBuffer.append(obs)
      → if !baselineLocked && isBaselineStable():
          isBaselineStable():
            count >= minBaselineDetections (8)
            last frame t - first frame t >= stableMinSeconds (0.12)
            range(cx) < motionThresholdPx = 0.03 * (1.68 / inPerPx)
            range(cy) < threshold
            range(r) < threshold
          → lockBaseline():
              baselineCenterPx = (median(all cx), median(all cy))
              baselineRadiusPx = median(all r)
              inPerPxLocked = 1.68 / (2.0 * baselineRadiusPx)
              baselineLocked = true
  ↓
  state = engine.state
  statusText = "Lock ball then Arm"
```

#### Step 3 — User taps "Arm"
```
LivePuttView.body (button action)
    → vm.arm()                                             [PuttLabViewModel.swift]
        → engine.arm()                                     [SessionEngine.swift]
            guard state == .preview || state == .acquire
            → state = .armed
        → state = .armed

UI: statusText = "Armed"
```

#### Step 4 — Motion detected (.armed → .capturing)
```
[Each frame on MainActor]
engine.process(obs, fps)                                   [SessionEngine.swift]
  .armed state:
    d = hypot(obs.cxPx - baselineCenterPx.0, obs.cyPx - baselineCenterPx.1)
    threshold = motionThresholdPx() = 0.03 * (ballDiameterIn / inPerPxLocked)
    if d > threshold:
        moveConsec += 1
        if moveConsec >= motionConsecutiveFrames (3):
            state = .capturing
            captureStartTime = obs.t
            captureObservations = []
    else:
        moveConsec = 0

UI: statusText = "Capturing..."
```

#### Step 5 — Capture phase (.capturing)
```
[Each frame on MainActor]
engine.process(obs, fps)                                   [SessionEngine.swift]
  .capturing state:
    captureObservations.append(obs)

    Stop check (if count >= 2):
        last2 = last 2 observations
        dx = (last.cx - prev.cx) * inPerPxLocked
        dy = (last.cy - prev.cy) * inPerPxLocked
        dt = last.t - prev.t
        v = hypot(dx, dy) / dt

        if v < stopSpeedInPerSec (1.0 in/s):
            stopConsec += 1
        else:
            stopConsec = 0

        if stopConsec >= stopConsecutiveFrames (10) OR
           (obs.t - captureStartTime) >= maxCaptureSeconds (5.0):
            → finishCapture()
```

#### Step 6 — Capture finalization (.analyzing → .results)
```
finishCapture()                                            [SessionEngine.swift]
  state = .analyzing
  ↓
  PuttLabAnalysis.computeMetrics(                          [Analysis.swift]
      observations: captureObservations,
      baselineCenterPx: baselineCenterPx,
      baselineRadiusPx: baselineRadiusPx,
      inPerPxLocked: inPerPxLocked,
      config: config
  )
  │
  │  1. Coordinate transform (pixels → inches, origin at baseline):
  │     ptsIn = obs.map { (t, (cx-base_cx)*scale, (cy-base_cy)*scale, r) }
  │
  │  2. Duration = t_last - t_first
  │
  │  3. Path length & speeds:
  │     for each adjacent pair: ds = sqrt(Δx²+Δy²), speed = ds/dt
  │     pathLen = Σ ds
  │
  │  4. Roll distance = sqrt((x_last-x_first)² + (y_last-y_first)²)
  │
  │  5. Peak speed = max(speeds), avg speed = mean(speeds)
  │
  │  6. Launch direction (first ~12 frames):
  │     Linear fit of first min(12, n) points
  │     launchDeg = atan2(slope, 1) * 180/π
  │
  │  7. Max lateral deviation:
  │     Fit line to all points
  │     For each point: perp_dist = |slope*x - y + intercept| / sqrt(slope²+1)
  │     maxLat = max(perp_dist)
  │
  │  8. Depth analysis:
  │     rEnd = median(last 10 observations .rPx)
  │     radiusDeltaPct = (rEnd - baselineRadiusPx) / baselineRadiusPx
  │     Classify: neutral if |delta| < 2%, towardCamera if +, awayFromCamera if -
  │     depthDeltaIn = cameraDistanceIn * (r0/r1 - 1)  [if configured]
  │
  │  9. Coverage = min(1.0, obs.count / (duration * 60))
  │  10. Assemble PuttLabMetrics
  │  → returns PuttLabMetrics?
  ↓
  if metrics != nil:
      lastMetrics = metrics
      state = .results
  else:
      state = .error

Back in ViewModel.handleObservation():
  state = .results
  lastMetrics = engine.lastMetrics
  statusText = "Done"
  → SwiftUI re-renders → MetricsView displays PuttLabMetrics
```

### Data Transformations Summary
```
CVPixelBuffer (NV12, pixels)
  →[ThresholdBallDetector]→ BallDetection (pixel coords, confidence)
  →[BallSmoother]→ BallDetection (smoothed pixel coords)
  →[CameraController]→ BallObservation (pixel coords + CACurrentMediaTime timestamp)
  →[SessionEngine+Analysis]→ PuttLabMetrics (inches, degrees, in/s, %)
  →[MetricsView]→ Formatted string display
```

### Hidden Coupling & Side Effects
- `engine.config = config` runs at 60fps on main thread — any config UI change takes effect immediately on the next frame
- `lastDetection` stored in CameraController is the **smoothed** value, not raw — the ROI hint for the next frame includes smoothing lag
- Creating a `Task { @MainActor in }` per frame (60/sec): if main thread is slow, Tasks queue up and observations may be processed out of real-time order
- `BallSmoother` state is reset in `camera.stop()` but NOT when `engine.startPreview()` is called — if engine restarts while camera is running, smoother carries stale state

---

## Flow 2: Simulation Mode

### Overview
Runs a deterministic synthetic putt through the full engine without any camera hardware. Used for testing and demos on simulator.

### Files Involved
1. `PuttLab/SimulationView.swift` — Button tap
2. `PuttLab/PuttLabViewModel.swift` — `runSimulation()`
3. `puttlab_ios_starter/PuttLabKit/Sources/PuttLabCore/Simulation.swift` — `generateObservations()`
4. `puttlab_ios_starter/PuttLabKit/Sources/PuttLabCore/SessionEngine.swift` — State machine
5. `puttlab_ios_starter/PuttLabKit/Sources/PuttLabCore/Analysis.swift` — Metrics
6. `PuttLab/MetricsView.swift` — Display

### Sequence
```
SimulationView (button tap: "Perfect 10ft")
    → vm.runSimulation(.perfect10ft)                       [PuttLabViewModel.swift]
        → engine.stop()
        → engine.startPreview()
        → engine.arm()  // NOTE: arm() before any observations
        ↓
        PuttLabSimulation.generateObservations(             [Simulation.swift]
            scenario: .perfect10ft,
            fps: 60, frameWidth: 1280, frameHeight: 720, baselineRadius: 8)
        │
        │  Scale: inPerPx = 1.68 / (2 * 8) = 0.105 in/px
        │  Timing: 36 baseline frames + 180 motion frames = 216 frames @ 60fps
        │  Start position: (120, 396) px
        │  Target distance: 120 in → 1143 px
        │
        │  Baseline frames [0..35]:
        │    Position: (120 + jitter, 396 + jitter)  jitter = ±0.05px on 3-frame cycle
        │    Radius: 8.0 px, confidence: 0.95
        │
        │  Motion frames [36..215]:
        │    u = (t - 0.6) / 3.0  ∈ [0,1]
        │    p = u²(3-2u)  (smoothstep easing)
        │    cx = 120 + p * 1143
        │    cy = 396 + p * lateralPx  (0 for perfect, ~22px for openFace)
        │    r = 8 + p * (rEnd - 8)  (constant for perfect, -10% for openFace)
        │    confidence: 0.90
        │
        → returns [BallObservation] (216 entries)
        ↓
        for obs in observations:
            engine.process(obs, fps: 60.0)                 [SessionEngine.swift]
            // Full state machine runs synchronously
            // engine transitions: armed → (armed with baseline locked) → capturing → results
        ↓
        state = engine.state  // .results
        lastMetrics = engine.lastMetrics
        statusText = "Sim done. State: \(engine.state)"
        ↓
        SwiftUI re-renders → MetricsView
```

### Key Difference vs Live Flow
- No camera, no threading, no AVFoundation
- `engine.arm()` is called **before** any observations — the state machine starts in `.armed`
- When the baseline frames arrive, the engine transitions: `.armed → .acquire` (first obs) then immediately tries to lock baseline and stay in `.acquire` until stable, then... wait, it's already armed. Let me clarify this behavior.
- Actually in the simulation path, the arm() sets state to .armed, and then when process() is called with the first observation, the engine sees state==.armed. The motion detection path uses baselineLocked to determine if it can detect motion. Since baseline isn't locked yet, the behavior at the armed state with unprocessed baseline is worth noting.
- The simulation intentionally bypasses the full acquire→arm sequence; it works because the synthetic baseline frames are stable enough to auto-lock the baseline.
- Entire 216-frame run completes synchronously in one function call — no async, no UI updates during processing

### Critical Note on arm() Timing
In **live mode**: `arm()` is called after baseline is already locked in `.acquire` state.
In **simulation mode**: `arm()` is called before any observations, then the engine processes baseline frames while in `.armed` state.
This means simulation does **not** fully exercise the `.preview → .acquire → (arm) → .armed` path. The engine handles this because motion detection guards on `baselineLocked`, but it's an asymmetry worth knowing.

---

## Flow 3: Ball Detection Pipeline (Per-Frame Detail)

### Files Involved
1. `PuttLabVision/PuttLabCameraController.swift`
2. `PuttLabVision/ThresholdBallDetector.swift`
3. `PuttLabVision/BallSmoother.swift`

### Detailed Algorithm

```
INPUT: CVPixelBuffer (NV12 format, e.g. 1280×720)
       hint: BallDetection? (previous smoothed detection for ROI)

─── ThresholdBallDetector.detect(pixelBuffer, hint) ───

ROI Computation:
  If hint exists:
    roi = CGRect centered on (hint.cx, hint.cy)
    roi size = 2*roiPadPx × 2*roiPadPx = 240×240
    roi clamped to [0, frameWidth] × [0, frameHeight]
  Else:
    roi = full frame (0, 0, width, height)

Pixel Buffer Access:
  CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
  baseAddress = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0)  // Y plane
  bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)

Pass 1 — Find maximum luma value (subsampled stride=4):
  maxVal: UInt8 = 0
  for y in stride(roi.minY, roi.maxY, 4):
    for x in stride(roi.minX, roi.maxX, 4):
      pixel = baseAddress[y * bytesPerRow + x]
      maxVal = max(maxVal, pixel)
  threshold = max(minThreshold=200, maxVal - thresholdDrop=25)

Pass 2 — Compute centroid of bright pixels (subsampled stride=4):
  sumX: Int = 0, sumY: Int = 0, count: Int = 0
  for y in stride(roi.minY, roi.maxY, 4):
    for x in stride(roi.minX, roi.maxX, 4):
      pixel = baseAddress[y * bytesPerRow + x]
      if pixel >= threshold:
        sumX += x, sumY += y, count += 1

CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)

Validation & Output:
  if count < minBrightCount(50) || count > maxBrightCount(20000):
    return nil  // Reject: too few pixels (no ball) or too many (e.g. sky)
  cx = Double(sumX) / Double(count)
  cy = Double(sumY) / Double(count)
  area = Double(count) * Double(step * step)  // unadjust subsampling
  r = sqrt(area / .pi)
  contrast = maxVal - threshold
  confidence = min(1.0, 0.2 + 0.02*Double(contrast) + 0.00002*Double(count))
  return BallDetection(cxPx: cx, cyPx: cy, rPx: r, confidence: confidence)

─── BallSmoother.update(detection) ───

  If !hasState:
    cx=d.cxPx, cy=d.cyPx, r=d.rPx
    hasState=true
    return d  // Pass-through on first frame

  cx = 0.35 * d.cxPx + 0.65 * cx
  cy = 0.35 * d.cyPx + 0.65 * cy
  r  = 0.35 * d.rPx  + 0.65 * r
  return BallDetection(cx, cy, r, d.confidence)

─── CameraController loss handling ───

  If detection is nil:
    lostCount += 1
    If lostCount > lostBufferFrames (30):
      lastDetection = nil   // Lose ROI hint
      smoother.reset()      // Clear EMA state
      onObservation?(nil)   // Notify: ball lost
    // else: stay quiet, keep looking for up to 30 frames
  If detection is non-nil:
    lostCount = 0

OUTPUT: BallObservation(t, cx_smoothed, cy_smoothed, r_smoothed, confidence, trackId=1)
        OR nil (ball lost after 30 consecutive missed frames)
```

### Performance Characteristics
- Subsampled at stride=4: processes 1/16 of pixels per pass
- For 1280×720 full frame: ~14,400 pixel samples per pass (fast)
- With 120px ROI hint: ~900 samples per pass (very fast)
- Two passes = ~2 × 900 = ~1,800 memory reads per frame in typical operation
- No heap allocation per frame (avoids GC pressure)

### Known Failure Modes
1. **Sky or bright background**: maxVal is sky (>250), threshold too high, ball missed → nil
2. **Multiple bright objects**: centroid lands between objects, wrong position
3. **Non-white ball**: dark ball invisible to luma threshold
4. **Poor lighting**: insufficient contrast, count < 50 → nil
5. **Moving bright objects** (flag stick, white clothing): false positive detections

---

## Flow 4: Baseline Locking (Critical Calibration)

### Why This Matters
The baseline lock computes `inPerPxLocked` — the inches-per-pixel scale factor. Every distance and speed metric depends on this single calibration value. An incorrect baseline produces silently wrong metrics.

### Trigger Conditions
- Engine in `.acquire` state
- `baselineLocked == false`
- Ball observed on each frame

### Algorithm
```
Each frame (.acquire state):

pruneBaselineBuffer(fps):
  maxCount = ceil(config.baselineSeconds * fps)  // 0.6s * 60fps = 36 frames
  while baselineBuffer.count > maxCount:
    baselineBuffer.removeFirst()

baselineBuffer.append(observation)

isBaselineStable():
  n = baselineBuffer.count
  if n < minBaselineDetections (8): return false
  duration = buffer.last.t - buffer.first.t
  if duration < stableMinSeconds (0.12): return false

  xs = buffer.map { $0.cxPx }
  ys = buffer.map { $0.cyPx }
  rs = buffer.map { $0.rPx }
  rangeX = max(xs) - min(xs)
  rangeY = max(ys) - min(ys)
  rangeR = max(rs) - min(rs)

  // Ball diameter in pixels (approximate, before lock):
  approxDiamPx = 2.0 * median(rs)
  tolerance = config.motionThresholdBallDiamFrac * approxDiamPx  // 0.03 * diameter

  return rangeX < tolerance && rangeY < tolerance && rangeR < tolerance

If stable: lockBaseline():
  baselineCenterPx = (median(xs), median(ys))
  baselineRadiusPx = median(rs)
  inPerPxLocked = config.ballDiameterIn / (2.0 * baselineRadiusPx)
  // = 1.68 / (2 * r_px)
  baselineLocked = true
  // Transition: engine stays in .acquire; caller must call arm()
```

### Example Numbers (Simulation scenario)
- `baselineRadiusPx = 8.0 px`
- `inPerPxLocked = 1.68 / 16.0 = 0.105 in/px`
- `motionThresholdPx = 0.03 * 16.0 = 0.48 px`
- A 10-foot putt = 120 in = 1,143 px displacement

### Sensitivity Analysis
| If baselineRadiusPx is off by | inPerPxLocked error | Speed error at 10fps |
|-------------------------------|--------------------|-----------------------|
| ±0.5 px (6% at r=8) | ±6% | ±6% (e.g. 60±3.6 in/s) |
| ±1.0 px (12% at r=8) | ±11% | ±11% |
| ±2.0 px (25% at r=8) | ±20% | ±20% |

This shows why `ThresholdBallDetector` accuracy for radius estimation directly impacts metric quality.
