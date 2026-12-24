import Foundation

/// Compares measurement objects with one of them, or with values saved
/// earlier. Holds no lock: the controller guards it together with the frame.
struct TemperatureComparison {
    enum Reference: Equatable { case off, object(String), baseline }
    struct Reading { var delta: Double; var alarm: Bool }

    /// The limit must be exceeded this long before the alarm starts, and the
    /// difference must drop this far below it before the alarm ends.
    private static let delay: TimeInterval = 1
    private static let release = 0.5

    var reference = Reference.off { didSet { if reference != oldValue { resetAlarms() } } }
    var threshold = 5.0
    private var baseline: [String: Double] = [:]
    private var exceededSince: [String: TimeInterval] = [:]
    private var active: Set<String> = []

    var hasBaseline: Bool { !baseline.isEmpty }

    /// A spot is one reading. In an area or along a line the hottest place is
    /// what overheating shows up in; an average would hide it.
    static func value(_ m: Measurement, _ r: MeasurementResult) -> Double {
        m.kind == .spot ? r.average : r.maxValue
    }

    mutating func saveBaseline(_ values: [String: Double]) {
        baseline = values
        reference = .baseline
        resetAlarms()
    }

    mutating func clearBaseline() {
        baseline = [:]
        if reference == .baseline { reference = .off }
    }

    /// Its values no longer mean what they did when they were saved.
    mutating func dropSaved(_ name: String) {
        baseline[name] = nil
        if reference == .baseline && baseline.isEmpty { reference = .off }
    }

    /// The object is gone.
    mutating func forget(_ name: String) {
        dropSaved(name)
        if reference == .object(name) { reference = .off }
    }

    mutating func resetAlarms() {
        exceededSince = [:]
        active = []
    }

    /// Objects without a current value must be left out of `values`. They get
    /// no reading and lose their alarm instead of keeping an old one.
    mutating func update(_ values: [String: Double], at now: TimeInterval)
        -> (readings: [String: Reading], started: [String]) {
        var readings: [String: Reading] = [:]
        var started: [String] = []
        for (name, value) in values {
            let against: Double?
            switch reference {
            case .off: against = nil
            case .object(let other): against = name == other ? nil : values[other]
            case .baseline: against = baseline[name]
            }
            guard let against else { continue }
            let delta = value - against, size = abs(delta)
            if active.contains(name) {
                if size < max(threshold / 2, threshold - Self.release) { active.remove(name) }
            } else if size >= threshold {
                let since = exceededSince[name] ?? now
                exceededSince[name] = since
                if now - since >= Self.delay { active.insert(name); started.append(name) }
            }
            if size < threshold { exceededSince[name] = nil }
            readings[name] = Reading(delta: delta, alarm: active.contains(name))
        }
        active = active.filter { readings[$0] != nil }
        exceededSince = exceededSince.filter { readings[$0.key] != nil }
        return (readings, started.sorted())
    }
}
