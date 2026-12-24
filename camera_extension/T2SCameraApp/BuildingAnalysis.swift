import CoreGraphics
import Foundation

/// Thermal bridges in walls, seen from inside a heated building in winter.
/// Only the Building workspace uses it: none of this means anything for
/// electronics or other objects that make their own heat.
struct BuildingAnalysis {
    enum View: Int, CaseIterable {
        case picture = 0, factor, moisture, heatLoss
        var title: String {
            ["Normal picture", "Thermal bridges (fRsi)", "Mould & condensation", "Heat loss (estimate)"][rawValue]
        }
    }

    /// Everything below `limit` degrees gets this colour.
    struct Band {
        var limit: Double
        var colour: (UInt8, UInt8, UInt8)
    }

    /// Indoor surface resistance of a wall, m²K/W (EN ISO 6946).
    static let surfaceResistance = 0.13
    /// Mould can grow once the air at the surface stays this humid.
    static let mouldHumidity = 80.0
    static let smallestDifference = 5.0, goodDifference = 10.0

    var view = View.picture
    var showsIsotherms = false
    var isothermStep = 1.0
    /// Entered by the user; there are no defaults, as a guess would look like a result.
    var indoor: Double?, outdoor: Double?, humidity: Double?
    var minimumFactor = 0.72

    // MARK: Physics

    /// Saturation vapour pressure over water in hPa (Magnus).
    static func saturation(_ celsius: Double) -> Double { 6.112 * exp(17.62 * celsius / (243.12 + celsius)) }

    /// Surface temperature at which indoor air reaches `percent` humidity;
    /// 100 is the dew point.
    static func temperature(indoor: Double, humidity: Double, reaching percent: Double) -> Double {
        let x = log(saturation(indoor) * humidity / percent / 6.112)
        return 243.12 * x / (17.62 - x)
    }

    func factor(_ surface: Double) -> Double? {
        guard let indoor, let outdoor, indoor - outdoor >= Self.smallestDifference else { return nil }
        return (surface - outdoor) / (indoor - outdoor)
    }

    func surfaceHumidity(_ surface: Double) -> Double? {
        guard let indoor, let humidity else { return nil }
        return humidity * Self.saturation(indoor) / Self.saturation(surface)
    }

    /// W/m² from the room into the surface.
    func heatLoss(_ surface: Double) -> Double? {
        indoor.map { max(0, ($0 - surface) / Self.surfaceResistance) }
    }

    // MARK: Display

    /// What is missing for the chosen view; nil when it can be shown.
    var problem: String? {
        switch view {
        case .picture: return nil
        case .factor:
            guard let indoor, let outdoor else { return "Enter the indoor and outdoor temperature." }
            return indoor - outdoor < Self.smallestDifference
                ? "It must be at least 5 °C warmer inside than outside." : nil
        case .moisture:
            return indoor == nil || humidity == nil ? "Enter the indoor temperature and humidity." : nil
        case .heatLoss:
            return indoor == nil ? "Enter the indoor temperature." : nil
        }
    }

    /// The view to draw: the normal picture while something is missing.
    var shown: View { problem == nil ? view : .picture }

    /// More loss is drawn hotter, and that is where the wall is colder.
    var reversesColours: Bool { shown == .heatLoss }

    /// Coldest first.
    var bands: [Band] {
        switch shown {
        case .factor:
            return [Band(limit: outdoor! + minimumFactor * (indoor! - outdoor!), colour: (255, 90, 0))]
        case .moisture:
            return [(100.0, (40, 120, 255)), (Self.mouldHumidity, (255, 200, 0))].map {
                Band(limit: Self.temperature(indoor: indoor!, humidity: humidity!, reaching: $0.0), colour: $0.1)
            }
        default: return []
        }
    }

    /// Scale bar text for a surface temperature.
    func scaleLabel(_ surface: Double) -> String {
        switch shown {
        case .factor: return String(format: "%.2f", factor(surface)!)
        case .moisture:
            let value = surfaceHumidity(surface)!
            return value > 100 ? "100+" : String(format: "%.0f%%", value)
        case .heatLoss: return String(format: "%.0f", heatLoss(surface)!)
        case .picture: return String(format: "%.1f", surface)
        }
    }

    /// Drawn into the picture, so a saved photo says what its colours mean.
    var note: String {
        switch shown {
        case .picture: return "BUILDING"
        case .factor: return String(format: "BUILDING · fRsi, ORANGE BELOW %.2f", minimumFactor)
        case .moisture: return "BUILDING · SURFACE HUMIDITY, YELLOW MOULD RISK, BLUE CONDENSATION"
        case .heatLoss: return "BUILDING · HEAT LOSS W/m², ESTIMATE"
        }
    }

    func summary(_ surface: Double, of name: String) -> String {
        var parts = [String(format: "Coldest in %@: %.1f °C", name, surface)]
        if let f = factor(surface) { parts.append(String(format: "fRsi %.2f", f)) }
        if let h = surfaceHumidity(surface) { parts.append(h >= 100 ? "condensation" : String(format: "surface humidity %.0f%%", h)) }
        if let q = heatLoss(surface) { parts.append(String(format: "about %.0f W/m²", q)) }
        return parts.joined(separator: " · ")
    }

    // MARK: Isotherms

    /// Lines of equal temperature in sensor pixels, `y` down, and the step they
    /// were drawn at: a wide range gets a larger one, or lines would merge.
    static func isotherms(_ temps: [Double], width: Int, height: Int, step wanted: Double) -> (path: CGPath, step: Double) {
        // Lightly averaged: noise would turn the lines into scribbles.
        let radius = 2
        var smooth = BoxFilter.sum(temps, width: width, height: height, radius: radius)
        for y in 0..<height {
            let rows = min(y + radius, height - 1) - max(y - radius, 0) + 1
            for x in 0..<width {
                smooth[y * width + x] /= Double(rows * (min(x + radius, width - 1) - max(x - radius, 0) + 1))
            }
        }
        let path = CGMutablePath()
        guard let lo = smooth.min(), let hi = smooth.max() else { return (path, wanted) }
        var step = wanted
        while (hi - lo) / step > 25 { step *= 2 }
        // Every other pixel is enough after the averaging, and four times faster.
        let xs = Array(stride(from: 0, to: width - 1, by: 2)) + [width - 1]
        let ys = Array(stride(from: 0, to: height - 1, by: 2)) + [height - 1]
        for (y, below) in zip(ys, ys.dropFirst()) {
            for (x, right) in zip(xs, xs.dropFirst()) {
                let a = smooth[y * width + x], b = smooth[y * width + right]
                let c = smooth[below * width + right], d = smooth[below * width + x]
                let dx = Double(right - x), dy = Double(below - y)
                let low = min(min(a, b), min(c, d)), high = max(max(a, b), max(c, d))
                var level = (low / step).rounded(.up) * step
                while level < high {
                    var points: [CGPoint] = []
                    func cross(_ p: Double, _ q: Double, _ from: CGPoint, _ stepX: Double, _ stepY: Double) {
                        guard (p < level) != (q < level) else { return }
                        let t = (level - p) / (q - p)
                        points.append(CGPoint(x: from.x + stepX * t, y: from.y + stepY * t))
                    }
                    let left = Double(x) + 0.5, top = Double(y) + 0.5 // pixel centres
                    cross(a, b, CGPoint(x: left, y: top), dx, 0)
                    cross(b, c, CGPoint(x: left + dx, y: top), 0, dy)
                    cross(c, d, CGPoint(x: left + dx, y: top + dy), -dx, 0)
                    cross(d, a, CGPoint(x: left, y: top + dy), 0, -dy)
                    for k in stride(from: 0, to: points.count - 1, by: 2) {
                        path.move(to: points[k]); path.addLine(to: points[k + 1])
                    }
                    level += step
                }
            }
        }
        return (path, step)
    }
}
