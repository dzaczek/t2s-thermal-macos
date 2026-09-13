import Foundation
import CoreGraphics

/// Fits common motion, rather than assuming that RGB brightness is thermal
/// brightness. The result is a candidate: the user previews and accepts it.
enum MotionAlignment {
    struct Observation {
        let rgb: CGPoint
        let thermal: CGPoint
        var time: TimeInterval? = nil
        var rgbTime: TimeInterval? = nil
    }
    struct Result { let alignment: RGBAlignment; let error: Double; let inliers: Int }
    enum FitFailure: String {
        case tooFewPairs, insufficientMotion, inconsistentPairs, excessiveError, validationFailed, invalidTransform
    }
    struct Assessment {
        let result: Result?
        let failure: FitFailure?
        let message: String
    }
    struct Detection {
        var point: CGPoint?
        var reason: String
        var mask: [Bool] = []
    }

    /// Locate the dominant connected foreground object against an empty-scene
    /// reference, rather than the union of a hand's previous/current positions.
    static func foregroundCentre(current: [Double], background: [Double], threshold: Double) -> CGPoint? {
        detectForeground(current: current, background: background, threshold: threshold).point
    }

    static func detectForeground(current: [Double], background: [Double], threshold: Double) -> Detection {
        let w = 64, h = 48
        guard current.count == w * h, background.count == current.count,
              current.allSatisfy(\.isFinite), background.allSatisfy(\.isFinite) else {
            return Detection(reason: "Waiting for valid frames/background")
        }
        let differences = zip(current, background).map(-)
        let sorted = differences.sorted()
        let drift = sorted[sorted.count / 2]
        let deviations = differences.map { abs($0 - drift) }.sorted()
        let limit = max(threshold, deviations[deviations.count / 2] * 5)
        let mask = differences.map { abs($0 - drift) > limit }
        return detectMask(mask)
    }

    /// Thermal difference magnitude includes a cold ghost wherever a hand
    /// was present in the reference. Extract the complete *current* warm
    /// silhouette instead. Positive change only confirms that this component
    /// is a new target, rather than a stationary warm object in the room.
    static func detectThermalHand(current: [Double], background: [Double], threshold: Double = 0.8) -> Detection {
        guard current.count == 64 * 48, background.count == current.count,
              current.allSatisfy(\.isFinite), background.allSatisfy(\.isFinite) else {
            return Detection(reason: "Waiting for valid IR frames/background")
        }
        let scene = current.sorted()[current.count / 2]
        let deviation = current.map { abs($0 - scene) }.sorted()[current.count / 2]
        let warmth = max(threshold, deviation * 3)
        let difference = zip(current, background).map(-)
        let drift = difference.sorted()[difference.count / 2]
        let noise = difference.map { abs($0 - drift) }.sorted()[difference.count / 2]
        let change = max(threshold, noise * 5)
        let warm = current.map { $0 > scene + warmth }
        let appeared = difference.map { $0 - drift > change }
        return detectMask(warm, positiveSupport: appeared)
    }

    private static func detectMask(_ mask: [Bool], positiveSupport: [Bool]? = nil) -> Detection {
        let w = 64, h = 48
        let changed = mask.filter { $0 }.count
        guard changed >= 12 else {
            return Detection(reason: positiveSupport == nil
                ? "No contrast against background — remove hand and restart"
                : "No warm palm — use a cooler, plain background", mask: mask)
        }
        guard changed < w * h * 45 / 100 else {
            return Detection(reason: "Too much scene movement — keep cameras/background still", mask: mask)
        }
        var visited = [Bool](repeating: false, count: mask.count)
        var components: [[Int]] = []
        for start in mask.indices where mask[start] && !visited[start] {
            var pixels = [start], head = 0
            visited[start] = true
            while head < pixels.count {
                let index = pixels[head]; head += 1
                let x = index % w, y = index / w
                for yy in max(0, y - 1)...min(h - 1, y + 1) {
                    for xx in max(0, x - 1)...min(w - 1, x + 1) {
                        let neighbour = yy * w + xx
                        if mask[neighbour] && !visited[neighbour] {
                            visited[neighbour] = true; pixels.append(neighbour)
                        }
                    }
                }
            }
            if pixels.count >= 12 {
                if let positiveSupport {
                    let appeared = pixels.filter { positiveSupport[$0] }.count
                    guard appeared >= max(8, pixels.count / 10) else { continue }
                }
                components.append(pixels)
            }
        }
        components.sort { $0.count > $1.count }
        if components.isEmpty, positiveSupport != nil {
            return Detection(reason: "No new warm palm — remove hand during background capture, then retry", mask: mask)
        }
        guard let object = components.first,
              components.count < 2 || object.count >= components[1].count * 2 else {
            return Detection(reason: "No single clear foreground object", mask: mask)
        }
        let xs = object.map { $0 % w }, ys = object.map { $0 / w }
        guard xs.max()! - xs.min()! >= 3, ys.max()! - ys.min()! >= 3 else {
            return Detection(reason: "Object is too small — bring hand closer", mask: mask)
        }
        // The hand normally connects to an arm leaving the frame. Locate the
        // thick palm core with distance to the silhouette boundary, instead of
        // rejecting that entire component or tracking the forearm's centroid.
        var distance = [Double](repeating: 0, count: w * h)
        for i in object { distance[i] = i % w == 0 || i % w == w - 1 || i / w == 0 || i / w == h - 1 ? 1 : 10000 }
        for y in 0..<h { for x in 0..<w {
            let i = y * w + x
            if x > 0 { distance[i] = min(distance[i], distance[i - 1] + 1) }
            if y > 0 { distance[i] = min(distance[i], distance[i - w] + 1) }
            if x > 0 && y > 0 { distance[i] = min(distance[i], distance[i - w - 1] + sqrt(2)) }
            if x + 1 < w && y > 0 { distance[i] = min(distance[i], distance[i - w + 1] + sqrt(2)) }
        }}
        for y in (0..<h).reversed() { for x in (0..<w).reversed() {
            let i = y * w + x
            if x + 1 < w { distance[i] = min(distance[i], distance[i + 1] + 1) }
            if y + 1 < h { distance[i] = min(distance[i], distance[i + w] + 1) }
            if x + 1 < w && y + 1 < h { distance[i] = min(distance[i], distance[i + w + 1] + sqrt(2)) }
            if x > 0 && y + 1 < h { distance[i] = min(distance[i], distance[i + w - 1] + sqrt(2)) }
        }}
        let radius = distance.max()!
        guard radius >= 2 else { return Detection(reason: "No clear palm — show an open hand closer", mask: mask) }
        let core = object.filter { distance[$0] >= radius * 0.85 }
        let weight = core.reduce(0.0) { $0 + pow(distance[$1], 4) }
        let cx = core.reduce(0.0) { $0 + (Double($1 % w) + 0.5) * pow(distance[$1], 4) } / weight
        let cy = core.reduce(0.0) { $0 + (Double($1 / w) + 0.5) * pow(distance[$1], 4) } / weight
        guard min(cx, Double(w) - cx, cy, Double(h) - cy) > radius * 1.4 else {
            return Detection(reason: "Palm is clipped — move it toward the centre", mask: mask)
        }
        var selected = [Bool](repeating: false, count: mask.count)
        for i in object { selected[i] = true }
        return Detection(point: CGPoint(x: cx * 4, y: cy * 4),
                         reason: positiveSupport == nil ? "Palm core found" : "Current warm palm found", mask: selected)
    }

    static func detectionPreview(values: [Double], detection: Detection) -> CGImage? {
        guard values.count == 64 * 48, values.allSatisfy(\.isFinite) else { return nil }
        let lo = values.min()!, span = max(1, values.max()! - lo)
        var pixels = [UInt8](repeating: 255, count: values.count * 4)
        for i in values.indices {
            let grey = UInt8(max(0, min(255, (values[i] - lo) / span * 180 + 30)))
            let foreground = detection.mask.count == values.count && detection.mask[i]
            pixels[i * 4] = foreground && detection.point == nil ? 255 : grey
            pixels[i * 4 + 1] = foreground && detection.point != nil ? 255 : grey
            pixels[i * 4 + 2] = grey
            if let point = detection.point,
               hypot(Double(i % 64) + 0.5 - point.x / 4, Double(i / 64) + 0.5 - point.y / 4) < 1.5 {
                pixels[i * 4] = 0; pixels[i * 4 + 1] = 255; pixels[i * 4 + 2] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: 64, height: 48, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Detector masks stay in native sensor coordinates. Present their image
    /// and cyan point together in the user's mounting orientation, without
    /// cropping to the other camera's field of view or distorting portrait views.
    static func orientedPreview(_ image: CGImage, degrees: Double, mirrored: Bool = false) -> CGImage? {
        guard degrees.isFinite else { return nil }
        let radians = degrees * .pi / 180
        let sourceWidth = Double(image.width), sourceHeight = Double(image.height)
        let width = max(1, Int(ceil(abs(cos(radians)) * sourceWidth + abs(sin(radians)) * sourceHeight - 1e-9)))
        let height = max(1, Int(ceil(abs(sin(radians)) * sourceWidth + abs(cos(radians)) * sourceHeight - 1e-9)))
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: Double(width) / 2, y: Double(height) / 2)
        ctx.rotate(by: -radians)
        ctx.scaleBy(x: mirrored ? -1 : 1, y: 1)
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: -sourceWidth / 2, y: -sourceHeight / 2,
                                   width: sourceWidth, height: sourceHeight))
        return ctx.makeImage()
    }

    /// Motion masks use native 256×192 coordinates. The fit targets displayed
    /// IR axes, centred on the same origin as RGB, including portrait IR views.
    static func orientedThermalPoint(_ point: CGPoint, rotation: ImageRotation) -> CGPoint {
        let x = point.x - 128, y = point.y - 96
        let offset: CGPoint
        switch rotation {
        case .none: offset = CGPoint(x: x, y: y)
        case .right: offset = CGPoint(x: -y, y: x)
        case .upsideDown: offset = CGPoint(x: -x, y: -y)
        case .left: offset = CGPoint(x: y, y: -x)
        }
        return CGPoint(x: offset.x + 128, y: offset.y + 96)
    }

    static func motionCentre(current: [Double], previous: [Double], threshold: Double) -> CGPoint? {
        let w = 64, h = 48
        guard current.count == w * h, previous.count == current.count else { return nil }
        let mask = zip(current, previous).map { abs($0 - $1) > threshold }
        var count = 0, sx = 0.0, sy = 0.0
        for y in 1..<(h - 1) { for x in 1..<(w - 1) where mask[y * w + x] {
            var neighbours = 0
            for dy in -1...1 { for dx in -1...1 where mask[(y + dy) * w + x + dx] { neighbours += 1 } }
            if neighbours >= 4 { count += 1; sx += Double(x) + 0.5; sy += Double(y) + 0.5 }
        }}
        // Reject sensor noise and whole-scene changes (camera movement / lighting).
        guard count >= 12, count < w * h / 3 else { return nil }
        return CGPoint(x: sx / Double(count) * 4, y: sy / Double(count) * 4)
    }

    private struct Model {
        var a: Double, b: Double, x: Double, y: Double
        var mirror: Bool
        func source(_ p: CGPoint) -> CGPoint { CGPoint(x: (mirror ? 256 - p.x : p.x) - 128, y: p.y - 96) }
        func error(_ o: Observation) -> Double {
            let p = source(o.rgb)
            return hypot(a * p.x - b * p.y + x + 128 - o.thermal.x,
                         b * p.x + a * p.y + y + 96 - o.thermal.y)
        }
    }

    private static func solve(_ values: [Observation], mirrored: Bool) -> Model? {
        guard values.count >= 2 else { return nil }
        let n = Double(values.count)
        let src = values.map { CGPoint(x: (mirrored ? 256 - $0.rgb.x : $0.rgb.x) - 128, y: $0.rgb.y - 96) }
        let sx = src.reduce(0) { $0 + $1.x } / n, sy = src.reduce(0) { $0 + $1.y } / n
        let tx = values.reduce(0) { $0 + $1.thermal.x - 128 } / n
        let ty = values.reduce(0) { $0 + $1.thermal.y - 96 } / n
        var denominator = 0.0, aa = 0.0, bb = 0.0
        for (s, o) in zip(src, values) {
            let x = s.x - sx, y = s.y - sy, u = o.thermal.x - 128 - tx, v = o.thermal.y - 96 - ty
            denominator += x * x + y * y; aa += x * u + y * v; bb += x * v - y * u
        }
        guard denominator > 100 else { return nil }
        let a = aa / denominator, b = bb / denominator
        guard RGBAlignment.scaleRange.contains(hypot(a, b)) else { return nil }
        return Model(a: a, b: b, x: tx - a * sx + b * sy, y: ty - b * sx - a * sy, mirror: mirrored)
    }

    /// Principal-axis spread is independent of camera mounting. RGB can have
    /// a much wider field of view than IR, so do not demand >10 px on each
    /// native RGB axis. Keep a noise floor and reject nearly straight paths.
    private static func spread(_ values: [Observation]) -> (major: Double, minor: Double) {
        guard !values.isEmpty else { return (0, 0) }
        let n = Double(values.count)
        let mx = values.reduce(0) { $0 + $1.rgb.x } / n
        let my = values.reduce(0) { $0 + $1.rgb.y } / n
        let xx = values.reduce(0) { $0 + pow($1.rgb.x - mx, 2) } / n
        let yy = values.reduce(0) { $0 + pow($1.rgb.y - my, 2) } / n
        let xy = values.reduce(0) { $0 + ($1.rgb.x - mx) * ($1.rgb.y - my) } / n
        let delta = hypot(xx - yy, 2 * xy)
        return (sqrt(max(0, (xx + yy + delta) / 2)), sqrt(max(0, (xx + yy - delta) / 2)))
    }

    private static func hasCoverage(_ values: [Observation]) -> Bool {
        let s = spread(values)
        return s.major >= 6 && s.minor >= 2.5 && s.minor >= s.major * 0.2
    }

    static func fit(_ observations: [Observation], base: RGBAlignment) -> Result? {
        assess(observations, base: base).result
    }

    static func assess(_ observations: [Observation], base: RGBAlignment) -> Assessment {
        let finite = observations.filter { [$0.rgb.x, $0.rgb.y, $0.thermal.x, $0.thermal.y].allSatisfy(\.isFinite) }
        // Bound robust-fit cost while retaining the entire motion path.
        let values = finite.count <= 80 ? finite : (0..<80).map { finite[$0 * (finite.count - 1) / 79] }
        func failure(_ reason: FitFailure, _ message: String) -> Assessment {
            Assessment(result: nil, failure: reason, message: message)
        }
        guard values.count >= 20 else {
            return failure(.tooFewPairs, "Only \(values.count)/20 valid pairs. Keep the palm visible in both detector views.")
        }
        let coverage = spread(values)
        guard hasCoverage(values) else {
            return failure(.insufficientMotion, String(format:
                "Motion covers too little of the RGB view (spread %.1f / %.1f px). Visit several positions across and above/below the centre; pause at each.", coverage.major, coverage.minor))
        }
        let training = values.enumerated().filter { $0.offset % 4 != 0 }.map(\.element)
        let validation = values.enumerated().filter { $0.offset % 4 == 0 }.map(\.element)
        var best: Model?, bestCount = 0, bestError = Double.infinity
        var largestConsensus = 0, lowestError = Double.infinity, mostValidated = 0
        var passedError = false, passedValidation = false
        for mirrored in [false, true] {
            for i in 0..<training.count { for j in (i + 1)..<training.count {
                guard hypot(training[i].rgb.x - training[j].rgb.x, training[i].rgb.y - training[j].rgb.y) > 16,
                      let model = solve([training[i], training[j]], mirrored: mirrored) else { continue }
                var inliers = training.filter { model.error($0) <= 8 }
                largestConsensus = max(largestConsensus, inliers.count)
                guard inliers.count >= max(12, training.count * 7 / 10),
                      let initial = solve(inliers, mirrored: mirrored) else { continue }
                inliers = training.filter { initial.error($0) <= 8 }
                guard inliers.count >= max(12, training.count * 7 / 10), hasCoverage(inliers),
                      let refined = solve(inliers, mirrored: mirrored) else { continue }
                let error = inliers.reduce(0) { $0 + pow(refined.error($1), 2) } / Double(inliers.count)
                lowestError = min(lowestError, error)
                guard error <= 25 else { continue }
                passedError = true
                let validated = validation.filter { refined.error($0) <= 10 }.count
                mostValidated = max(mostValidated, validated)
                guard validated >= max(4, validation.count * 3 / 4) else { continue }
                passedValidation = true
                // Reject an invalid candidate here: it must not hide another
                // model that passes all accuracy and held-out checks.
                var candidate = base
                candidate.x = refined.x; candidate.y = refined.y
                candidate.zoom = hypot(refined.a, refined.b)
                candidate.degrees = atan2(refined.b, refined.a) * 180 / .pi
                guard candidate.isValid else { continue }
                if inliers.count > bestCount || (inliers.count == bestCount && error < bestError) {
                    best = refined; bestCount = inliers.count; bestError = error
                }
            }}
        }
        guard let best else {
            if passedValidation { return failure(.invalidTransform, "Fitted position or scale is outside the supported range. Check the shared field of view.") }
            if passedError {
                return failure(.validationFailed, "Match was not repeatable: \(mostValidated)/\(validation.count) check pairs agree. Keep distance/pose steady and pause for one second at each position.")
            }
            if lowestError.isFinite {
                return failure(.excessiveError, String(format: "Alignment error %.1f IR px exceeds 5 px. Check that cyan dots mark the same palm location; pause at each position to reduce timing error.", sqrt(lowestError)))
            }
            return failure(.inconsistentPairs, "Only \(largestConsensus)/\(training.count) fitting pairs agree. Check both cyan palm dots; hold the same pose and pause at several positions. Camera delay or different detections can cause this.")
        }
        var settings = base
        settings.plane = nil
        settings.x = best.x; settings.y = best.y
        settings.zoom = hypot(best.a, best.b)
        settings.degrees = atan2(best.b, best.a) * 180 / .pi
        settings.mirrored = best.mirror; settings.mode = 2; settings.alpha = 0.5
        guard settings.isValid else { return failure(.invalidTransform, "Fitted transform is outside the supported range.") }
        let result = Result(alignment: settings, error: sqrt(bestError), inliers: bestCount)
        return Assessment(result: result, failure: nil,
                          message: String(format: "Accepted: %d fitting pairs, RMS %.2f IR px", bestCount, result.error))
    }
}

final class MotionAlignmentSession {
    static let backgroundSeconds = 2.0
    static let duration = 18.0
    let started: TimeInterval
    private(set) var irRotation: ImageRotation?
    var lastTime = -Double.infinity
    private var backgroundIR: [Double] = []
    private var backgroundRGB: [Double] = []
    private(set) var backgroundFrames = 0
    private(set) var detectedIR = false
    private(set) var detectedRGB = false
    private(set) var irDetection = MotionAlignment.Detection(reason: "Waiting for background")
    private(set) var rgbDetection = MotionAlignment.Detection(reason: "Waiting for background")
    private(set) var irPreview: CGImage?
    private(set) var rgbPreview: CGImage?
    var streamIssue: String?
    var fitting = false
    var observations: [MotionAlignment.Observation] = []
    init(started: TimeInterval, irRotation: ImageRotation? = nil) {
        self.started = started
        self.irRotation = irRotation
    }

    func observe(ir: [Double], rgb: [Double], time: TimeInterval, rotation: ImageRotation,
                 rgbTime: TimeInterval? = nil, rgbHand: MotionAlignment.Detection? = nil) {
        guard irRotation == nil || irRotation == rotation else {
            streamIssue = "Waiting for IR frames in the selected orientation"
            return
        }
        irRotation = rotation
        streamIssue = nil
        guard ir.count == 64 * 48, rgb.count == ir.count,
              ir.allSatisfy(\.isFinite), rgb.allSatisfy(\.isFinite) else { return }
        if time - started < Self.backgroundSeconds {
            if backgroundFrames == 0 { backgroundIR = ir; backgroundRGB = rgb }
            else {
                let weight = 1.0 / Double(backgroundFrames + 1)
                for i in ir.indices {
                    backgroundIR[i] += (ir[i] - backgroundIR[i]) * weight
                    backgroundRGB[i] += (rgb[i] - backgroundRGB[i]) * weight
                }
            }
            backgroundFrames += 1
            irPreview = MotionAlignment.detectionPreview(values: ir, detection: irDetection)
            rgbPreview = MotionAlignment.detectionPreview(values: rgb, detection: rgbDetection)
            return
        }
        guard backgroundFrames >= 4, time - started < Self.duration else { return }
        irDetection = MotionAlignment.detectThermalHand(current: ir, background: backgroundIR)
        rgbDetection = rgbHand ?? MotionAlignment.detectForeground(current: rgb, background: backgroundRGB, threshold: 12)
        irPreview = MotionAlignment.detectionPreview(values: ir, detection: irDetection)
        rgbPreview = MotionAlignment.detectionPreview(values: rgb, detection: rgbDetection)
        let a = irDetection.point, b = rgbDetection.point
        detectedIR = a != nil; detectedRGB = b != nil
        if let a, let b {
            observations.append(.init(rgb: b, thermal: MotionAlignment.orientedThermalPoint(a, rotation: rotation),
                                      time: time - started, rgbTime: rgbTime.map { $0 - started }))
        }
    }

    var failureMessage: String {
        if backgroundFrames < 4 { return "No shared background captured. Start IR and RGB, then retry with both views live." }
        if observations.count < 20 { return "Too few hand matches. Retry with an empty background first, then keep the whole hand visible in both cameras." }
        return "Alignment rejected. Check the fit diagnostics and both palm detections."
    }
}
