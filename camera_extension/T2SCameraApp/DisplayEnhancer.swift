import Foundation

/// Windowed sums in constant time per pixel, clipped at the frame's edges.
enum BoxFilter {
    static func sum(_ values: [Double], width: Int, height: Int, radius: Int) -> [Double] {
        var rows = [Double](repeating: 0, count: width * height)
        var out = rows
        values.withUnsafeBufferPointer { src in
            rows.withUnsafeMutableBufferPointer { dst in
                for y in 0..<height {
                    let base = y * width
                    var total = 0.0
                    for x in 0..<min(radius, width) { total += src[base + x] }
                    for x in 0..<width {
                        if x + radius < width { total += src[base + x + radius] }
                        if x - radius - 1 >= 0 { total -= src[base + x - radius - 1] }
                        dst[base + x] = total
                    }
                }
            }
        }
        var totals = [Double](repeating: 0, count: width)
        rows.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                totals.withUnsafeMutableBufferPointer { total in
                    for y in 0..<min(radius, height) {
                        for x in 0..<width { total[x] += src[y * width + x] }
                    }
                    for y in 0..<height {
                        if y + radius < height {
                            let base = (y + radius) * width
                            for x in 0..<width { total[x] += src[base + x] }
                        }
                        if y - radius - 1 >= 0 {
                            let base = (y - radius - 1) * width
                            for x in 0..<width { total[x] -= src[base + x] }
                        }
                        let base = y * width
                        for x in 0..<width { dst[base + x] = total[x] }
                    }
                }
            }
        }
        return out
    }
}

/// Which grey level each temperature of the colour scale gets. Always rises, so
/// the scale bar can be labelled with the exact temperature of every colour.
struct ToneCurve: Equatable {
    static let bins = 1024
    /// Levels 0...1 at `bins + 1` evenly spaced temperatures.
    var levels: [Double]

    func level(_ fraction: Double) -> Double {
        let p = max(0, min(1, fraction)) * Double(Self.bins)
        let i = min(Self.bins - 1, Int(p))
        return levels[i] + (levels[i + 1] - levels[i]) * (p - Double(i))
    }

    /// The part of the temperature range below `level`.
    func fraction(_ level: Double) -> Double {
        guard let i = levels.firstIndex(where: { $0 >= level }), i > 0 else { return 0 }
        return (Double(i - 1) + (level - levels[i - 1]) / (levels[i] - levels[i - 1])) / Double(Self.bins)
    }
}

/// Makes the picture easier to read. Its output is only ever turned into
/// colours: measurements, markers and CSV keep using the original values.
final class DisplayEnhancer {
    enum Domain {
        case temperatures, highTemperatures, highCounts
    }

    /// Below `still` a change is treated as noise and averaged; above `moving`
    /// it is taken as is, so motion leaves no trail. Celsius.
    private static let still = 0.5, moving = 1.5
    private static let smoothing = 0.25
    private static let detailRadius = 4, detailGain = 2.0
    /// Automatic contrast may stretch a temperature this much over the linear
    /// scale, but not past this many grey levels per degree: beyond that a
    /// flat scene would only show sensor noise.
    private static let largestStretch = 8.0, levelsPerDegree = 100.0

    /// Options come from the main queue, frames from the capture queue.
    private let lock = NSLock()
    private var noise = false, highRangeNoise = true, detail = false
    private var previous: [Double] = []
    private var previousWidth = 0
    private var previousDomain = Domain.temperatures
    private var contrast = false
    private var slopes: [Double] = [], slopeRange = (lo: 0.0, hi: 0.0)

    var reducesNoise: Bool {
        get { lock.lock(); defer { lock.unlock() }; return noise }
        set { lock.lock(); noise = newValue; previous = []; lock.unlock() }
    }
    var reducesHighRangeNoise: Bool {
        get { lock.lock(); defer { lock.unlock() }; return highRangeNoise }
        set { lock.lock(); highRangeNoise = newValue; previous = []; lock.unlock() }
    }
    var enhancesDetail: Bool {
        get { lock.lock(); defer { lock.unlock() }; return detail }
        set { lock.lock(); detail = newValue; lock.unlock() }
    }

    var autoContrast: Bool {
        get { lock.lock(); defer { lock.unlock() }; return contrast }
        set { lock.lock(); contrast = newValue; slopes = []; lock.unlock() }
    }

    func reset() { lock.lock(); previous = []; slopes = []; lock.unlock() }

    /// Grey levels for display. With automatic contrast, temperatures that
    /// fill much of the picture get more of the palette (a histogram
    /// equalisation with a limit); without it the scale is linear.
    func normalize(_ values: [Double], from lo: Double, to hi: Double) -> (pixels: [UInt8], curve: ToneCurve?) {
        lock.lock(); defer { lock.unlock() }
        let bins = ToneCurve.bins, span = hi - lo
        let stretch = min(Self.largestStretch, Self.levelsPerDegree * span / 255)
        guard contrast, stretch > 1 else {
            slopes = []
            return (ThermalProcessor.normalize(values, from: lo, to: hi), nil)
        }
        var counts = [Int](repeating: 0, count: bins), total = 0
        for v in values where v >= lo && v <= hi {
            counts[min(bins - 1, Int((v - lo) / span * Double(bins)))] += 1
            total += 1
        }
        guard total > 0 else { return (ThermalProcessor.normalize(values, from: lo, to: hi), nil) }
        // 1 is the linear slope. What the limit cuts off is spread evenly, so
        // no temperature is left without colours of its own.
        var target = counts.map { min(stretch - 1, Double($0) * Double(bins) / Double(total)) }
        let rest = 1 - target.reduce(0, +) / Double(bins)
        for i in target.indices { target[i] += rest }
        // Follow slowly, or the colours flicker; start over on a new range.
        let moved = max(abs(lo - slopeRange.lo), abs(hi - slopeRange.hi)) > span * 0.1
        if slopes.isEmpty || moved { slopes = target }
        else { for i in target.indices { slopes[i] += Self.smoothing * (target[i] - slopes[i]) } }
        slopeRange = (lo, hi)

        var levels = [0.0], sum = 0.0
        levels.reserveCapacity(bins + 1)
        for slope in slopes { sum += slope; levels.append(sum) }
        let curve = ToneCurve(levels: levels.map { $0 / sum })
        return (values.map { UInt8(curve.level(($0 - lo) / span) * 255) }, curve)
    }

    func process(_ values: [Double], width: Int, height: Int, domain: Domain = .temperatures) -> [Double] {
        lock.lock(); defer { lock.unlock() }
        var out = values
        if domain == .temperatures ? noise : highRangeNoise {
            // These thresholds are in raw counts for the high-range display input.
            let still = domain == .highCounts ? 2.0 : Self.still
            let moving = domain == .highCounts ? 6.0 : Self.moving
            if previous.count == values.count, previousWidth == width, previousDomain == domain {
                for i in out.indices {
                    let change = out[i] - previous[i]
                    let motion = min(1, max(0, (abs(change) - still) / (moving - still)))
                    if motion < 1 { out[i] = previous[i] + (Self.smoothing + (1 - Self.smoothing) * motion) * change }
                }
            }
            previous = out
            previousWidth = width
            previousDomain = domain
        }
        if detail {
            let sums = BoxFilter.sum(out, width: width, height: height, radius: Self.detailRadius)
            let r = Self.detailRadius
            for y in 0..<height {
                let rows = min(y + r, height - 1) - max(y - r, 0) + 1
                for x in 0..<width {
                    let columns = min(x + r, width - 1) - max(x - r, 0) + 1
                    let i = y * width + x
                    let base = sums[i] / Double(rows * columns)
                    out[i] = base + Self.detailGain * (out[i] - base)
                }
            }
        }
        return out
    }
}
