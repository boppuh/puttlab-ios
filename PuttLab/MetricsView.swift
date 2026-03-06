import SwiftUI
import PuttLabCore

struct MetricsView: View {
    let metrics: PuttLabMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Results")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                row("Roll distance", formatIn(metrics.rollDistanceIn))
                row("Path length", formatIn(metrics.pathLengthIn))
                row("Launch dir", String(format: "%.2f°", metrics.launchDirectionDeg))
                row("Max lateral dev", formatIn(metrics.maxLateralDevIn))

                row("Peak speed", String(format: "%.1f in/s", metrics.peakSpeedInPerSec))
                row("Avg speed", String(format: "%.1f in/s", metrics.avgSpeedInPerSec))
                row("Duration", String(format: "%.2f s", metrics.durationSec))

                row("Depth (proxy)", metrics.depthMotion.rawValue)
                row("Δradius", String(format: "%.2f%%", metrics.radiusDeltaPct))
                if let dd = metrics.depthDeltaIn {
                    row("Δdepth (proxy)", formatIn(dd))
                } else {
                    row("Δdepth (proxy)", "n/a")
                }

                row("Scale locked", String(format: "%.4f in/px", metrics.inPerPxLocked))
                row("Baseline r0", String(format: "%.2f px", metrics.baselineRadiusPx))
            }

            Text("Notes: Depth is camera-relative and only a proxy unless you add plane calibration (markers/ARKit).")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(.thinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func row(_ a: String, _ b: String) -> some View {
        GridRow {
            Text(a).bold()
            Text(b)
        }
    }

    private func formatIn(_ x: Double) -> String {
        String(format: "%.2f in", x)
    }
}
