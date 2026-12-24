import AppKit
import CoreImage
import Vision

/// Projective mapping between normalized, top-down RGB and displayed IR.
struct PlaneHomography: Codable, Equatable {
    var m: [Double]
    static let identity = PlaneHomography(m: [1, 0, 0, 0, 1, 0, 0, 0, 1])

    func project(_ p: CGPoint) -> CGPoint? {
        guard m.count == 9, m.allSatisfy(\.isFinite), p.x.isFinite, p.y.isFinite else { return nil }
        let w = m[6] * p.x + m[7] * p.y + m[8]
        guard abs(w) > 1e-9 else { return nil }
        let q = CGPoint(x: (m[0] * p.x + m[1] * p.y + m[2]) / w,
                        y: (m[3] * p.x + m[4] * p.y + m[5]) / w)
        return q.x.isFinite && q.y.isFinite ? q : nil
    }
    func followed(by next: PlaneHomography) -> PlaneHomography {
        var result = [Double](repeating: 0, count: 9)
        for r in 0..<3 { for c in 0..<3 { for k in 0..<3 { result[r * 3 + c] += next.m[r * 3 + k] * m[k * 3 + c] } } }
        return PlaneHomography(m: result)
    }
    var inverse: PlaneHomography? {
        guard m.count == 9 else { return nil }
        let a = m[0], b = m[1], c = m[2], d = m[3], e = m[4], f = m[5], g = m[6], h = m[7], i = m[8]
        let determinant = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
        guard determinant.isFinite, abs(determinant) > 1e-10 else { return nil }
        return PlaneHomography(m: [e*i-f*h, c*h-b*i, b*f-c*e, f*g-d*i, a*i-c*g, c*d-a*f,
                                    d*h-e*g, b*g-a*h, a*e-b*d].map { $0 / determinant })
    }
    static let corners = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
    var isValid: Bool {
        guard m.count == 9, m.allSatisfy(\.isFinite), inverse != nil else { return false }
        let weights = Self.corners.map { m[6] * $0.x + m[7] * $0.y + m[8] }
        guard weights.allSatisfy({ $0 > 1e-6 }) || weights.allSatisfy({ $0 < -1e-6 }) else { return false }
        let points = Self.corners.compactMap(project)
        guard points.count == 4, points.allSatisfy({ abs($0.x) < 20 && abs($0.y) < 20 }) else { return false }
        return PlaneFitter.area(points) > 0.001
    }
    static func rotation(_ turns: Int) -> PlaneHomography {
        switch (turns % 4 + 4) % 4 {
        case 1: return .init(m: [0, -1, 1, 1, 0, 0, 0, 0, 1])
        case 2: return .init(m: [-1, 0, 1, 0, -1, 1, 0, 0, 1])
        case 3: return .init(m: [0, 1, 0, -1, 0, 1, 0, 0, 1])
        default: return .identity
        }
    }
}

struct PlaneCalibration: Codable, Equatable {
    var name: String
    var transform: PlaneHomography
    var irRotation: Int
    var rgbAspect: Double
    var rms: Double
    var pointCount: Int
    var isValid: Bool {
        transform.isValid && (0..<4).contains(irRotation) && rgbAspect.isFinite && rgbAspect > 0
            && rms.isFinite && rms >= 0 && rms <= 5 && (4...30).contains(pointCount)
    }
    func oriented(to rotation: ImageRotation) -> PlaneCalibration {
        var copy = self
        copy.transform = transform.followed(by: .rotation(rotation.rawValue - irRotation))
        copy.irRotation = rotation.rawValue
        return copy
    }
}

enum PlaneFitter {
    struct Pair { var rgb: CGPoint; var ir: CGPoint }
    struct Fit { let transform: PlaneHomography; let rms: Double; let errors: [Double] }
    enum Failure: LocalizedError {
        case message(String)
        var errorDescription: String? { if case let .message(text) = self { return text }; return nil }
    }
    static func area(_ points: [CGPoint]) -> Double {
        guard points.count >= 3 else { return 0 }
        return abs(points.indices.reduce(0.0) { value, i in
            let a = points[i], b = points[(i + 1) % points.count]
            return value + a.x * b.y - a.y * b.x
        }) / 2
    }
    private static func spread(_ points: [CGPoint]) -> Double {
        let n = Double(points.count), x = points.reduce(0) { $0 + Double($1.x) } / Double(points.count)
        let y = points.reduce(0) { $0 + Double($1.y) } / n
        let xx = points.reduce(0) { $0 + pow(Double($1.x) - x, 2) } / n
        let yy = points.reduce(0) { $0 + pow(Double($1.y) - y, 2) } / n
        let xy = points.reduce(0) { $0 + (Double($1.x) - x) * (Double($1.y) - y) } / n
        return (xx + yy - hypot(xx - yy, 2 * xy)) / 2
    }
    // With at least five remaining pairs the fit is overdetermined. Flag
    // only a clear improvement, and never silently discard a user's point.
    static func suspect(_ pairs: [Pair], irSize: CGSize) -> (index: Int, error: Double)? {
        guard (6...30).contains(pairs.count) else { return nil }
        var candidates: [(index: Int, error: Double, rms: Double)] = []
        for i in pairs.indices {
            var rest = pairs
            let omitted = rest.remove(at: i)
            guard let fit = try? fit(rest, irSize: irSize),
                  let predicted = fit.transform.project(omitted.rgb) else { continue }
            let error = hypot((predicted.x - omitted.ir.x) * irSize.width,
                              (predicted.y - omitted.ir.y) * irSize.height)
            if error > max(5, 3 * fit.rms) {
                candidates.append((i, error, fit.rms))
            }
        }
        candidates.sort { $0.rms < $1.rms }
        guard let best = candidates.first else { return nil }
        if candidates.count > 1 && candidates[1].rms < best.rms * 1.5 + 0.1 { return nil }
        return (best.index, best.error)
    }

    static func fit(_ pairs: [Pair], irSize: CGSize) throws -> Fit {
        guard (4...30).contains(pairs.count), irSize.width > 0, irSize.height > 0 else {
            throw Failure.message("Mark 4–30 matching points, spread across the same flat surface.")
        }
        let source = pairs.map(\.rgb), target = pairs.map(\.ir)
        guard (source + target).allSatisfy({ $0.x.isFinite && $0.y.isFinite && (0...1).contains($0.x) && (0...1).contains($0.y) }),
              spread(source) > 0.0005, spread(target) > 0.0005 else {
            throw Failure.message("Points are too close or nearly on one line. Mark corners around the board.")
        }
        // Centre and scale coordinates before solving the eight projective
        // coefficients; reject a singular system instead of guessing a warp.
        func normalization(_ points: [CGPoint]) -> PlaneHomography {
            let x = points.reduce(0) { $0 + $1.x } / Double(points.count)
            let y = points.reduce(0) { $0 + $1.y } / Double(points.count)
            let distance = points.reduce(0) { $0 + hypot($1.x - x, $1.y - y) } / Double(points.count)
            let s = sqrt(2) / max(distance, 1e-9)
            return .init(m: [s, 0, -s*x, 0, s, -s*y, 0, 0, 1])
        }
        let ns = normalization(source), nt = normalization(target)
        var normal = Array(repeating: [Double](repeating: 0, count: 9), count: 8)
        for pair in pairs {
            let p = ns.project(pair.rgb)!, q = nt.project(pair.ir)!
            let rows = [[p.x, p.y, 1, 0, 0, 0, -q.x*p.x, -q.x*p.y, q.x],
                        [0, 0, 0, p.x, p.y, 1, -q.y*p.x, -q.y*p.y, q.y]]
            for row in rows { for i in 0..<8 { for j in 0..<9 { normal[i][j] += row[i] * row[j] } } }
        }
        for column in 0..<8 {
            let pivot = (column..<8).max { abs(normal[$0][column]) < abs(normal[$1][column]) }!
            guard abs(normal[pivot][column]) > 1e-9 else { throw Failure.message("Ambiguous point geometry. Replace duplicate or aligned points.") }
            normal.swapAt(column, pivot)
            let divisor = normal[column][column]
            for j in column..<9 { normal[column][j] /= divisor }
            for row in 0..<8 where row != column {
                let factor = normal[row][column]
                for j in column..<9 { normal[row][j] -= factor * normal[column][j] }
            }
        }
        let normalized = PlaneHomography(m: normal.map { $0[8] } + [1])
        var transform = ns.followed(by: normalized).followed(by: nt.inverse!)
        guard abs(transform.m[8]) > 1e-9 else { throw Failure.message("Perspective is too extreme. Check the point order.") }
        let scale = transform.m[8]; transform.m = transform.m.map { $0 / scale }
        guard transform.isValid else { throw Failure.message("Invalid or folded perspective. Check matching point numbers.") }
        let errors = pairs.map { pair -> Double in
            let p = transform.project(pair.rgb)!
            return hypot((p.x - pair.ir.x) * irSize.width, (p.y - pair.ir.y) * irSize.height)
        }
        let rms = sqrt(errors.reduce(0) { $0 + $1 * $1 } / Double(errors.count))
        guard rms <= 5, (errors.max() ?? 0) <= 10 else {
            throw Failure.message(String(format: "Error %.2f IR px. Check point pairs and use a single surface height.", rms))
        }
        return Fit(transform: transform, rms: rms, errors: errors)
    }
}

struct PlaneSnapshot {
    let rgb: CGImage
    let rgbDisplay: CGImage
    let thermal: CGImage
    let rotation: ImageRotation
    let rgbAngle: Double
    let rgbMirror: Bool
    let generation: Int
    let deviceID: String
    let arrivalDeltaMS: Double

    func nativeRGB(_ displayed: CGPoint) -> CGPoint {
        let p = RGBHandDetector.nativePoint(CGPoint(x: displayed.x, y: 1 - displayed.y),
            source: CGSize(width: rgb.width, height: rgb.height),
            oriented: CGSize(width: rgbDisplay.width, height: rgbDisplay.height), degrees: rgbAngle, mirrored: rgbMirror)
        let scale = min(256 / Double(rgb.width), 192 / Double(rgb.height))
        return CGPoint(x: 0.5 + (p.x - 128) / (Double(rgb.width) * scale),
                       y: 0.5 + (p.y - 96) / (Double(rgb.height) * scale))
    }
}

enum PlaneImages {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    static func thermal(_ values: [Double], width: Int, height: Int) -> CGImage? {
        guard values.count == width * height, values.allSatisfy(\.isFinite) else { return nil }
        let sorted = values.sorted(), low = sorted[values.count / 100], high = sorted[values.count * 99 / 100]
        let bytes = values.map { UInt8(max(0, min(255, ($0 - low) / max(0.01, high - low) * 255))) }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    static func warp(_ image: CGImage, transform: PlaneHomography, width: Int, height: Int) -> CGImage? {
        guard transform.isValid, width > 0, height > 0 else { return nil }
        let p = PlaneHomography.corners.compactMap(transform.project)
        func vector(_ i: Int) -> CIVector { CIVector(x: p[i].x * CGFloat(width), y: (1 - p[i].y) * CGFloat(height)) }
        let filter = CIFilter(name: "CIPerspectiveTransform", parameters: [kCIInputImageKey: CIImage(cgImage: image),
            "inputTopLeft": vector(0), "inputTopRight": vector(1), "inputBottomRight": vector(2), "inputBottomLeft": vector(3)])
        guard let output = filter?.outputImage else { return nil }
        return context.createCGImage(output, from: CGRect(x: 0, y: 0, width: width, height: height))
    }
    static func overlay(rgb: CGImage, thermal: CGImage, transform: PlaneHomography, contours: Bool) -> CGImage? {
        let w = thermal.width * 3, h = thermal.height * 3
        guard let warped = warp(rgb, transform: transform, width: w, height: h),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.draw(warped, in: rect); ctx.setAlpha(0.5); ctx.draw(thermal, in: rect); ctx.setAlpha(1)
        if contours {
            // Colorize independent edge maps; disagreement remains visible.
            for (image, color) in [(warped, CIColor(red: 1, green: 0.3, blue: 0.8)), (thermal, CIColor(red: 0, green: 1, blue: 0.8))] {
                let input = CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: Double(w) / Double(image.width), y: Double(h) / Double(image.height)))
                let edges = input.applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 2])
                    .applyingFilter("CIMaskToAlpha")
                    .applyingFilter("CIFalseColor", parameters: ["inputColor0": color, "inputColor1": color])
                if let edge = context.createCGImage(edges, from: rect) { ctx.draw(edge, in: rect) }
            }
        }
        return ctx.makeImage()
    }
    /// Suggestions only. Restrict detection to the user's board area and
    /// decline ambiguous scenes instead of silently picking arbitrary objects.
    static func rectangle(_ image: CGImage, region: CGRect) throws -> [CGPoint] {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 8; request.minimumConfidence = 0.6
        request.minimumAspectRatio = 0.15; request.minimumSize = 0.08; request.quadratureTolerance = 35
        request.regionOfInterest = CGRect(x: region.minX, y: 1 - region.maxY, width: region.width, height: region.height)
        try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
        func points(_ r: VNRectangleObservation) -> [CGPoint] {
            [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft].map { CGPoint(x: $0.x, y: 1 - $0.y) }
        }
        let results = (request.results ?? []).sorted { PlaneFitter.area(points($0)) > PlaneFitter.area(points($1)) }
        guard let first = results.first else { throw PlaneFitter.Failure.message("No clear board outline. Tighten the board area or mark matching corners manually.") }
        if results.count > 1, PlaneFitter.area(points(results[1])) > PlaneFitter.area(points(first)) * 0.6 {
            throw PlaneFitter.Failure.message("Several outlines look plausible. Select a smaller board area or mark points manually.")
        }
        return points(first)
    }
}
