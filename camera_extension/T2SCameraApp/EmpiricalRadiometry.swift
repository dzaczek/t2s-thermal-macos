import Foundation

/// Local transfer curve for one shutter cycle, material and optical setup.
/// Inputs are signed, spatially filtered ADC differences from the closed shutter.
struct EmpiricalRadiometry {
    struct Point: Codable {
        let signal: Double
        let celsius: Double
        let fpa: Double
        // Optional for snapshots from the first experimental build.
        var minFPA: Double?
        var maxFPA: Double?
        var signalSpread: Double?
    }

    struct Window {
        private struct Reading {
            let time, signal, fpa, spread: Double
        }
        private var readings: [Reading] = []

        /// Robust centre of a 9x9 target. An edge or a clipped sample invalidates
        /// the window even when a single pixel at the crosshair seems stable.
        mutating func observe(_ signals: [Double], width: Int, height: Int, time: Double, fpa: Double) {
            guard width >= 9, height >= 9, signals.count == width * height else {
                readings.removeAll()
                return
            }
            var patch = [Double]()
            patch.reserveCapacity(81)
            for y in (height / 2 - 4)...(height / 2 + 4) {
                let start = y * width + width / 2 - 4
                patch.append(contentsOf: signals[start..<(start + 9)])
            }
            guard patch.allSatisfy({ $0.isFinite }) else { readings.removeAll(); return }
            patch.sort()
            append(time: time, signal: patch[40], fpa: fpa, spread: patch[72] - patch[8])
        }

        mutating func append(time: Double, signal: Double, fpa: Double, spread: Double = 0) {
            guard time.isFinite, signal.isFinite, fpa.isFinite, (0...16).contains(spread) else {
                readings.removeAll()
                return
            }
            if let last = readings.last, time <= last.time || time - last.time > 0.3 {
                readings.removeAll()
            }
            readings.append(Reading(time: time, signal: signal, fpa: fpa, spread: spread))
            if readings.count > 15 { readings.removeFirst() }
        }

        func sample(at time: Double, celsius: Double) -> Point? {
            guard readings.count == 15, let last = readings.last,
                  (0...0.5).contains(time - last.time), celsius.isFinite else { return nil }
            let signals = readings.map(\.signal).sorted()
            let fpa = readings.map(\.fpa).sorted()
            // One transient is tolerable in the middle, never on confirmation.
            let spread = signals[13] - signals[1]
            guard spread <= 8, abs(last.signal - signals[7]) <= 8,
                  fpa[14] - fpa[0] <= 1 else { return nil }
            return Point(signal: signals[7], celsius: celsius, fpa: fpa[7],
                         minFPA: fpa[0], maxFPA: fpa[14],
                         signalSpread: max(spread, readings.map(\.spread).max() ?? 0))
        }
    }

    struct Problem: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    /// Exact cubic on each side of the middle anchor, including fractional
    /// counts. Checks and live pixels must go through the same function.
    private struct Curve {
        let a, b, c: Point
        let left, right, middle: Double

        init(_ points: [Point]) {
            a = points[0]; b = points[1]; c = points[2]
            left = (b.celsius - a.celsius) / (b.signal - a.signal)
            right = (c.celsius - b.celsius) / (c.signal - b.signal)
            middle = 2 * left * right / (left + right)
        }

        func temperature(_ x: Double) -> Double {
            guard x >= a.signal, x <= c.signal else { return .nan }
            let (start, end, m0, m1) = x < b.signal ? (a, b, left, middle) : (b, c, middle, right)
            let span = end.signal - start.signal
            let u = (x - start.signal) / span
            let change = end.celsius - start.celsius
            let bend = (1 - u) * (span * m0 - change) + u * (change - span * m1)
            return start.celsius + u * (change + (1 - u) * bend)
        }
    }

    let points: [Point]
    let checkErrors: [Double]
    private let curve: Curve
    private let allowedFPA: ClosedRange<Double>

    // Include every calibration frame and the shutter, not just five averages.
    private static func driftLimits(_ points: [Point], referenceFPA: Double) throws -> ClosedRange<Double> {
        var low = referenceFPA, high = referenceFPA
        guard referenceFPA.isFinite else { throw Problem("Missing sensor temperature. Repeat NUC.") }
        for p in points {
            let lo = p.minFPA ?? p.fpa, hi = p.maxFPA ?? p.fpa
            guard lo.isFinite, hi.isFinite, lo <= p.fpa, p.fpa <= hi else {
                throw Problem("Invalid sensor temperature. Repeat NUC.")
            }
            low = min(low, lo)
            high = max(high, hi)
        }
        guard high - low <= 1 else {
            throw Problem("Sensor drift exceeds 1°C. Let the camera stabilise, repeat NUC and start again.")
        }
        return (high - 1)...(low + 1)
    }

    /// Called at each prompt so a poor sample can be repeated on its own.
    static func validate(_ points: [Point], high: Bool, referenceFPA: Double) throws {
        guard (1...5).contains(points.count) else { throw Problem("Expected one to five points.") }
        let maximum = high ? 450.0 : 120.0
        for p in points {
            guard (-16383...16383).contains(p.signal), (-20...maximum).contains(p.celsius) else {
                throw Problem("Use a valid signal and a temperature between −20 and \(Int(maximum))°C.")
            }
        }
        _ = try driftLimits(points, referenceFPA: referenceFPA)
        let order = [0, 3, 1, 4, 2].filter { $0 < points.count }
        for (i, j) in zip(order, order.dropFirst()) {
            let a = points[i], b = points[j]
            let isAnchorPair = i < 3 && j < 3
            let spacing = isAnchorPair ? 6.0 : 3.0
            guard b.celsius - a.celsius >= spacing else {
                throw Problem("Check the order. Leave at least 6°C between anchors and 3°C to each check.")
            }
            guard b.signal - a.signal >= (isAnchorPair ? 32 : 16) else {
                throw Problem("Signal did not rise enough. Use a wider span and a uniform target.")
            }
        }
        guard points.count >= 3 else { return }
        let curve = Curve(points)
        for (index, p) in points.enumerated() {
            if let spread = p.signalSpread {
                let slope = p.signal < curve.b.signal ? curve.left : curve.right
                guard spread >= 0, spread * slope <= 2 else {
                    throw Problem("Point \(index + 1) is too noisy for this temperature span. Use a larger, uniform target.")
                }
            }
            guard index >= 3 else { continue }
            let a = points[index - 3].celsius, b = points[index - 2].celsius
            let fraction = (p.celsius - a) / (b - a)
            guard (0.25...0.75).contains(fraction) else {
                throw Problem(String(format: "Check too close to an anchor. Aim near %.1f°C.", (a + b) / 2))
            }
            let error = curve.temperature(p.signal) - p.celsius
            guard abs(error) <= 2 else {
                throw Problem(String(format: "Check error %+.2f°C exceeds 2°C. Verify the target and reference before retrying.", error))
            }
        }
    }

    init(validating samples: [Point], high: Bool, referenceFPA: Double) throws {
        guard samples.count == 5 else { throw Problem("Three anchors and two independent checks required.") }
        try Self.validate(samples, high: high, referenceFPA: referenceFPA)
        let fit = Curve(samples)
        points = samples
        curve = fit
        checkErrors = samples.suffix(2).map { fit.temperature($0.signal) - $0.celsius }
        allowedFPA = try Self.driftLimits(samples, referenceFPA: referenceFPA)
    }

    /// A new target checks the current setup without participating in the fit.
    func verificationError(for point: Point) throws -> Double {
        guard allowedFPA.contains(point.minFPA ?? point.fpa),
              allowedFPA.contains(point.maxFPA ?? point.fpa),
              allowedFPA.contains(point.fpa) else {
            throw Problem("Sensor drift exceeds 1°C. Repeat NUC and rebuild the profile.")
        }
        let measured = curve.temperature(point.signal)
        guard measured.isFinite, (curve.a.celsius...curve.c.celsius).contains(point.celsius) else {
            throw Problem("Use a reference well inside the profile span. Signal or reference is outside it.")
        }
        let slope = point.signal < curve.b.signal ? curve.left : curve.right
        guard (point.signalSpread ?? 0) * slope <= 2 else {
            throw Problem("The reference varies too much. Use a uniform target and retry.")
        }
        return measured - point.celsius
    }

    struct Frame {
        let temperatures: [Double]
        let missing: Int
    }

    /// A drift failure affects the whole image. Outside the fitted span,
    /// individual pixels have no reading and must never be clamped to a limit.
    func decode(_ signals: [Double], fpa: Double) -> Frame? {
        guard allowedFPA.contains(fpa) else { return nil }
        var missing = 0
        let temperatures = signals.map { x in
            let t = curve.temperature(x)
            if !t.isFinite { missing += 1 }
            return t
        }
        return Frame(temperatures: temperatures, missing: missing)
    }
}
