import Cocoa
import AVFoundation

/// A non-modal panel: the real combined image stays visible while it is aligned.
final class RGBAlignmentPanel: NSWindowController, NSTextFieldDelegate {
    private let sections = NSSegmentedControl(labels: ["Setup", "Flat surface", "Hand", "Fine tune", "Timing"],
                                              trackingMode: .selectOne, target: nil, action: nil)
    private var pages: [NSStackView] = []
    private var pageHeights: [NSLayoutConstraint] = []
    private let opacityValue = NSTextField(labelWithString: "50%")
    private let opacityLabel = NSTextField(labelWithString: "Thermal opacity")
    private let feedback = NSTextField(wrappingLabelWithString: "")
    private var displayedNumbers: [String: (text: String, value: Double)] = [:]
    private let camera: VisibleCamera
    private let irRotation: () -> ImageRotation
    private let setIRRotation: ((ImageRotation) -> Void)?
    private let irOrientation = NSSegmentedControl()
    private var devices: [AVCaptureDevice] = []
    private let devicePicker = NSPopUpButton()
    private let modePicker = NSPopUpButton()
    private let alpha = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let mirror = NSButton(checkboxWithTitle: "Mirror RGB horizontally", target: nil, action: nil)
    private let centredZoom = NSButton(checkboxWithTitle: "Keep IR view centre fixed when scaling RGB", target: nil, action: nil)
    private let status = NSTextField(wrappingLabelWithString: "RGB stopped")
    private let motionStatus = NSTextField(wrappingLabelWithString: "Move a hand to match both views automatically.")
    private let irDetectionImage = NSImageView()
    private let rgbDetectionImage = NSImageView()
    private let irDetectionReason = NSTextField(wrappingLabelWithString: "Ready for calibration")
    private let rgbDetectionReason = NSTextField(wrappingLabelWithString: "Ready for calibration")
    private let irDetectionTitle = NSTextField(labelWithString: "IR detection")
    private let rgbDetectionTitle = NSTextField(labelWithString: "RGB detection")
    private var previewButton = NSButton()
    private var acceptButton = NSButton()
    private var fields: [String: NSTextField] = [:]
    private var timer: Timer?
    private var hadCandidate = false
    private var planePanel: PlaneCalibrationPanel?
    private var lastPlane: PlaneCalibration?
    private var planeSensitive: [NSControl] = []
    private let planeStatus = NSTextField(wrappingLabelWithString: "No plane profile active")

    init(camera: VisibleCamera, irRotation: @escaping () -> ImageRotation = { .none },
         setIRRotation: ((ImageRotation) -> Void)? = nil) {
        self.camera = camera
        self.irRotation = irRotation
        self.setIRRotation = setIRRotation
        let height = min(740, (NSScreen.main?.visibleFrame.height ?? 900) - 90)
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 510, height: height),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "IR + RGB (Beta) — alignment"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        build()
        refreshDevices(nil)
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }; self.status.stringValue = self.camera.status
            self.irOrientation.selectedSegment = self.irRotation().rawValue
            let motion = self.camera.motionState
            if motion.hasCandidate && !self.hadCandidate { self.sync() }
            self.hadCandidate = motion.hasCandidate
            self.motionStatus.stringValue = motion.message
            self.previewButton.isEnabled = motion.hasCandidate
            self.acceptButton.isEnabled = motion.hasCandidate
            let diagnostic = self.camera.detectionDiagnostics
            let irAngle = Double(self.irRotation().rawValue) * 90
            let alignment = self.camera.alignment
            if alignment.plane != self.lastPlane { self.lastPlane = alignment.plane; self.sync() }
            let irImage = diagnostic.ir.flatMap { MotionAlignment.orientedPreview($0, degrees: irAngle) }
            let rgbImage = diagnostic.rgb.flatMap { MotionAlignment.orientedPreview($0, degrees: alignment.degrees, mirrored: alignment.mirrored) }
            self.irDetectionImage.image = irImage.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            self.rgbDetectionImage.image = rgbImage.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            self.irDetectionTitle.stringValue = "IR detection · \(self.irRotation().displayName)"
            self.rgbDetectionTitle.stringValue = String(format: "RGB detection · %.2f°%@", alignment.degrees,
                                                        alignment.mirrored ? " · mirror" : "")
            self.irDetectionReason.stringValue = diagnostic.irReason
            self.rgbDetectionReason.stringValue = diagnostic.rgbReason
            self.resizePage()
        }
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { timer?.invalidate() }

    private func build() {
        func label(_ value: String) -> NSTextField {
            let field = NSTextField(wrappingLabelWithString: value)
            field.font = .systemFont(ofSize: 12)
            field.textColor = .secondaryLabelColor
            return field
        }
        func button(_ name: String, _ action: Selector) -> NSButton {
            let result = NSButton(title: name, target: self, action: action)
            result.bezelStyle = .rounded
            if ["↺ 90°", "Reset angle", "↻ 90°", "Auto-align with hand · 18 seconds",
                "← 1 px", "↑ 1 px", "↓ 1 px", "→ 1 px", "X −0.25", "X +0.25", "Y −0.25", "Y +0.25",
                "Scale −0.1%", "Scale +0.1%", "−0.05°", "+0.05°"].contains(name) { planeSensitive.append(result) }
            return result
        }
        func number(_ key: String, _ title: String, _ value: String) -> NSStackView {
            let field = NSTextField(string: value)
            field.widthAnchor.constraint(equalToConstant: 70).isActive = true
            field.target = self
            field.action = #selector(apply(_:))
            field.delegate = self
            field.setAccessibilityLabel(title)
            fields[key] = field
            if ["x", "y", "zoom", "angle"].contains(key) { planeSensitive.append(field) }
            return NativeWorkspace.stack([label(title), field])
        }
        devicePicker.target = self
        devicePicker.action = #selector(selectDevice(_:))
        modePicker.addItems(withTitles: ["Thermal only", "RGB + temperature markers", "Blend IR + RGB", "Thermal + RGB contours"])
        modePicker.target = self
        modePicker.action = #selector(apply(_:))
        alpha.target = self
        alpha.action = #selector(apply(_:))
        alpha.isContinuous = true
        opacityLabel.font = .systemFont(ofSize: 12)
        opacityLabel.textColor = .secondaryLabelColor
        mirror.target = self
        mirror.action = #selector(apply(_:))
        centredZoom.state = .on
        planeSensitive.append(contentsOf: [mirror, centredZoom])
        irOrientation.segmentCount = 4
        irOrientation.trackingMode = .selectOne
        for rotation in ImageRotation.allCases {
            irOrientation.setLabel(rotation.displayName, forSegment: rotation.rawValue)
        }
        irOrientation.selectedSegment = irRotation().rawValue
        irOrientation.target = self
        irOrientation.action = #selector(changeIROrientation(_:))
        irOrientation.isEnabled = setIRRotation != nil
        irOrientation.setAccessibilityLabel("IR mounting orientation")
        status.font = .systemFont(ofSize: 11)
        motionStatus.font = .systemFont(ofSize: 11)
        previewButton = button("Preview match", #selector(previewMotion(_:)))
        acceptButton = button("Keep auto match", #selector(acceptMotion(_:)))
        previewButton.isEnabled = false
        acceptButton.isEnabled = false
        for image in [irDetectionImage, rgbDetectionImage] {
            image.imageScaling = .scaleProportionallyUpOrDown
            image.heightAnchor.constraint(equalToConstant: 135).isActive = true
            image.wantsLayer = true
            image.layer?.backgroundColor = NSColor.black.cgColor
        }
        for reason in [irDetectionReason, rgbDetectionReason] {
            reason.font = .systemFont(ofSize: 11)
            reason.heightAnchor.constraint(equalToConstant: 44).isActive = true
        }
        for title in [irDetectionTitle, rgbDetectionTitle] { title.font = .systemFont(ofSize: 11) }
        let irDiagnostic = NativeWorkspace.stack([irDetectionTitle, irDetectionImage, irDetectionReason], vertical: true)
        let rgbDiagnostic = NativeWorkspace.stack([rgbDetectionTitle, rgbDetectionImage, rgbDetectionReason], vertical: true)
        for column in [irDiagnostic, rgbDiagnostic] {
            for child in column.arrangedSubviews { child.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true }
        }
        let diagnostics = NativeWorkspace.stack([irDiagnostic, rgbDiagnostic])
        diagnostics.distribution = .fillEqually
        func heading(_ title: String) -> NSTextField {
            let field = NSTextField(labelWithString: title)
            field.font = .systemFont(ofSize: 15, weight: .semibold)
            return field
        }
        func page(_ children: [NSView]) -> NSStackView {
            let stack = NativeWorkspace.stack(children, vertical: true)
            stack.spacing = 10
            for child in children { child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
            return stack
        }
        let setup = page([
            heading("Mounting orientation"),
            NativeWorkspace.stack([label("Thermal"), irOrientation]),
            NativeWorkspace.stack([label("RGB"), button("↺ 90°", #selector(rotateRGBLeft(_:))),
                button("Reset angle", #selector(resetRGBRotation(_:))), button("↻ 90°", #selector(rotateRGBRight(_:)))]),
            mirror,
            heading("Choose a calibration method"),
            label("Use Flat surface for a fixed bench or circuit board. Use Hand for a quick match at your working distance. Fine tune adjusts individual edges."),
            button("Match a flat surface…", #selector(showPlaneCalibration(_:))),
            button("Set up hand alignment", #selector(showHand(_:)))])
        let board = page([
            heading("Match a flat surface"),
            label("Keep both cameras fixed. Choose a board with corners visible in both views. Objects above the board may still appear shifted."),
            button("Calibrate plane… (Beta)", #selector(showPlaneCalibration(_:))),
            planeStatus, button("Use hand / scale alignment", #selector(disablePlane(_:)))])
        let hand = page([
            heading("Match a moving hand"),
            label("Leave both views empty for 2 seconds. Then hold your palm left, right, above and below centre. Pause a second at each position and keep the distance fixed."),
            button("Auto-align with hand · 18 seconds", #selector(startMotion(_:))),
            motionStatus, diagnostics,
            label("Check that the cyan dots follow the same part of your palm. A reliable match is applied automatically."),
            NativeWorkspace.stack([previewButton, acceptButton, button("Cancel", #selector(cancelMotion(_:)))]),
            button("Copy calibration diagnostics", #selector(copyCalibrationReport(_:)))])
        let manual = page([
            heading("Adjust RGB over the thermal image"),
            NativeWorkspace.stack([number("x", "X · IR pixels", "0"), number("y", "Y · IR pixels", "0")]),
            NativeWorkspace.stack([number("zoom", "RGB scale %", "100"), number("angle", "RGB angle °", "0")]),
            centredZoom,
            label("Move RGB if all edges are offset. Adjust scale if the gap grows towards the corners."),
            NativeWorkspace.stack([button("← 1 px", #selector(panRGBLeft(_:))), button("↑ 1 px", #selector(panRGBUp(_:))),
                                   button("↓ 1 px", #selector(panRGBDown(_:))), button("→ 1 px", #selector(panRGBRight(_:)))]),
            label("Fine correction · RGB only"),
            NativeWorkspace.stack([button("X −0.25", #selector(nudgeLeft(_:))), button("X +0.25", #selector(nudgeRight(_:))),
                                   button("Y −0.25", #selector(nudgeUp(_:))), button("Y +0.25", #selector(nudgeDown(_:)))]),
            NativeWorkspace.stack([button("Scale −0.1%", #selector(scaleDown(_:))), button("Scale +0.1%", #selector(scaleUp(_:))),
                                   button("−0.05°", #selector(fineLeft(_:))), button("+0.05°", #selector(fineRight(_:)))]),
            label("Scale range 10–1000%. Only the RGB image moves.")
        ])
        let timing = page([
            heading("Frame timing"),
            NativeWorkspace.stack([number("offset", "RGB offset ms", "0"), number("tolerance", "Tolerance ms", "100")]),
            label("Frames are paired by arrival time. Adjust offset for consistent lag. A larger tolerance allows more time between frames. Unmatched frames show thermal only.")])
        pages = [setup, board, hand, manual, timing]
        sections.target = self
        sections.action = #selector(changeSection(_:))
        sections.selectedSegment = 0
        sections.setAccessibilityLabel("Alignment settings")
        opacityValue.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        opacityValue.widthAnchor.constraint(equalToConstant: 40).isActive = true
        feedback.font = .systemFont(ofSize: 12, weight: .medium)
        let body = NSView()
        for page in pages {
            body.addSubview(page)
            page.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([page.topAnchor.constraint(equalTo: body.topAnchor),
                                         page.leadingAnchor.constraint(equalTo: body.leadingAnchor),
                                         page.trailingAnchor.constraint(equalTo: body.trailingAnchor)])
            pageHeights.append(page.bottomAnchor.constraint(equalTo: body.bottomAnchor))
        }
        let separator = NSBox(); separator.boxType = .separator
        let root = NativeWorkspace.stack([
            heading("Visible camera"), devicePicker,
            NativeWorkspace.stack([button("Refresh cameras", #selector(refreshDevices(_:))),
                button("Start RGB", #selector(start(_:))), button("Stop RGB", #selector(stop(_:)))]),
            status, modePicker,
            NativeWorkspace.stack([opacityLabel, alpha, opacityValue,
                button("Blend 50%", #selector(blend(_:)))]),
            sections, body, separator,
            NativeWorkspace.stack([button("Reset alignment", #selector(reset(_:))), button("Save for this camera", #selector(save(_:)))]),
            feedback])
        changeSection(sections)
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        for child in root.arrangedSubviews { child.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true }
        let content = RGBPanelContent(frame: NSRect(x: 0, y: 0, width: 510, height: 850))
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            root.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -18)
        ])
        let scroll = NSScrollView(frame: window!.contentView!.bounds)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = content
        window?.contentView = scroll
        content.setFrameSize(NSSize(width: scroll.contentSize.width, height: scroll.contentSize.height))
        resizePage()
    }

    private func resizePage() {
        guard let scroll = window?.contentView as? NSScrollView, let content = scroll.documentView,
              let root = content.subviews.first as? NSStackView else { return }
        content.layoutSubtreeIfNeeded()
        content.setFrameSize(NSSize(width: scroll.contentSize.width, height: max(scroll.contentSize.height, root.fittingSize.height + 36)))
    }

    @objc private func changeSection(_ sender: NSSegmentedControl) {
        guard pages.indices.contains(sender.selectedSegment) else { return }
        NSLayoutConstraint.deactivate(pageHeights)
        for (index, page) in pages.enumerated() { page.isHidden = index != sender.selectedSegment }
        pageHeights[sender.selectedSegment].isActive = true
        resizePage()
    }

    @objc private func showHand(_ sender: Any?) {
        sections.selectedSegment = 2
        changeSection(sections)
    }

    @objc private func blend(_ sender: Any?) {
        modePicker.selectItem(at: 2)
        alpha.doubleValue = 0.5
        apply(nil)
    }

    @objc private func refreshDevices(_ sender: Any?) {
        let previous = devicePicker.selectedItem?.representedObject as? String
        devices = VisibleCamera.devices()
        devicePicker.removeAllItems()
        for device in devices {
            devicePicker.addItem(withTitle: device.localizedName)
            devicePicker.lastItem?.representedObject = device.uniqueID
        }
        if let index = devices.firstIndex(where: { $0.uniqueID == previous }) {
            devicePicker.selectItem(at: index)
        } else { selectDevice(nil) }
        if devices.isEmpty { status.stringValue = "No ordinary camera found. Connect one and refresh." }
    }

    @objc private func selectDevice(_ sender: Any?) {
        camera.select(devicePicker.selectedItem?.representedObject as? String ?? "")
        sync()
    }
    @objc private func start(_ sender: Any?) {
        guard devicePicker.selectedItem != nil else { return }
        if camera.alignment.mode == 0 { modePicker.selectItem(at: 2); apply(nil) }
        camera.start()
    }
    @objc private func stop(_ sender: Any?) { camera.stop() }
    @objc private func changeIROrientation(_ sender: NSSegmentedControl) {
        guard let rotation = ImageRotation(rawValue: sender.selectedSegment) else { return }
        setIRRotation?(rotation)
        sync()
    }
    @objc private func rotateRGBLeft(_ sender: Any?) { turnRGB(by: -90) }
    @objc private func rotateRGBRight(_ sender: Any?) { turnRGB(by: 90) }
    @objc private func fineLeft(_ sender: Any?) { turnRGB(by: -0.05) }
    @objc private func fineRight(_ sender: Any?) { turnRGB(by: 0.05) }
    @objc private func scaleDown(_ sender: Any?) { adjustRGB(scale: -0.001) }
    @objc private func scaleUp(_ sender: Any?) { adjustRGB(scale: 0.001) }
    @objc private func nudgeLeft(_ sender: Any?) { adjustRGB(x: -0.25) }
    @objc private func nudgeRight(_ sender: Any?) { adjustRGB(x: 0.25) }
    @objc private func nudgeUp(_ sender: Any?) { adjustRGB(y: -0.25) }
    @objc private func nudgeDown(_ sender: Any?) { adjustRGB(y: 0.25) }
    @objc private func panRGBLeft(_ sender: Any?) { adjustRGB(x: -1) }
    @objc private func panRGBRight(_ sender: Any?) { adjustRGB(x: 1) }
    @objc private func panRGBUp(_ sender: Any?) { adjustRGB(y: -1) }
    @objc private func panRGBDown(_ sender: Any?) { adjustRGB(y: 1) }
    private func adjustRGB(x: Double = 0, y: Double = 0, scale: Double = 0) {
        var settings = camera.alignment
        settings.x = min(256, max(-256, settings.x + x))
        settings.y = min(256, max(-256, settings.y + y))
        let zoom = min(RGBAlignment.scaleRange.upperBound,
                       max(RGBAlignment.scaleRange.lowerBound, settings.zoom + scale))
        if centredZoom.state == .on && zoom != settings.zoom {
            guard let scaled = settings.scaled(to: zoom) else {
                status.stringValue = "Scale would exceed the X/Y range. Use a smaller change or turn off fixed-centre scaling."; return
            }
            settings = scaled
        } else { settings.zoom = zoom }
        camera.alignment = settings
        sync()
    }
    @objc private func resetRGBRotation(_ sender: Any?) {
        var settings = camera.alignment
        settings.degrees = 0
        camera.alignment = settings
        sync()
    }
    private func turnRGB(by degrees: Double) {
        var settings = camera.alignment
        var angle = (settings.degrees + degrees).truncatingRemainder(dividingBy: 360)
        if angle > 180 { angle -= 360 }
        if angle < -180 { angle += 360 }
        settings.degrees = angle
        camera.alignment = settings
        sync()
    }
    @objc private func startMotion(_ sender: Any?) { camera.beginMotion(irRotation: irRotation()); motionStatus.stringValue = camera.motionState.message }
    @objc func showPlaneCalibration(_ sender: Any?) {
        if planePanel == nil { planePanel = PlaneCalibrationPanel(camera: camera) }
        planePanel?.showWindow(sender); planePanel?.window?.makeKeyAndOrderFront(nil)
        if planePanel?.snapshot == nil { planePanel?.freeze(nil) }
    }
    @objc private func disablePlane(_ sender: Any?) {
        var settings = camera.alignment; settings.plane = nil; camera.alignment = settings; sync()
    }
    @objc private func previewMotion(_ sender: Any?) { camera.previewMotion(); sync() }
    @objc private func acceptMotion(_ sender: Any?) { camera.acceptMotion(); sync() }
    @objc private func cancelMotion(_ sender: Any?) { camera.cancelMotion(); sync() }
    @objc private func copyCalibrationReport(_ sender: Any?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(camera.calibrationReport, forType: .string)
        status.stringValue = "Copied last completed attempt: fit result, timing and point coordinates (no images)."
    }
    @objc private func save(_ sender: Any?) {
        guard planePanel?.hasPreview != true else { feedback.stringValue = "Save or cancel the plane preview first."; return }
        guard applyFields() else { return }
        guard devicePicker.selectedItem != nil else { feedback.stringValue = "Select a camera first."; return }
        camera.saveAlignment()
        feedback.stringValue = "Alignment saved for this camera."
    }
    @objc private func reset(_ sender: Any?) {
        let mode = camera.alignment.mode
        camera.alignment = RGBAlignment()
        var settings = camera.alignment; settings.mode = mode; camera.alignment = settings
        sync()
    }
    func controlTextDidEndEditing(_ obj: Notification) { apply(nil) }

    @objc private func apply(_ sender: Any?) { _ = applyFields() }

    private func applyFields() -> Bool {
        func value(_ key: String) -> Double? {
            guard let field = fields[key] else { return nil }
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let original = displayedNumbers[key], text == original.text { return original.value }
            return Double(text.replacingOccurrences(of: ",", with: "."))
        }
        guard let x = value("x"), let y = value("y"), let zoom = value("zoom"), let angle = value("angle"),
              let offset = value("offset"), let tolerance = value("tolerance") else { feedback.stringValue = "Enter a number in every field."; return false }
        let old = camera.alignment
        var settings = RGBAlignment(x: x, y: y, zoom: zoom / 100, degrees: angle,
                                    mirrored: mirror.state == .on, alpha: alpha.doubleValue,
                                    mode: modePicker.indexOfSelectedItem, timeOffsetMS: offset, toleranceMS: tolerance, plane: old.plane)
        if fields["zoom"]?.stringValue == displayedNumbers["zoom"]?.text {
            settings.zoom = old.zoom
        }
        if old.plane != nil {
            settings.x = old.x; settings.y = old.y; settings.zoom = old.zoom
            settings.degrees = old.degrees; settings.mirrored = old.mirrored
        } else if centredZoom.state == .on && settings.zoom != old.zoom {
            guard let scaled = old.scaled(to: settings.zoom) else {
                feedback.stringValue = "Scale would exceed the supported position or zoom range."; return false
            }
            settings.x = scaled.x + (x - old.x)
            settings.y = scaled.y + (y - old.y)
        }
        guard settings.isValid else { feedback.stringValue = "Check values: scale 10–1000%, angle ±180°, X/Y ±256, tolerance 10–500 ms, offset ±500 ms."; return false }
        feedback.stringValue = ""
        camera.alignment = settings
        sync() // Refresh the X/Y values changed by fixed-centre scaling.
        return true
    }
    private func sync() {
        irOrientation.selectedSegment = irRotation().rawValue
        let s = camera.alignment
        for control in planeSensitive { control.isEnabled = s.plane == nil }
        planeStatus.stringValue = s.plane.map { "Active plane: \($0.name) · \($0.pointCount) pairs. Keep camera mounting, focus and surface height fixed." }
            ?? "No plane profile active. Freeze the board and match its corners to correct perspective."
        for (key, value) in ["x":s.x, "y":s.y, "zoom":s.zoom * 100, "angle":s.degrees, "offset":s.timeOffsetMS, "tolerance":s.toleranceMS] {
            // Retain full precision until the user actually edits a field.
            let text = String(format: "%.7g", value)
            displayedNumbers[key] = (text, value)
            fields[key]?.stringValue = text
            fields[key]?.toolTip = String(value)
        }
        modePicker.selectItem(at: s.mode)
        alpha.doubleValue = s.alpha
        opacityLabel.stringValue = s.mode == 3 ? "Contour strength" : "Thermal opacity"
        alpha.setAccessibilityLabel(s.mode == 3 ? "RGB contour strength" : "Thermal image opacity")
        opacityValue.stringValue = "\(Int((s.alpha * 100).rounded()))%"
        mirror.state = s.mirrored ? .on : .off
    }
}

private final class RGBPanelContent: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
    }
}
