import AppKit

/// A frozen pair keeps correspondence editing independent of camera motion.
/// Nothing is persisted until the user inspects the overlay and presses Save.
final class PlaneCalibrationPanel: NSWindowController, NSWindowDelegate {
    private let camera: VisibleCamera
    private(set) var snapshot: PlaneSnapshot?
    let rgbView = PlanePointView()
    let irView = PlanePointView()
    private let overlay = NSImageView()
    private let status = NSTextField(wrappingLabelWithString: "Start both cameras, place the board flat, then Freeze pair.")
    private let profileName = NSTextField(string: "Electronics bench")
    private let edges = NSButton(checkboxWithTitle: "Contours: RGB pink · IR cyan", target: nil, action: nil)
    private let mode = NSSegmentedControl(labels: ["Mark / move points", "Select board area"], trackingMode: .selectOne, target: nil, action: nil)
    private var saveButton = NSButton()
    private var previewBase: RGBAlignment?
    private var previewApplied: RGBAlignment?
    var hasPreview: Bool { previewBase != nil }
    private let progress = NSTextField(labelWithString: "Freeze both views to begin")
    private var previewButton = NSButton()
    private var fitted: PlaneCalibration?
    private var workToken = UUID()

    init(camera: VisibleCamera) {
        self.camera = camera
        let size = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1200, height: 900)
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: min(1100, size.width - 50), height: min(850, size.height - 50)),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Plane calibration (Beta) · Electronics / flat surface"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        build()
        for canvas in [rgbView, irView] {
            canvas.onChange = { [weak self] in self?.pointsChanged() }
            canvas.onDelete = { [weak self] index in self?.removePair(index) }
        }
        window.center()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        func button(_ title: String, _ action: Selector) -> NSButton {
            let b = NSButton(title: title, target: self, action: action); b.bezelStyle = .rounded; return b
        }
        func label(_ title: String) -> NSTextField {
            let l = NSTextField(wrappingLabelWithString: title); l.font = .systemFont(ofSize: 12); return l
        }
        rgbView.setAccessibilityLabel("Frozen RGB — matching points")
        irView.setAccessibilityLabel("Frozen IR — matching points")
        let rgbColumn = NativeWorkspace.stack([label("RGB · full image in selected mounting orientation"), rgbView], vertical: true)
        let irColumn = NativeWorkspace.stack([label("IR · calibration surface and temperature coordinates"), irView], vertical: true)
        for column in [rgbColumn, irColumn] {
            for child in column.arrangedSubviews { child.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true }
        }
        let images = NativeWorkspace.stack([rgbColumn, irColumn]); images.distribution = .fillEqually
        rgbView.heightAnchor.constraint(equalTo: irView.heightAnchor).isActive = true
        rgbView.heightAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        overlay.imageScaling = .scaleProportionallyUpOrDown
        overlay.heightAnchor.constraint(equalToConstant: 190).isActive = true
        overlay.wantsLayer = true; overlay.layer?.backgroundColor = NSColor.black.cgColor
        profileName.widthAnchor.constraint(equalToConstant: 220).isActive = true
        profileName.setAccessibilityLabel("Plane profile name")
        mode.selectedSegment = 0; mode.target = self; mode.action = #selector(changeMode(_:))
        edges.state = .on; edges.target = self; edges.action = #selector(updateOverlay(_:))
        saveButton = button("Save plane profile", #selector(save(_:))); saveButton.isEnabled = false
        previewButton = button("Preview plane", #selector(preview(_:)))
        previewButton.isEnabled = false
        progress.font = .systemFont(ofSize: 15, weight: .semibold)
        let root = NativeWorkspace.stack([
            progress,
            NativeWorkspace.stack([button("Start RGB", #selector(startRGB(_:))), button("Freeze pair", #selector(freeze(_:))), mode]),
            images,
            label("Click the same physical corner in RGB and IR: numbers must match. Drag a point to correct it; right-click deletes its pair. Use 4–30 points around the surface. Extra points check fit consistency."),
            NativeWorkspace.stack([button("Suggest board corners", #selector(suggest(_:))), button("Undo last pair", #selector(undo(_:))),
                                   button("Clear points", #selector(clear(_:))), previewButton, edges]),
            status,
            overlay,
            NativeWorkspace.stack([label("Profile"), profileName, saveButton, button("Cancel preview", #selector(cancel(_:)))])], vertical: true)
        root.alignment = .leading; root.spacing = 10
        let content = PlanePanelBackground(); window?.contentView = content
        for child in root.arrangedSubviews { child.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true }
        content.addSubview(root); root.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16)])
        window?.minSize = NSSize(width: 950, height: 760)
    }

    @objc private func startRGB(_ sender: Any?) { camera.start(); status.stringValue = "Wait for live RGB, then Freeze pair. IR must also be running." }
    @objc func freeze(_ sender: Any?) {
        do { setSnapshot(try camera.planeSnapshot()) }
        catch { status.stringValue = error.localizedDescription }
    }
    func setSnapshot(_ value: PlaneSnapshot) {
        cancelPreview()
        workToken = UUID(); snapshot = value
        rgbView.image = value.rgbDisplay; irView.image = value.thermal
        rgbView.points = []; irView.points = []
        rgbView.region = CGRect(x: 0, y: 0, width: 1, height: 1); irView.region = rgbView.region
        mode.selectedSegment = 0; changeMode(nil)
        pointsChanged()
        status.stringValue = String(format: "Frozen pair · arrival Δt %+.0f ms · IR %@. Mark corresponding corners, or select the board area in both images and request suggestions.", value.arrivalDeltaMS, value.rotation.displayName)
    }
    @objc private func changeMode(_ sender: Any?) {
        rgbView.selectsRegion = mode.selectedSegment == 1; irView.selectsRegion = rgbView.selectsRegion
    }
    private func cancelPreview() {
        if let previous = previewBase, let applied = previewApplied, let snapshot {
            camera.restorePlanePreview(previous, applied: applied, snapshot: snapshot)
        }
        previewBase = nil; previewApplied = nil; fitted = nil; saveButton.isEnabled = false
    }
    private func pointsChanged() {
        workToken = UUID(); cancelPreview(); overlay.image = nil
        rgbView.highlight = nil; irView.highlight = nil
        let rgb = rgbView.points.count, ir = irView.points.count
        let count = min(rgb, ir)
        previewButton.isEnabled = rgb == ir && count >= 4
        if rgb != ir {
            progress.stringValue = "Match point \(count + 1) in \(rgb > ir ? "IR" : "RGB")"
        } else if count < 4 {
            progress.stringValue = "\(count) of 4 pairs   ·   Mark the same corner in both images"
        } else {
            progress.stringValue = "\(count) pairs   ·   Preview the match or add interior points"
        }
        status.stringValue = "RGB \(rgb)   ·   IR \(ir)   ·   Use at least six well-spaced pairs to help identify misplaced points."
    }
    private func removePair(_ index: Int) {
        if rgbView.points.indices.contains(index) { rgbView.points.remove(at: index) }
        if irView.points.indices.contains(index) { irView.points.remove(at: index) }
        pointsChanged()
    }
    @objc private func undo(_ sender: Any?) {
        let index = max(rgbView.points.count, irView.points.count) - 1
        if index >= 0 { removePair(index) }
    }
    @objc private func clear(_ sender: Any?) { rgbView.points = []; irView.points = []; pointsChanged() }
    @objc private func cancel(_ sender: Any?) {
        workToken = UUID(); cancelPreview(); overlay.image = nil
        status.stringValue = "Preview cancelled. The preceding alignment is restored if it has not been changed elsewhere."
    }
    @objc private func suggest(_ sender: Any?) {
        guard let snapshot else { status.stringValue = "Freeze a live pair first."; return }
        pointsChanged()
        let token = workToken, rgbRegion = rgbView.region, irRegion = irView.region
        status.stringValue = "Searching for a clear board outline in each selected area…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result: Result<([CGPoint], [CGPoint]), Error> = Result {
                (try PlaneImages.rectangle(snapshot.rgbDisplay, region: rgbRegion),
                 try PlaneImages.rectangle(snapshot.thermal, region: irRegion))
            }
            DispatchQueue.main.async {
                guard let self, self.workToken == token else { return }
                switch result {
                case let .success((rgb, ir)):
                    self.rgbView.points = rgb; self.irView.points = ir
                    self.pointsChanged()
                    self.mode.selectedSegment = 0; self.changeMode(nil)
                    self.status.stringValue = "Four corner pairs proposed — verify that both outlines are the SAME board and that numbers match physical corners. Drag to correct; add points to check the interior. Nothing applied yet."
                case let .failure(error): self.status.stringValue = error.localizedDescription
                }
            }
        }
    }
    @objc func preview(_ sender: Any?) {
        guard let snapshot else { status.stringValue = "Freeze a live pair first."; return }
        guard rgbView.points.count == irView.points.count else { status.stringValue = "Complete each pair: RGB and IR must have the same number of points."; return }
        workToken = UUID()
        let pairs = zip(rgbView.points, irView.points).map { PlaneFitter.Pair(rgb: snapshot.nativeRGB($0), ir: $1) }
        let size = CGSize(width: snapshot.thermal.width, height: snapshot.thermal.height)
        do {
            let fit = try PlaneFitter.fit(pairs, irSize: size)
            let plane = PlaneCalibration(name: profileName.stringValue, transform: fit.transform, irRotation: snapshot.rotation.rawValue,
                                         rgbAspect: Double(snapshot.rgb.width) / Double(snapshot.rgb.height), rms: fit.rms, pointCount: pairs.count)
            let old = camera.alignment
            guard camera.applyPlane(plane, snapshot: snapshot) else { status.stringValue = "Camera changed or restarted. Freeze a new pair."; return }
            if previewBase == nil { previewBase = old }
            fitted = plane; previewApplied = camera.alignment; saveButton.isEnabled = true
            status.stringValue = String(format: "Preview · %d pairs · RMS %.2f IR px. %@ Inspect contours across the board before saving.", pairs.count, fit.rms,
                pairs.count == 4 ? "Four pairs define an exact warp; zero error is not independent validation." : "Residual measures agreement of the selected points.")
            progress.stringValue = String(format: "%d pairs   ·   RMS %.2f px   ·   Largest residual %.2f px", pairs.count, fit.rms, fit.errors.max() ?? 0)
            updateOverlay(nil)
        } catch {
            cancelPreview(); overlay.image = nil; status.stringValue = error.localizedDescription
            if let suspect = PlaneFitter.suspect(pairs, irSize: size) {
                rgbView.highlight = suspect.index; irView.highlight = suspect.index
                progress.stringValue = String(format: "Check pair %d   ·   %.1f IR px from the prediction of the other points", suspect.index + 1, suspect.error)
                status.stringValue = "Drag the highlighted point to its matching feature, or right-click to remove the pair. Then preview again."
            }
        }
    }
    @objc private func updateOverlay(_ sender: Any?) {
        guard let snapshot, let fitted else { return }
        overlay.image = PlaneImages.overlay(rgb: snapshot.rgb, thermal: snapshot.thermal, transform: fitted.transform, contours: edges.state == .on)
            .map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    }
    @objc private func save(_ sender: Any?) {
        guard var fitted, let snapshot, camera.alignment.plane == fitted else {
            status.stringValue = "Preview the current point pairs again before saving."; return
        }
        fitted.name = profileName.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if fitted.name.isEmpty { fitted.name = "Electronics bench" }
        guard camera.applyPlane(fitted, snapshot: snapshot, preserveDisplay: true) else { status.stringValue = "Camera changed. Freeze a new pair."; return }
        camera.saveAlignment(); previewBase = nil; previewApplied = nil; saveButton.isEnabled = false
        status.stringValue = "Saved ‘\(fitted.name)’ for this RGB camera. Keep mounting, focus and surface height fixed; recalibrate when they change."
    }
    func windowWillClose(_ notification: Notification) { workToken = UUID(); cancelPreview() }
}

private final class PlanePanelBackground: NSView {
    override var wantsDefaultClipping: Bool { true }
    override func draw(_ dirtyRect: NSRect) { NSColor.windowBackgroundColor.setFill(); bounds.fill() }
}

final class PlanePointView: NSView {
    var highlight: Int? { didSet { needsDisplay = true } }
    var image: CGImage? { didSet { needsDisplay = true } }
    var points: [CGPoint] = [] { didSet { needsDisplay = true } }
    var region = CGRect(x: 0, y: 0, width: 1, height: 1) { didSet { needsDisplay = true } }
    var selectsRegion = false
    var onChange: (() -> Void)?
    var onDelete: ((Int) -> Void)?
    private var draggedPoint: Int?
    private var regionStart: CGPoint?
    override var isFlipped: Bool { true }
    override var wantsDefaultClipping: Bool { true }
    var imageRect: CGRect {
        guard let image else { return .zero }
        let scale = min(bounds.width / Double(image.width), bounds.height / Double(image.height))
        let size = CGSize(width: Double(image.width) * scale, height: Double(image.height) * scale)
        return CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
    }
    func normalized(_ p: CGPoint) -> CGPoint? {
        let rect = imageRect
        guard rect.width > 0, rect.height > 0, rect.contains(p) else { return nil }
        return CGPoint(x: (p.x - rect.minX) / rect.width, y: (p.y - rect.minY) / rect.height)
    }
    private func display(_ p: CGPoint) -> CGPoint { CGPoint(x: imageRect.minX + p.x * imageRect.width, y: imageRect.minY + p.y * imageRect.height) }
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current?.cgContext.clip(to: bounds)
        NSColor.black.setFill(); bounds.fill()
        guard let image else { return }
        NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            .draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        let roi = CGRect(x: imageRect.minX + region.minX * imageRect.width, y: imageRect.minY + region.minY * imageRect.height,
                         width: region.width * imageRect.width, height: region.height * imageRect.height)
        NSColor.systemYellow.setStroke(); let outline = NSBezierPath(rect: roi); outline.lineWidth = 1.5; outline.stroke()
        for (i, value) in points.enumerated() {
            let p = display(value), dot = NSBezierPath(ovalIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
            if highlight == i {
                let ring = NSBezierPath(ovalIn: dot.bounds.insetBy(dx: -6, dy: -6))
                NSColor.systemOrange.setStroke(); ring.lineWidth = 3; ring.stroke()
            }
            (highlight == i ? NSColor.systemOrange : NSColor.systemCyan).setFill(); dot.fill(); NSColor.black.setStroke(); dot.lineWidth = 2; dot.stroke()
            NSGraphicsContext.saveGraphicsState()
            let badge = CGRect(x: min(bounds.maxX - 26, p.x + 8), y: max(0, p.y - 12), width: 24, height: 21)
            (highlight == i ? NSColor.systemOrange : NSColor.white).setFill(); NSBezierPath(roundedRect: badge, xRadius: 3, yRadius: 3).fill()
            NSAttributedString(string: "\(i + 1)", attributes: [.font: NSFont.boldSystemFont(ofSize: 14), .foregroundColor: NSColor.black])
                .draw(in: badge.insetBy(dx: 3, dy: 1))
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard let p = normalized(local) else { return }
        if selectsRegion { regionStart = p; return }
        if let i = points.indices.min(by: { hypot(display(points[$0]).x - local.x, display(points[$0]).y - local.y) < hypot(display(points[$1]).x - local.x, display(points[$1]).y - local.y) }),
           hypot(display(points[i]).x - local.x, display(points[i]).y - local.y) < 14 { draggedPoint = i }
        else if points.count < 30 { points.append(p); draggedPoint = points.count - 1; onChange?() }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let p = normalized(convert(event.locationInWindow, from: nil)) else { return }
        if let start = regionStart {
            let candidate = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
            if candidate.width >= 0.03 && candidate.height >= 0.03 { region = candidate; onChange?() }
        } else if let i = draggedPoint { points[i] = p; onChange?() }
    }
    override func mouseUp(with event: NSEvent) { draggedPoint = nil; regionStart = nil }
    override func rightMouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if let i = points.indices.min(by: { hypot(display(points[$0]).x - local.x, display(points[$0]).y - local.y) < hypot(display(points[$1]).x - local.x, display(points[$1]).y - local.y) }),
           hypot(display(points[i]).x - local.x, display(points[i]).y - local.y) < 18 { onDelete?(i) }
    }
}
