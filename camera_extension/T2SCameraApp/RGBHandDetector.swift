import CoreGraphics
import Vision

/// RGB foreground thickness can lock onto a sleeve or background. Require
/// anatomical hand landmarks at camera resolution, then map the palm back to
/// the same native 256×192 aspect-fit coordinates used by the renderer.
enum RGBHandDetector {
    struct Landmark {
        let point: CGPoint
        let confidence: Float
    }

    static func detect(_ image: CGImage, degrees: Double, mirrored: Bool) -> MotionAlignment.Detection {
        guard let oriented = MotionAlignment.orientedPreview(image, degrees: degrees, mirrored: mirrored) else {
            return .init(reason: "Cannot prepare RGB hand image")
        }
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 2
        do {
            try VNImageRequestHandler(cgImage: oriented, orientation: .up).perform([request])
            let hands = request.results ?? []
            guard hands.count == 1 else {
                return .init(reason: hands.isEmpty
                    ? "No RGB hand recognised — show an open palm; check RGB angle and lighting"
                    : "Two RGB hands recognised — show only one hand")
            }
            let joints: [VNHumanHandPoseObservation.JointName] = [.wrist, .indexMCP, .middleMCP, .ringMCP, .littleMCP]
            let landmarks = try joints.map { joint -> Landmark in
                let point = try hands[0].recognizedPoint(joint)
                return Landmark(point: point.location, confidence: point.confidence)
            }
            return detection(landmarks: landmarks, source: CGSize(width: image.width, height: image.height),
                             oriented: CGSize(width: oriented.width, height: oriented.height),
                             degrees: degrees, mirrored: mirrored)
        } catch {
            return .init(reason: "RGB hand recognition unavailable: \(error.localizedDescription)")
        }
    }

    /// Vision uses lower-left normalized coordinates in the oriented image.
    /// Undo that image's rotation/mirror before aspect-fitting the native RGB.
    static func nativePoint(_ point: CGPoint, source: CGSize, oriented: CGSize,
                            degrees: Double, mirrored: Bool) -> CGPoint {
        let dx = (point.x - 0.5) * oriented.width
        let dy = (0.5 - point.y) * oriented.height
        let angle = degrees * .pi / 180
        let x = (cos(angle) * dx + sin(angle) * dy) * (mirrored ? -1 : 1)
        let y = -sin(angle) * dx + cos(angle) * dy
        let scale = min(256 / source.width, 192 / source.height)
        return CGPoint(x: 128 + x * scale, y: 96 + y * scale)
    }

    static func detection(landmarks: [Landmark], source: CGSize, oriented: CGSize,
                          degrees: Double, mirrored: Bool) -> MotionAlignment.Detection {
        guard landmarks.count == 5, landmarks.allSatisfy({
            $0.confidence >= 0.5 && $0.point.x.isFinite && $0.point.y.isFinite
                && (0.01...0.99).contains($0.point.x) && (0.01...0.99).contains($0.point.y)
        }) else { return .init(reason: "RGB palm uncertain or clipped — show the wrist and all finger bases") }
        let points = landmarks.map { nativePoint($0.point, source: source, oriented: oriented,
                                                 degrees: degrees, mirrored: mirrored) }
        let wrist = points[0]
        let knuckles = CGPoint(x: points.dropFirst().reduce(0) { $0 + $1.x } / 4,
                               y: points.dropFirst().reduce(0) { $0 + $1.y } / 4)
        guard hypot(wrist.x - knuckles.x, wrist.y - knuckles.y) >= 4 else {
            return .init(reason: "RGB palm too small or edge-on — show it front-on, closer")
        }
        let centre = CGPoint(x: (wrist.x + knuckles.x) / 2, y: (wrist.y + knuckles.y) / 2)
        // Mark the anatomical palm polygon in the existing detector preview.
        let mask = (0..<(64 * 48)).map { i -> Bool in
            let p = CGPoint(x: Double(i % 64) * 4 + 2, y: Double(i / 64) * 4 + 2)
            var inside = false
            for j in points.indices {
                let a = points[j], b = points[(j + 1) % points.count]
                if (a.y > p.y) != (b.y > p.y),
                   p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            }
            return inside
        }
        return .init(point: centre, reason: "Palm landmarks found · Vision", mask: mask)
    }
}
