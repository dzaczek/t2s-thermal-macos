import Cocoa

/// How badly the picture needs a new NUC: the shutter reference ages as the
/// sensor warms up or cools down.
enum NUCAdvice: Equatable {
    case off, running, missing
    case fine(Double), due(Double), urgent(Double)

    /// Sensor temperature change since the last NUC, in Celsius.
    static let dueDrift = 1.0, urgentDrift = 2.0

    init(drift: Double, previous: NUCAdvice = .off) {
        // A level once reached stays until the drift is clearly below it, so
        // that the colour does not flicker at the limit.
        var due = Self.dueDrift, urgent = Self.urgentDrift
        switch previous {
        case .due: due -= 0.2
        case .urgent: due -= 0.2; urgent -= 0.2
        default: break
        }
        switch abs(drift) {
        case urgent...: self = .urgent(drift)
        case due...: self = .due(drift)
        default: self = .fine(drift)
        }
    }

    var text: String {
        func change(_ drift: Double) -> String { String(format: "Sensor %+.1f °C since last NUC", drift) }
        switch self {
        case .off: return "NUC runs by itself when the camera starts."
        case .running: return "NUC in progress…"
        case .missing: return "NUC failed. Repeat it (⌘R)."
        case .fine(let drift): return change(drift) + " · OK"
        case .due(let drift): return change(drift) + " · NUC advised"
        case .urgent(let drift): return change(drift) + " · run NUC now"
        }
    }

    var colour: NSColor? {
        switch self {
        case .off, .running, .fine: return nil
        case .due: return .systemOrange
        case .missing, .urgent: return .systemRed
        }
    }

    /// The mark repeats the colour for people who cannot tell the colours apart.
    func apply(to button: NSButton) {
        button.title = colour == nil ? "NUC" : "NUC !"
        button.bezelColor = colour
        // macOS drops the bezel colour while the window is in the background.
        button.wantsLayer = true
        button.layer?.cornerRadius = 6
        button.layer?.borderWidth = colour == nil ? 0 : 2
        button.layer?.borderColor = colour?.cgColor
        button.toolTip = text
    }
}
