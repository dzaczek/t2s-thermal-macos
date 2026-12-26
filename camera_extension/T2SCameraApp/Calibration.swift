import Foundation

/// Flat-field (NUC) correction and the shutter-offset solve.
final class Calibration {

    /// Raw count and metadata must come from the same frame. Metadata (notably
    /// FPA temperature and cal00) can change while the user aims at a reference.
    struct Sample {
        let raw: Double
        let meta: ThermalDecoder.Metadata

        func modelTemperature(shutterOffset: Double, range: ThermalDecoder.Range) -> Double? {
            guard raw.isFinite,
                  let table = ThermalDecoder.temperatureTable(
                    meta: meta, shutterOffset: shutterOffset, range: range) else { return nil }
            let index = Int(max(0, min(Double(ThermalDecoder.tableSize - 1), raw.rounded())))
            let value = table[index]
            return value.isFinite ? value : nil
        }
    }

    /// Pick one complete frame near the temporal median. Averaging raw
    /// counts across frames would mix different factory baselines.
    struct Window {
        private var samples: [(Sample, Double, TimeInterval)] = []

        mutating func append(_ sample: Sample, temperature: Double, time: TimeInterval) {
            samples.removeAll { time - $0.2 > 1 }
            samples.append((sample, temperature, time))
            if samples.count > 5 { samples.removeFirst() }
        }

        var stable: Sample? {
            guard samples.count == 5 else { return nil }
            let sorted = samples.sorted { $0.1 < $1.1 }
            guard sorted[4].1 - sorted[0].1 <= 1 else { return nil }
            return sorted[2].0
        }
    }

    /// Fit uncorrected model temperatures, each evaluated with its own frame's
    /// metadata. Raw counts from different frames are not directly comparable.
    static func twoPointFit(cold: Sample, coldTemp: Double, hot: Sample, hotTemp: Double,
                            shutterOffset: Double, range: ThermalDecoder.Range)
        -> (scale: Double, bias: Double)? {
        guard coldTemp.isFinite, hotTemp.isFinite, hotTemp - coldTemp >= 5,
              let mCold = cold.modelTemperature(shutterOffset: shutterOffset, range: range),
              let mHot = hot.modelTemperature(shutterOffset: shutterOffset, range: range),
              mHot - mCold > 1e-6 else { return nil }
        let scale = (hotTemp - coldTemp) / (mHot - mCold)
        let bias = coldTemp - scale * mCold
        guard scale.isFinite, bias.isFinite, scale > 1e-4 else { return nil }
        return (scale, bias)
    }

    /// Per-pixel shutter-closed reference; corrected = raw - reference + shutter level.
    private(set) var reference: [Double]?
    private(set) var referenceFPA: Double?
    private(set) var referenceMean: Double = 0
    private(set) var shutterColumnPattern: [Double]?
    private(set) var deadPixels: Set<Int> = []

    // Normal range uses an additive FPA correction. High range retains
    // the legacy absolute shutter estimate and its separate two-point fit.
    private static func defaultOffset(for range: ThermalDecoder.Range) -> Double {
        range == .normal ? 0 : 76
    }

    private var prefix = ""
    var range: ThermalDecoder.Range = .normal {
        didSet { if range != oldValue { reload() } }
    }

    func selectDevice(model: String, serial: String?) {
        prefix = Self.profileKey(model: model, serial: serial)
        var all = stored()
        // Assign unscoped settings to the first original T2S+ only.
        if model == "1514:0001" {
            let legacy = all.keys.filter { $0.hasPrefix("fpa_offset_v1") || $0.hasPrefix("offset_temp_shutter_high") }
            for key in legacy {
                if all[prefix + key] == nil { all[prefix + key] = all[key] }
                all[key] = nil
            }
            if !legacy.isEmpty { write(all) }
        }
        reload()
    }

    static func profileKey(model: String, serial: String?) -> String {
        model + "/" + (serial ?? "") + "/"
    }

    private func reload() {
        let offset = loadShutterOffset(for: range)
        shutterOffsetStorage = offset ?? Self.defaultOffset(for: range)
        let pair = loadPair(for: range)
        hasTwoPoint = pair != nil
        scale = pair?.scale ?? range.defaultScale
        bias = pair?.bias ?? range.defaultBias
        isCalibrated = offset != nil || hasTwoPoint
        clearReference()
    }

    private let storageURL: URL?

    init(storageURL: URL? = Calibration.offsetURL) {
        self.storageURL = storageURL
        reload()
    }

    private var shutterOffsetStorage: Double = Calibration.defaultOffset(for: .normal)

    /// Linear correction measured by a two-point calibration, per range.
    /// Until one is done these hold the range's starting guess.
    private(set) var scale: Double = ThermalDecoder.Range.normal.defaultScale
    private(set) var bias: Double = ThermalDecoder.Range.normal.defaultBias

    /// Solved from two references at known temperatures. This is what makes
    /// the high range usable: its span is wrong out of the box, and no amount
    /// of shifting the shutter offset can stretch a span.
    /// Back to the range's starting values, and forget the stored ones.
    func resetToDefaults() {
        scale = range.defaultScale
        bias = range.defaultBias
        shutterOffsetStorage = Calibration.defaultOffset(for: range)
        isCalibrated = false
        hasTwoPoint = false
        clear(for: range)
    }

    /// True once a two-point fit has been measured for the current range.
    /// The high range is not trustworthy without one: its defaults are a
    /// placeholder, not a working calibration.
    private(set) var hasTwoPoint = false

    func setTwoPoint(scale: Double, bias: Double) {
        self.scale = scale
        self.bias = bias
        hasTwoPoint = true
        savePair(scale: scale, bias: bias, for: range)
        isCalibrated = true
    }

    var shutterOffset: Double {
        get { shutterOffsetStorage }
        set {
            shutterOffsetStorage = newValue
            saveShutterOffset(newValue, for: range)
        }
    }

    /// True when the offset came from an actual calibration rather than the guess.
    var isCalibrated: Bool = false

    func markCalibrated() { isCalibrated = true }

    /// The app is sandboxed, so this lives in the App Group container -- the
    /// one location both the app and the extension can reach.
    private static var offsetURL: URL? {
        let files = FileManager.default
        if let group = files.containerURL(forSecurityApplicationGroupIdentifier: VirtualCameraFeed.appGroupID) {
            return group.appendingPathComponent("shutter_offset.json")
        }
        guard let bundleID = Bundle.main.bundleIdentifier,
              let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return support.appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("shutter_offset.json")
    }

    private func key(for range: ThermalDecoder.Range) -> String {
        // Legacy absolute offsets and fits cannot be reused with FPA tracking.
        prefix + (range == .normal ? "fpa_offset_v1" : "offset_temp_shutter_high")
    }

    private func stored() -> [String: Double] {
        guard let url = storageURL,
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Double]
        else { return [:] }
        return json
    }

    private func loadShutterOffset(for range: ThermalDecoder.Range) -> Double? {
        stored()[key(for: range)]
    }

    private func loadPair(for range: ThermalDecoder.Range) -> (scale: Double, bias: Double)? {
        let all = stored()
        guard let s = all[key(for: range) + "_scale"],
              let b = all[key(for: range) + "_bias"],
              s.isFinite, b.isFinite, s > 1e-4 else { return nil }
        return (s, b)
    }

    private func clear(for range: ThermalDecoder.Range) {
        var all = stored()
        for suffix in ["", "_scale", "_bias"] { all[key(for: range) + suffix] = nil }
        write(all)
    }

    private func savePair(scale: Double, bias: Double, for range: ThermalDecoder.Range) {
        var all = stored()
        all[key(for: range) + "_scale"] = scale
        all[key(for: range) + "_bias"] = bias
        write(all)
    }

    private func saveShutterOffset(_ value: Double, for range: ThermalDecoder.Range) {
        var all = stored()
        all[key(for: range)] = value
        write(all)
    }

    private func write(_ parameters: [String: Double]) {
        guard let url = storageURL,
              let data = try? JSONSerialization.data(withJSONObject: parameters) else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            NSLog("Could not save thermal calibration: %@", error.localizedDescription)
        }
    }

    /// Real defects on this sensor have always been a handful of pixels.
    /// A run flagging hundreds means the reference was captured while the
    /// shutter was still moving, and inpainting against it would smear a
    /// chunk of real scene into every later frame -- so it's discarded.
    private static let deadPixelCap = 50

    // Spatial variation of the change in 16x16 tile means. Fixed stripes
    // cancel between frames, and global sensor drift cancels in the variance.
    static func sceneChange(_ a: [UInt16], _ b: [UInt16]) -> Double {
        let w = ThermalCapture.width, h = ThermalCapture.imageHeight
        guard a.count >= w*h, b.count >= w*h else { return .nan }
        var sum = 0.0, squares = 0.0
        for y in stride(from: 0, to: h, by: 16) {
            for x in stride(from: 0, to: w, by: 16) {
                var delta = 0
                for row in y..<(y+16) {
                    let start = row*w + x
                    for i in start..<(start+16) { delta += Int(a[i]) - Int(b[i]) }
                }
                let mean = Double(delta) / 256
                sum += mean
                squares += mean * mean
            }
        }
        let n = Double(w*h / 256)
        return sqrt(max(0, squares/n - pow(sum/n, 2)))
    }

    func clearReference() {
        reference = nil
        referenceMean = 0
        shutterColumnPattern = nil
        referenceFPA = nil
        deadPixels = []
    }

    static let defaultRoomTemp = 20.0

    /// The empirical transfer curve is tied directly to this shutter exposure.
    /// Preserve signed fractional counts. A clipped sensor pixel must not
    /// become a plausible temperature by being averaged with its neighbours.
    func empiricalSignal(_ raw: [UInt16]) -> [Double]? {
        let w = ThermalCapture.width, h = ThermalCapture.imageHeight
        guard let reference, reference.count == w * h, raw.count >= reference.count else { return nil }
        var signal = reference.indices.map { i -> Double in
            let value = raw[i]
            guard value > 0, value < 16383, reference[i] > 0, reference[i] < 16383 else { return .nan }
            return Double(value) - reference[i]
        }
        repairDeadPixels(&signal)
        return ThermalProcessor.smoothSignal(signal, width: w, height: h)
    }

    func applyCorrection(_ raw: [UInt16], meta: ThermalDecoder.Metadata) -> [Double] {
        let count = ThermalCapture.width * ThermalCapture.imageHeight
        var out = [Double](repeating: 0, count: count)
        if let reference, reference.count == count {
            let level = range == .normal
                ? ThermalDecoder.shutterLevel(meta: meta, range: range) : referenceMean
            for i in 0..<count {
                out[i] = Double(raw[i]) - reference[i] + level
            }
        } else {
            for i in 0..<count { out[i] = Double(raw[i]) }
        }
        return out
    }

    /// Builds the reference from frames captured with the shutter closed.
    ///
    /// The upstream library used a single frame, which bakes that one
    /// sample's own noise into every corrected frame; averaging removes most
    /// of it. `frames` must have been captured while the shutter was shut and
    /// the signal had gone flat.
    func buildReference(from frames: [[UInt16]], measureColumnPattern: Bool = false) -> (deadCount: Int, applied: Bool) {
        let count = ThermalCapture.width * ThermalCapture.imageHeight
        guard !frames.isEmpty, frames.allSatisfy({ $0.count >= count }) else { return (0, false) }

        var mean = [Double](repeating: 0, count: count)
        for frame in frames {
            for i in 0..<count { mean[i] += Double(frame[i]) }
        }
        let n = Double(frames.count)
        for i in 0..<count { mean[i] /= n }

        reference = mean
        referenceFPA = frames.last.flatMap { frame in
            frame.count >= count + 2 ? ThermalDecoder.metadata(from: frame).fpaC : nil
        }
        referenceMean = mean.reduce(0, +) / Double(count)
        shutterColumnPattern = measureColumnPattern
            ? ThermalProcessor.columnPattern(mean, width: ThermalCapture.width, rows: 0..<ThermalCapture.imageHeight)
            : nil

        let lo = mean.min() ?? 0, hi = mean.max() ?? 0
        let threshold = lo + (hi - lo) * 0.05
        let flagged = (0..<count).filter { mean[$0] < threshold }
        if !flagged.isEmpty && flagged.count <= Calibration.deadPixelCap {
            deadPixels = Set(flagged)
            return (flagged.count, true)
        }
        deadPixels = []
        return (flagged.count, false)
    }

    /// Replaces known-bad pixels with the average of their neighbours.
    func repairDeadPixels(_ values: inout [Double]) {
        guard !deadPixels.isEmpty else { return }
        let w = ThermalCapture.width, h = ThermalCapture.imageHeight
        for index in deadPixels {
            let x = index % w, y = index / w
            var sum = 0.0, n = 0.0
            for dy in -1...1 {
                for dx in -1...1 where !(dx == 0 && dy == 0) {
                    let xx = x + dx, yy = y + dy
                    guard xx >= 0, xx < w, yy >= 0, yy < h else { continue }
                    let neighbour = yy * w + xx
                    guard !deadPixels.contains(neighbour) else { continue }
                    sum += values[neighbour]; n += 1
                }
            }
            if n > 0 { values[index] = sum / n }
        }
    }

    /// Solves for the shutter offset that makes the centre pixel read
    /// `knownTemp`.
    ///
    /// Newton's method rather than a fixed step: the relationship isn't 1:1,
    /// its slope varies with operating point, so the model's own local slope
    /// is probed each iteration.
    /// Solves against exactly what the screen shows.
    ///
    /// It used to build its tables with the defaults, ignoring the range and
    /// the two-point scale and bias that the display applies. With a two-point
    /// calibration stored it was therefore optimising a different function
    /// from the one being looked at: asking for 28C at the centre produced a
    /// reading of -22C.
    static func solveShutterOffset(startingAt offset: Double, knownTemp: Double,
                                   centerRaw: Double, meta: ThermalDecoder.Metadata,
                                   range: ThermalDecoder.Range = .normal,
                                   scale: Double = 1.0, bias: Double = 0.0,
                                   maxIterations: Int = 8, tolerance: Double = 0.05) -> Double {
        guard offset.isFinite, knownTemp.isFinite, centerRaw.isFinite,
              scale.isFinite, scale > 0, bias.isFinite, maxIterations > 0
        else { return offset }
        var current = offset
        let probeStep = 5.0
        let index = Int(max(0, min(Double(ThermalDecoder.tableSize - 1), centerRaw.rounded())))

        for _ in 0..<maxIterations {
            // An unusable frame cannot improve the estimate; keep what we have.
            guard let table = ThermalDecoder.temperatureTable(
                    meta: meta, shutterOffset: current,
                    range: range, scale: scale, bias: bias),
                  let probedTable = ThermalDecoder.temperatureTable(
                    meta: meta, shutterOffset: current + probeStep,
                    range: range, scale: scale, bias: bias)
            else { return current }
            let value = table[index]
            guard value.isFinite else { return current }
            if abs(value - knownTemp) < tolerance { break }

            let probed = probedTable[index]
            guard probed.isFinite else { return current }
            var slope = (probed - value) / probeStep
            if abs(slope) < 0.05 { slope = 1.0 }
            current += (knownTemp - value) / slope
        }
        return current
    }
}

/// Access only under the NUC session lock. Time is monotonic, in seconds.
struct ShutterSequence {
    private var open: [UInt16]?
    private var previous: [UInt16]?
    private var commandTime: TimeInterval?
    private var stable = 0
    private var released = false
    private var returning = 0
    private(set) var samples: [[UInt16]] = []
    var ready: Bool { open != nil }
    var full: Bool { samples.count >= 15 }
    var reopened: Bool { returning >= 3 }

    mutating func didCloseCommand(at time: TimeInterval) {
        if commandTime == nil { commandTime = time }
    }

    mutating func release() {
        released = true
        previous = nil
    }

    mutating func observe(_ frame: [UInt16], at time: TimeInterval) {
        let count = ThermalCapture.width * ThermalCapture.imageHeight
        guard frame.count >= count, frame.prefix(count).allSatisfy({ $0 < 16384 }) else { return }
        guard let start = commandTime, let open else {
            self.open = frame
            return
        }
        guard time - start >= 0.6 else { return }
        if released {
            guard let closed = samples.last else { return }
            if Calibration.sceneChange(frame, closed) >= 4 {
                returning += 1
            } else {
                returning = 0
            }
            return
        }
        guard !full else { return }
        defer { previous = frame }
        guard let previous else { return }
        if Calibration.sceneChange(frame, previous) < 4 && Calibration.sceneChange(frame, open) >= 4 {
            stable += 1
            if stable >= 3 { samples.append(frame) }
        } else {
            stable = 0
            samples.removeAll()
        }
    }
}

/// Retain copy-on-write arrays. Encode only on explicit request.
struct RadiometrySnapshot: Codable {
    var empiricalPoints: [EmpiricalRadiometry.Point]?
    let raw: [UInt16]
    let reference: [Double]?
    let referenceFPA: Double?
    let high: Bool
    let shutterOffset: Double
    let scale: Double
    let bias: Double
    let timestamp: Date
    var centreCount: Double?
    var centreC: Double?

    let rotation: Int

    init(raw: [UInt16], calibration: Calibration, rotation: Int) {
        self.rotation = rotation
        self.raw = raw
        reference = calibration.reference
        referenceFPA = calibration.referenceFPA
        high = calibration.range == .high
        shutterOffset = calibration.shutterOffset
        scale = calibration.scale
        bias = calibration.bias
        timestamp = Date()
    }
}
