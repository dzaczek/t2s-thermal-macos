import Foundation

/// Per-frame image maths: smoothing, auto-contrast and robust extremes.
/// Mirrors the Python prototype's behaviour so both render the same picture.
enum ThermalProcessor {

    /// Estimate the high-frequency column pattern without relying on a flat scene.
    /// The median rejects edges that occupy only part of the selected rows.
    static func columnPattern(_ values: [Double], width: Int, rows: Range<Int>) -> [Double] {
        var residuals = [Double](repeating: 0, count: width * rows.count)
        for (row, y) in rows.enumerated() {
            let base = y * width
            var lo = 0, hi = min(width - 1, 4)
            var sum = values[base...(base + hi)].reduce(0, +)
            for x in 0..<width {
                residuals[x * rows.count + row] = values[base + x] - sum / Double(hi - lo + 1)
                if x >= 4 { sum -= values[base + lo]; lo += 1 }
                if hi + 1 < width { hi += 1; sum += values[base + hi] }
            }
        }
        return (0..<width).map { x in
            let start = x * rows.count
            return residuals[start..<(start + rows.count)].sorted()[rows.count / 2]
        }
    }

    /// Estimate display-only column noise using the shutter pattern and the
    /// residual shared by multiple horizontal bands of the live image.
    static func reducingColumnBanding(_ values: [Double], pattern: [Double],
                                      width: Int, height: Int) -> [Double]? {
        let mean = pattern.reduce(0, +) / Double(width)
        let centered = pattern.map { $0 - mean }
        let power = centered.reduce(0) { $0 + $1 * $1 }
        guard power > 0 else { return nil }

        let details = (0..<4).map { band in
            columnPattern(values, width: width, rows: (band * height / 4)..<((band + 1) * height / 4))
        }
        func coefficient(_ first: [Double], _ second: [Double]) -> Double {
            let detail = zip(first, second).map { ($0 + $1) / 2 }
            let mean = detail.reduce(0, +) / Double(width)
            var cross = 0.0, detailPower = 0.0
            for x in 0..<width {
                let delta = detail[x] - mean
                cross += delta * centered[x]
                detailPower += delta * delta
            }
            guard cross * cross >= 0.36 * power * detailPower else { return 0 }
            return cross / power
        }

        let upper = coefficient(details[0], details[1])
        let lower = coefficient(details[2], details[3])
        guard upper * lower > 0 else { return nil }
        let correction = abs(upper) < abs(lower) ? upper : lower
        let shutterOffsets = centered.map { correction * $0 }
        let shutterDetail = columnPattern(shutterOffsets, width: width, rows: 0..<1)
        let residual = (0..<width).map { x in
            // Use the smallest deviation supported by at least three bands.
            let estimates = details.map { $0[x] - shutterDetail[x] }.sorted()
            return estimates[1] > 0 ? estimates[1] : min(0, estimates[2])
        }
        let limit = 2.5 * residual.map(abs).sorted()[width / 2]
        let edges = zip(residual, residual.dropFirst()).map { abs($1 - $0) > 3 * limit }
        let offsets = (0..<width).map { x in
            // Leave abrupt shared edges to the shutter correction alone.
            let nearby = max(0, x - 2)..<min(edges.count, x + 2)
            let residualOffset = edges[nearby].contains(true) ? 0 : max(-limit, min(limit, residual[x]))
            return shutterOffsets[x] + residualOffset
        }
        return values.enumerated().map { index, value in value - offsets[index % width] }
    }

    /// Separable 5x5 Gaussian over the raw counts.
    ///
    /// This sensor's per-pixel readout noise is high enough that on a
    /// thermally flat scene the auto-contrast stretch turns it into
    /// structureless static. Averaging the NUC reference over many frames
    /// only helped ~30%, so it isn't a calibration artifact -- it's the noise
    /// floor, and a light blur (what every commercial thermal camera does)
    /// recovers real structure. Applied before both the display and the
    /// numbers so the two agree.
    static func smooth(_ raw: [UInt16], width: Int, height: Int) -> [Double] {
        smoothSignal(raw.map(Double.init), width: width, height: height)
    }

    static func smoothSignal(_ raw: [Double], width: Int, height: Int) -> [Double] {
        let kernel: [Double] = [1, 4, 6, 4, 1]   // sums to 16
        let radius = 2
        var horizontal = [Double](repeating: 0, count: width * height)
        var output = [Double](repeating: 0, count: width * height)

        for y in 0..<height {
            for x in 0..<width {
                var sum = 0.0, weight = 0.0
                for k in -radius...radius {
                    let xx = x + k
                    guard xx >= 0, xx < width else { continue }
                    let w = kernel[k + radius]
                    sum += Double(raw[y * width + xx]) * w
                    weight += w
                }
                horizontal[y * width + x] = sum / weight
            }
        }
        for y in 0..<height {
            for x in 0..<width {
                var sum = 0.0, weight = 0.0
                for k in -radius...radius {
                    let yy = y + k
                    guard yy >= 0, yy < height else { continue }
                    let w = kernel[k + radius]
                    sum += horizontal[yy * width + x] * w
                    weight += w
                }
                output[y * width + x] = sum / weight
            }
        }
        return output
    }

    struct Extremes {
        var minValue: Double, maxValue: Double
        var minIndex: Int, maxIndex: Int
    }

    /// True minimum and maximum, and where they are.
    ///
    /// This used to clip to the 1st and 99th percentile so that one noisy pixel
    /// could not dominate. That quietly discarded any hot object smaller than
    /// 1% of the frame -- 491 pixels of 49152 -- which is most of what anyone
    /// points a thermal camera at. A 20x20 patch at 60C in a 20C room was
    /// reported as 20.0C, and because the clipped values then all compared
    /// equal, the marker was placed on pixel zero rather than on the object.
    ///
    /// Single-pixel noise is already dealt with before this: the frame goes
    /// through a 5x5 blur and dead pixels are repaired. So take the real
    /// extremes.
    static func extremes(_ values: [Double]) -> Extremes {
        guard let first = values.firstIndex(where: { $0.isFinite }) else {
            return Extremes(minValue: .nan, maxValue: .nan, minIndex: 0, maxIndex: 0)
        }
        var lo = values[first], hi = values[first]
        var loIdx = first, hiIdx = first
        for (i, v) in values.enumerated() where v.isFinite {
            if v < lo { lo = v; loIdx = i }
            if v > hi { hi = v; hiIdx = i }
        }
        return Extremes(minValue: lo, maxValue: hi, minIndex: loIdx, maxIndex: hiIdx)
    }

    /// Stretches values to 0...255 for display (per-frame auto-exposure).
    static func normalize(_ values: [Double]) -> [UInt8] {
        guard let lo = values.min(), let hi = values.max(), hi > lo else {
            return [UInt8](repeating: 128, count: values.count)
        }
        return normalize(values, from: lo, to: hi)
    }

    /// A few hot or defective pixels should not set the exposure of the
    /// entire preview, and a flat scene should not stretch sensor noise.
    static func normalizeHighPreview(_ counts: [Double]) -> [UInt8] {
        guard let lo = counts.min(), let hi = counts.max(), hi > lo else {
            return [UInt8](repeating: 128, count: counts.count)
        }
        let bins = 256
        let step = (hi - lo) / Double(bins - 1)
        var histogram = [Int](repeating: 0, count: bins)
        for value in counts {
            histogram[min(bins - 1, Int((value - lo) / step))] += 1
        }
        let tail = counts.count / 100
        var lowBin = 0, highBin = bins - 1
        var below = histogram[lowBin], above = histogram[highBin]
        while below <= tail { lowBin += 1; below += histogram[lowBin] }
        while above <= tail { highBin -= 1; above += histogram[highBin] }
        let middle = lo + Double(lowBin + highBin) * step / 2
        let halfSpan = max(6, Double(highBin - lowBin) * step / 2)
        return normalize(counts, from: middle - halfSpan, to: middle + halfSpan)
    }

    /// Stretches a fixed range instead of the frame's own min/max.
    ///
    /// Auto-exposure re-stretches every frame, so on a thermally flat scene it
    /// amplifies the noise floor into static, and the picture also flickers
    /// whenever something hot enters or leaves the frame. Pinning the range
    /// ("level/span" on a real camera) is the standard fix and makes small
    /// differences readable.
    static func normalize(_ values: [Double], from lo: Double, to hi: Double) -> [UInt8] {
        guard hi > lo else { return [UInt8](repeating: 128, count: values.count) }
        let scale = 255.0 / (hi - lo)
        return values.map { $0.isFinite ? UInt8(max(0, min(255, ($0 - lo) * scale))) : 0 }
    }
}
