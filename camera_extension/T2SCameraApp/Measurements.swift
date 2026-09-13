import Foundation

/// Measurement objects -- the spots and areas the user drops on the image.
///
/// Named after the convention every thermal package uses (FLIR, HikMicro,
/// Testo): "Sp1" for spots, "Ar1" for areas, so the readouts are familiar.
struct Measurement: Equatable {
    enum Kind: Equatable { case spot, area, line }

    /// A spot is not one pixel. This sensor's per-pixel noise is high enough
    /// that a single-pixel readout jitters by a degree or more, so a spot
    /// reports the 3x3 neighbourhood -- which is also what the user asked for
    /// ("srednia z danego mikropunktu") and what commercial spot meters do.
    static let spotRadius = 1

    var id: Int
    var kind: Kind
    /// Sensor coordinates (256x192), top-left origin.
    var x: Int
    var y: Int
    /// Area only; a spot derives its extent from `spotRadius`.
    var w: Int
    var h: Int
    /// Line only: the far end. Kept separate from w/h so a line can run in any
    /// direction, which a width/height pair cannot express.
    var x2: Int = 0
    var y2: Int = 0
    /// Per-object emissivity. nil means "use the camera-wide value" -- the
    /// point of overriding it is a scene with two materials in one frame
    /// (bare metal reads far too cold next to painted steel otherwise).
    var emissivity: Double?
    /// Sticky: the object follows what it was placed on instead of staying
    /// pinned to a fixed set of pixels. See ObjectTracker.
    var tracked: Bool = false

    var name: String {
        switch kind {
        case .spot: return "Sp\(id)"
        case .area: return "Ar\(id)"
        case .line: return "Li\(id)"
        }
    }

    /// Pixel indices the line passes through, sampled one per step along its
    /// longer axis so no pixel is visited twice.
    func linePixels(width: Int, height: Int) -> [Int] {
        let dx = x2 - x, dy = y2 - y
        let steps = Swift.max(abs(dx), abs(dy))
        guard steps > 0 else {
            let px = Swift.min(Swift.max(x, 0), width - 1)
            let py = Swift.min(Swift.max(y, 0), height - 1)
            return [py * width + px]
        }
        var out: [Int] = []
        out.reserveCapacity(steps + 1)
        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let px = Int((Double(x) + t * Double(dx)).rounded())
            let py = Int((Double(y) + t * Double(dy)).rounded())
            guard px >= 0, px < width, py >= 0, py < height else { continue }
            out.append(py * width + px)
        }
        return out
    }

    /// Unclamped pixel bounds, which is what moving the object has to reason
    /// about: `bounds` has already been squeezed into the frame, so shifting
    /// it would quietly resize the object at the edges.
    var extent: (x0: Int, y0: Int, x1: Int, y1: Int) {
        switch kind {
        case .spot:
            let r = Measurement.spotRadius
            return (x - r, y - r, x + r, y + r)
        case .area:
            return (x, y, x + w - 1, y + h - 1)
        case .line:
            return (Swift.min(x, x2), Swift.min(y, y2), Swift.max(x, x2), Swift.max(y, y2))
        }
    }

    /// Centre and half-extent, for anything that reasons about where the
    /// object sits rather than which pixels it covers.
    var centre: (x: Int, y: Int, halfW: Int, halfH: Int) {
        let e = extent
        return ((e.x0 + e.x1) / 2, (e.y0 + e.y1) / 2,
                (e.x1 - e.x0) / 2, (e.y1 - e.y0) / 2)
    }

    /// Pixel bounds, clamped to the sensor.
    func bounds(width: Int, height: Int) -> (x0: Int, y0: Int, x1: Int, y1: Int) {
        let r = Measurement.spotRadius
        let rawX0 = kind == .spot ? x - r : x
        let rawY0 = kind == .spot ? y - r : y
        let rawX1 = kind == .spot ? x + r : x + w - 1
        let rawY1 = kind == .spot ? y + r : y + h - 1
        return (max(0, rawX0), max(0, rawY0),
                min(width - 1, rawX1), min(height - 1, rawY1))
    }
}

struct MeasurementResult {
    var minValue: Double
    var maxValue: Double
    var average: Double
    /// Frame-wide pixel indices, so the renderer can mark where in the area
    /// the hot and cold points actually are.
    var minIndex: Int
    var maxIndex: Int
    /// Independently ranked local hot and cold features, for both areas and lines.
    var maxima: [(index: Int, value: Double)] = []
    var minima: [(index: Int, value: Double)] = []
    /// Optional average/median crossings on a line.
    var extrema: [(index: Int, value: Double)] = []
    /// Line only. Robust against a single hot pixel in a way the mean is not.
    var median: Double = 0

    static let zero = MeasurementResult(minValue: 0, maxValue: 0, average: 0,
                                        minIndex: 0, maxIndex: 0)
    static let invalid = MeasurementResult(minValue: .nan, maxValue: .nan, average: .nan,
                                          minIndex: 0, maxIndex: 0)
}

/// Zero disables a family. Counts are maxima: a uniform region is one feature.
struct MeasurementMarkers: Equatable {
    static let limit = 20
    var maxCount: Int = 3
    var minCount: Int = 0
    var crossingCount: Int = 0
    var crossingMode: MeasurementEngine.ExtremeMode = .average
    static let area = MeasurementMarkers(maxCount: 1, minCount: 1)
    static let line = MeasurementMarkers()
}

enum MeasurementEngine {

    /// What the markers on a line point at.
    enum ExtremeMode: Int { case hottest, coldest, average, median }

    static func evaluate(_ m: Measurement, temps: [Double], width: Int, height: Int,
                         markers: MeasurementMarkers? = nil) -> MeasurementResult {
        guard width > 0, height > 0, temps.count >= width * height else { return .invalid }
        let options = markers ?? (m.kind == .area ? .area : .line)
        if m.kind == .line {
            return evaluateLine(m, temps: temps, width: width, height: height,
                                markers: options)
        }
        let b = m.bounds(width: width, height: height)
        guard b.x1 >= b.x0, b.y1 >= b.y0 else { return .zero }

        var lo = Double.greatestFiniteMagnitude
        var hi = -Double.greatestFiniteMagnitude
        var sum = 0.0
        var count = 0
        var loIdx = 0, hiIdx = 0

        for py in b.y0...b.y1 {
            for px in b.x0...b.x1 {
                let i = py * width + px
                guard i < temps.count else { continue }
                let t = temps[i]
                guard t.isFinite else { return .invalid }
                if t < lo { lo = t; loIdx = i }
                if t > hi { hi = t; hiIdx = i }
                sum += t
                count += 1
            }
        }
        guard count > 0 else { return .zero }
        var result = MeasurementResult(minValue: lo, maxValue: hi,
                                       average: sum / Double(count),
                                       minIndex: loIdx, maxIndex: hiIdx)
        if m.kind == .area && (options.maxCount > 0 || options.minCount > 0) {
            let features = areaPeaks(temps, width: width, bounds: b, markers: options)
            result.maxima = features.maxima
            result.minima = features.minima
        }
        return result
    }

    private static func evaluateLine(_ m: Measurement, temps: [Double],
                                     width: Int, height: Int,
                                     markers: MeasurementMarkers) -> MeasurementResult {
        let pixels = m.linePixels(width: width, height: height)
        guard !pixels.isEmpty else { return .zero }

        let values = pixels.map { $0 < temps.count ? temps[$0] : 0 }
        guard values.allSatisfy({ $0.isFinite }) else { return .invalid }
        var lo = Double.greatestFiniteMagnitude, hi = -Double.greatestFiniteMagnitude
        var loIdx = pixels[0], hiIdx = pixels[0]
        var sum = 0.0
        for (i, v) in values.enumerated() {
            if v < lo { lo = v; loIdx = pixels[i] }
            if v > hi { hi = v; hiIdx = pixels[i] }
            sum += v
        }

        let mean = sum / Double(values.count)
        let sorted = values.sorted()
        let median = sorted.count % 2 == 1
            ? sorted[sorted.count / 2]
            : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2

        let marks = markers.crossingCount > 0
            ? crossings(values, pixels: pixels,
                        target: markers.crossingMode == .median ? median : mean,
                        count: min(MeasurementMarkers.limit, markers.crossingCount)) : []
        return MeasurementResult(minValue: lo, maxValue: hi, average: mean,
                                 minIndex: loIdx, maxIndex: hiIdx,
                                 maxima: peaks(values, pixels: pixels, count: markers.maxCount, mode: .hottest),
                                 minima: peaks(values, pixels: pixels, count: markers.minCount, mode: .coldest),
                                 extrema: marks, median: median)
    }

    /// Flood equal-valued plateaus before testing all eight neighbouring pixels.
    /// One flat component is one feature, even when it is wide or irregular.
    private static func areaPeaks(_ values: [Double], width: Int,
                                  bounds b: (x0: Int, y0: Int, x1: Int, y1: Int),
                                  markers: MeasurementMarkers)
        -> (maxima: [(index: Int, value: Double)], minima: [(index: Int, value: Double)]) {
        var visited = [Bool](repeating: false, count: values.count)
        var hot: [Int] = [], cold: [Int] = []
        for y in b.y0...b.y1 {
            for x in b.x0...b.x1 {
                let seed = y * width + x
                guard !visited[seed] else { continue }
                var queue = [seed], head = 0, sumX = 0, sumY = 0
                var higher = false, lower = false
                visited[seed] = true
                while head < queue.count {
                    let i = queue[head], px = i % width, py = i / width
                    head += 1; sumX += px; sumY += py
                    for ny in max(b.y0, py - 1)...min(b.y1, py + 1) {
                        for nx in max(b.x0, px - 1)...min(b.x1, px + 1) {
                            let j = ny * width + nx
                            if values[j] > values[seed] { higher = true }
                            else if values[j] < values[seed] { lower = true }
                            else if !visited[j] { visited[j] = true; queue.append(j) }
                        }
                    }
                }
                guard !higher || !lower else { continue }
                let cx = Double(sumX) / Double(queue.count), cy = Double(sumY) / Double(queue.count)
                func distance(_ i: Int) -> Double {
                    let dx = Double(i % width) - cx, dy = Double(i / width) - cy
                    return dx * dx + dy * dy
                }
                let centre = queue.min { distance($0) < distance($1) }!
                if !higher { hot.append(centre) }
                if !lower { cold.append(centre) }
            }
        }
        let separation = max(3, max(b.x1 - b.x0 + 1, b.y1 - b.y0 + 1) / 40)
        func select(_ candidates: [Int], count: Int, hottest: Bool) -> [(index: Int, value: Double)] {
            guard count > 0 else { return [] }
            let sorted = candidates.sorted {
                if values[$0] == values[$1] { return $0 < $1 }
                return hottest ? values[$0] > values[$1] : values[$0] < values[$1]
            }
            var kept: [Int] = []
            for i in sorted {
                guard !kept.contains(where: {
                    let dx = i % width - $0 % width, dy = i / width - $0 / width
                    return dx * dx + dy * dy < separation * separation
                }) else { continue }
                kept.append(i)
                if kept.count >= min(MeasurementMarkers.limit, count) { break }
            }
            return kept.map { (index: $0, value: values[$0]) }
        }
        return (select(hot, count: markers.maxCount, hottest: true),
                select(cold, count: markers.minCount, hottest: false))
    }

    /// Where the profile crosses a value, which is what "mark the average"
    /// has to mean: the N samples nearest the mean would all sit on the same
    /// stretch of the line, whereas crossings are distinct places where the
    /// profile actually passes through it.
    private static func crossings(_ values: [Double], pixels: [Int],
                                  target: Double, count: Int) -> [(index: Int, value: Double)] {
        guard count > 0, values.count > 1 else { return [] }
        var found: [(step: Int, index: Int, value: Double)] = []
        // A strict sign change only. Counting a sample that merely sits *on*
        // the target as a crossing turns a flat wall -- which is exactly where
        // the median tends to land -- into a crossing at every single pixel.
        func side(_ v: Double) -> Int {
            v == target ? 0 : (v < target ? -1 : 1)
        }
        for i in 1..<values.count {
            let a = side(values[i - 1]), b = side(values[i])
            guard a != 0, b != 0, a != b else { continue }
            let j = abs(values[i - 1] - target) <= abs(values[i] - target) ? i - 1 : i
            found.append((j, pixels[j], values[j]))
        }
        if found.isEmpty {
            // A profile entirely above or below the target never crosses it;
            // fall back to whichever sample comes closest.
            var best = 0
            for i in values.indices where abs(values[i] - target) < abs(values[best] - target) {
                best = i
            }
            found = [(best, pixels[best], values[best])]
        }
        return separate(found, sampleCount: values.count, count: count)
    }

    /// Picks the N most prominent local peaks (or troughs) along the profile.
    ///
    /// Taking the N highest samples outright is useless: they all land on the
    /// same hot spot, a pixel apart. Local extrema give N *distinct* features,
    /// which is what "the three hottest points on this line" means.
    private static func peaks(_ values: [Double], pixels: [Int],
                              count: Int, mode: ExtremeMode) -> [(index: Int, value: Double)] {
        guard count > 0, !values.isEmpty else { return [] }
        let beats: (Double, Double) -> Bool = mode == .hottest ? (>) : (<)
        var found: [(step: Int, index: Int, value: Double)] = []
        var start = 0
        while start < values.count {
            var end = start
            while end + 1 < values.count && values[end + 1] == values[start] { end += 1 }
            let leftOK = start == 0 || beats(values[start], values[start - 1])
            let rightOK = end == values.count - 1 || beats(values[end], values[end + 1])
            if leftOK && rightOK {
                let centre = (start + end) / 2
                found.append((centre, pixels[centre], values[centre]))
            }
            start = end + 1
        }
        found.sort {
            if $0.value == $1.value { return $0.step < $1.step }
            return beats($0.value, $1.value)
        }
        return separate(found, sampleCount: values.count, count: min(MeasurementMarkers.limit, count))
    }

    /// Keeps markers visually apart: one feature spans several samples, and two
    /// markers a pixel apart are unreadable at any zoom. Separation is measured
    /// along the profile, not by frame pixel index -- on any line that is not
    /// horizontal, consecutive samples differ by about a row width, so an index
    /// test never fires.
    private static func separate(_ found: [(step: Int, index: Int, value: Double)],
                                 sampleCount: Int,
                                 count: Int) -> [(index: Int, value: Double)] {
        let minSeparation = Swift.max(3, sampleCount / 40)
        var kept: [(step: Int, index: Int, value: Double)] = []
        for candidate in found {
            let tooClose = kept.contains { abs($0.step - candidate.step) < minSeparation }
            if !tooClose { kept.append(candidate) }
            if kept.count == count { break }
        }
        return kept.map { (index: $0.index, value: $0.value) }
    }
}

/// Holds the user's measurement objects and hands out sequential ids.
final class MeasurementStore {
    private(set) var items: [Measurement] = []
    private var nextSpotID = 1
    private var nextAreaID = 1
    private var nextLineID = 1

    @discardableResult
    func addSpot(x: Int, y: Int) -> Measurement {
        let m = Measurement(id: nextSpotID, kind: .spot, x: x, y: y, w: 1, h: 1,
                            emissivity: nil)
        nextSpotID += 1
        items.append(m)
        return m
    }

    @discardableResult
    func addLine(x: Int, y: Int, x2: Int, y2: Int) -> Measurement {
        let m = Measurement(id: nextLineID, kind: .line, x: x, y: y, w: 1, h: 1,
                            x2: x2, y2: y2, emissivity: nil)
        nextLineID += 1
        items.append(m)
        return m
    }

    @discardableResult
    func addArea(x: Int, y: Int, w: Int, h: Int) -> Measurement {
        let m = Measurement(id: nextAreaID, kind: .area, x: x, y: y,
                            w: max(2, w), h: max(2, h), emissivity: nil)
        nextAreaID += 1
        items.append(m)
        return m
    }

    func remove(at index: Int) {
        guard items.indices.contains(index) else { return }
        items.remove(at: index)
    }

    func removeAll() {
        items.removeAll()
        nextSpotID = 1
        nextAreaID = 1
        nextLineID = 1
    }

    func setEmissivity(_ value: Double?, at index: Int) {
        guard items.indices.contains(index) else { return }
        items[index].emissivity = value
    }

    func setTracked(_ on: Bool, at index: Int) {
        guard items.indices.contains(index) else { return }
        items[index].tracked = on
    }

    func index(ofName name: String) -> Int? {
        items.firstIndex { $0.name == name }
    }

    /// Shifts an object, keeping all of it inside the frame. The shift is
    /// clamped rather than the coordinates, so an object pushed against an
    /// edge slides along it instead of being squashed against it.
    func move(name: String, dx: Int, dy: Int, width: Int, height: Int) {
        guard let i = index(ofName: name) else { return }
        let e = items[i].extent
        let sx = Swift.max(-e.x0, Swift.min(dx, width - 1 - e.x1))
        let sy = Swift.max(-e.y0, Swift.min(dy, height - 1 - e.y1))
        items[i].x += sx
        items[i].y += sy
        if items[i].kind == .line {
            items[i].x2 += sx
            items[i].y2 += sy
        }
    }

    /// Turns every object with the image, so a rotation leaves each one on the
    /// thing it was measuring. `width`/`height` are the frame *before* the turn.
    func rotate(_ rotation: ImageRotation, width: Int, height: Int) {
        guard rotation != .none else { return }
        for i in items.indices {
            let a = rotation.map(x: items[i].x, y: items[i].y, width: width, height: height)
            switch items[i].kind {
            case .spot:
                items[i].x = a.x
                items[i].y = a.y
            case .line:
                let b = rotation.map(x: items[i].x2, y: items[i].y2, width: width, height: height)
                items[i].x = a.x; items[i].y = a.y
                items[i].x2 = b.x; items[i].y2 = b.y
            case .area:
                // A turned rectangle is still a rectangle: map the opposite
                // corners and take what lies between them.
                let b = rotation.map(x: items[i].x + items[i].w - 1,
                                     y: items[i].y + items[i].h - 1,
                                     width: width, height: height)
                items[i].x = Swift.min(a.x, b.x)
                items[i].y = Swift.min(a.y, b.y)
                items[i].w = abs(b.x - a.x) + 1
                items[i].h = abs(b.y - a.y) + 1
            }
        }
    }
}
