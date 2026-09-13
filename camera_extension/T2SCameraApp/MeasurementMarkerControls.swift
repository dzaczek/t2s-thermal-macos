import Cocoa

/// Independent hot/cold counts, shared by all objects of one kind.
final class MeasurementMarkerControls: NSStackView, NSTextFieldDelegate {
    private let maxToggle = NSButton(checkboxWithTitle: "Max", target: nil, action: nil)
    private let minToggle = NSButton(checkboxWithTitle: "Min", target: nil, action: nil)
    private let maxField = NSTextField(string: "3")
    private let minField = NSTextField(string: "1")
    private let maxStepper = NSStepper()
    private let minStepper = NSStepper()
    var onChange: ((MeasurementMarkers) -> Void)?

    var options: MeasurementMarkers {
        MeasurementMarkers(maxCount: maxToggle.state == .on ? maxStepper.integerValue : 0,
                           minCount: minToggle.state == .on ? minStepper.integerValue : 0)
    }

    init(name: String, defaults: MeasurementMarkers) {
        super.init(frame: .zero)
        orientation = .horizontal
        alignment = .centerY
        spacing = 5
        for (tag, toggle, field, stepper, count) in [
            (0, maxToggle, maxField, maxStepper, defaults.maxCount),
            (1, minToggle, minField, minStepper, defaults.minCount)
        ] {
            toggle.tag = tag; field.tag = tag; stepper.tag = tag
            toggle.state = count > 0 ? .on : .off
            toggle.target = self; toggle.action = #selector(toggled(_:))
            toggle.setAccessibilityLabel("\(name) \(toggle.title) markers")
            toggle.identifier = NSUserInterfaceItemIdentifier("\(name).\(toggle.title).enabled")
            field.alignment = .right
            field.widthAnchor.constraint(equalToConstant: 34).isActive = true
            field.delegate = self
            field.target = self; field.action = #selector(edited(_:))
            field.setAccessibilityLabel("\(name) \(toggle.title) count")
            field.identifier = NSUserInterfaceItemIdentifier("\(name).\(toggle.title).count")
            field.toolTip = "Up to 1–20 distinct local features per \(name.lowercased()) object."
            stepper.minValue = 1; stepper.maxValue = Double(MeasurementMarkers.limit)
            stepper.increment = 1; stepper.valueWraps = false
            stepper.integerValue = max(1, count)
            stepper.target = self; stepper.action = #selector(stepped(_:))
            stepper.setAccessibilityLabel("Adjust \(name) \(toggle.title) count")
            for control in [toggle as NSControl, field, stepper] {
                control.controlSize = .small
                addArrangedSubview(control)
            }
        }
        sync()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func sync() {
        for (toggle, field, stepper) in [(maxToggle, maxField, maxStepper), (minToggle, minField, minStepper)] {
            field.stringValue = String(stepper.integerValue)
            field.isEnabled = toggle.state == .on
            stepper.isEnabled = toggle.state == .on
        }
    }

    @objc private func toggled(_ sender: NSButton) { sync(); onChange?(options) }
    @objc private func stepped(_ sender: NSStepper) { sync(); onChange?(options) }
    @objc private func edited(_ sender: NSTextField) {
        let stepper = sender.tag == 0 ? maxStepper : minStepper
        if let value = Int(sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) {
            stepper.integerValue = max(1, min(MeasurementMarkers.limit, value))
        }
        sync(); onChange?(options)
    }
    func controlTextDidEndEditing(_ notification: Notification) {
        if let field = notification.object as? NSTextField { edited(field) }
    }
}
