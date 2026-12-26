import AppKit
import AVFoundation
import CoreImage

struct RGBAlignment: Codable, Equatable {
    static let scaleRange = 0.1...10.0
    // Offsets in displayed IR pixels, relative to the shared image centre.
    // RGB angle is absolute: changing IR mounting orientation never turns RGB.
    var x = 0.0
    var y = 0.0
    var zoom = 1.0
    var degrees = 0.0
    var mirrored = false
    var alpha = 0.5
    var mode = 0 // thermal / RGB with measurements / blend / thermal with RGB contours
    var timeOffsetMS = 0.0
    var toleranceMS = 100.0
    var plane: PlaneCalibration? = nil

    /// Keep the RGB feature under a displayed IR anchor stationary while
    /// changing magnification. Anchor coordinates are relative to IR centre.
    /// Adjust translation with scale; otherwise zoom pivots about RGB centre.
    func scaled(to value: Double, around anchor: CGPoint = .zero) -> RGBAlignment? {
        guard isValid, plane == nil, Self.scaleRange.contains(value), anchor.x.isFinite, anchor.y.isFinite else { return nil }
        var result = self
        let ratio = value / zoom
        result.zoom = value
        result.x = anchor.x + (x - anchor.x) * ratio
        result.y = anchor.y + (y - anchor.y) * ratio
        return result.isValid ? result : nil
    }

    var isValid: Bool {
        [x, y, zoom, degrees, alpha, timeOffsetMS, toleranceMS].allSatisfy(\.isFinite)
            && abs(x) <= 256 && abs(y) <= 256 && Self.scaleRange.contains(zoom)
            && abs(degrees) <= 180 && (0...1).contains(alpha) && (0...3).contains(mode)
            && abs(timeOffsetMS) <= 500 && (10...500).contains(toleranceMS)
            && (plane?.isValid ?? true)
    }
}

/// Independent RGB capture. Arrival-time matching is software alignment, not
/// hardware synchronisation of exposure; unmatched images are never reused.
final class VisibleCamera {
    struct Sample { let image: CGImage; let time: TimeInterval }
    struct Pair { let image: CGImage?; let alignment: RGBAlignment; let note: String }
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "cat.sysop.t2scamera.rgb.session")
    private let framesQueue = DispatchQueue(label: "cat.sysop.t2scamera.rgb.frames")
    private let alignmentQueue = DispatchQueue(label: "cat.sysop.t2scamera.rgb.alignment", qos: .userInitiated)
    private var alignmentBusy = false
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var samples: [Sample] = []
    private var settings = RGBAlignment()
    private var generation = 0
    private var receiver: RGBReceiver?
    private var selectedID = ""
    private var cameraStatus = "RGB stopped"
    private var motion: MotionAlignmentSession?
    private var lastMotion: MotionAlignmentSession?
    private var lastIRArrival = -Double.infinity
    private var latestIR: (values: [Double], rotation: ImageRotation, arrival: TimeInterval)?
    private var candidate: MotionAlignment.Result?
    private var beforePreview: RGBAlignment?
    private var motionMessage = "Start both cameras. The first 2 seconds capture an empty background; then move one hand in both views."
    private var lastFitReport = "No completed calibration attempt yet."

    var calibrationReport: String {
        lock.lock(); defer { lock.unlock() }
        return lastFitReport
    }

    var detectionDiagnostics: (ir: CGImage?, rgb: CGImage?, irReason: String, rgbReason: String) {
        lock.lock(); defer { lock.unlock() }
        guard let current = motion ?? lastMotion else { return (nil, nil, "Ready for calibration", "Ready for calibration") }
        return (current.irPreview, current.rgbPreview,
                current.streamIssue ?? current.irDetection.reason,
                current.streamIssue ?? current.rgbDetection.reason)
    }

    var motionState: (message: String, hasCandidate: Bool, running: Bool) {
        lock.lock(); defer { lock.unlock() }
        if let motion {
            let elapsed = ProcessInfo.processInfo.systemUptime - motion.started
            if ProcessInfo.processInfo.systemUptime - lastIRArrival > 1 {
                motion.streamIssue = "No valid IR frames — check IR ON and temperature readings"
            }
            if elapsed >= MotionAlignmentSession.duration {
                if !motion.fitting {
                    motion.fitting = true
                    let observations = motion.observations, base = settings
                    let captureFailure = motion.streamIssue ?? (motion.backgroundFrames < 4 ? motion.failureMessage : nil)
                    let rotation = motion.irRotation?.displayName ?? "unknown"
                    let detectorSummary = "IR detector: current warm silhouette with positive-change support\nLast IR: \(motion.irDetection.reason)\nLast RGB: \(motion.rgbDetection.reason)"
                    motionMessage = "Computing automatic scale, rotation and position…"
                    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                        let assessment = MotionAlignment.assess(observations, base: base)
                        let result = captureFailure == nil ? assessment.result : nil
                        guard let self else { return }
                        self.lock.lock(); defer { self.lock.unlock() }
                        guard self.motion === motion else { return }
                        self.motion = nil; self.candidate = result
                        let outcome = captureFailure ?? assessment.message
                        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "test"
                        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "test"
                        let rows = observations.map { o in
                            [o.time, o.rgbTime, o.rgb.x, o.rgb.y, o.thermal.x, o.thermal.y]
                                .map { $0.map { String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "" }
                                .joined(separator: ",")
                        }
                        self.lastFitReport = "T2S \(version) (\(build)) calibration\nIR rotation: \(rotation)\nRGB detector: Vision hand landmarks\n\(detectorSummary)\nRGB arrival offset: \(base.timeOffsetMS) ms; tolerance: \(base.toleranceMS) ms\n\(outcome)\nIR_time_s,RGB_time_s,RGB_x,RGB_y,IR_x,IR_y\n" + rows.joined(separator: "\n")
                        if let result {
                            self.beforePreview = self.settings
                            self.settings = result.alignment
                            self.motionMessage = String(format: "Auto match applied: %.1f%% · %.2f° · error %.1f IR px. Adjust +/− if needed; Save keeps it, Cancel restores the previous match.",
                                result.alignment.zoom * 100, result.alignment.degrees, result.error)
                        } else { self.motionMessage = outcome }
                    }
                }
            } else if elapsed < MotionAlignmentSession.backgroundSeconds {
                motionMessage = "BACKGROUND · keep the hand out of both views · \(max(1, 2 - Int(elapsed))) s"
            } else {
                motionMessage = "Visit left/right and upper/lower positions; pause 1 s at each · \(max(0, Int(MotionAlignmentSession.duration - elapsed))) s · IR \(motion.detectedIR ? "found" : "searching") · RGB \(motion.detectedRGB ? "found" : "searching") · \(motion.observations.count) pairs"
                if let issue = motion.streamIssue { motionMessage = issue }
            }
        }
        return (motionMessage, candidate != nil, motion != nil)
    }

    func beginMotion(irRotation: ImageRotation = .none) {
        lock.lock(); defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        guard let last = samples.last, now - last.time < 0.5 else {
            motionMessage = "Start RGB and wait for a live image first."; return
        }
        guard now - lastIRArrival < 0.65 else {
            motionMessage = "Start IR and wait for valid temperatures before auto-alignment."; return
        }
        if let previous = beforePreview { settings = previous; beforePreview = nil }
        candidate = nil
        motion = MotionAlignmentSession(started: now, irRotation: irRotation)
        lastMotion = motion
    }

    func previewMotion() {
        lock.lock(); defer { lock.unlock() }
        guard let candidate else { return }
        if beforePreview == nil { beforePreview = settings }
        settings = candidate.alignment
    }

    func acceptMotion() {
        lock.lock()
        guard let candidate else { lock.unlock(); return }
        settings = candidate.alignment; beforePreview = nil; self.candidate = nil
        motionMessage = "Alignment accepted. Check edge agreement at the working distance."
        lock.unlock(); saveAlignment()
    }

    func cancelMotion() {
        lock.lock(); defer { lock.unlock() }
        if let previous = beforePreview { settings = previous }
        beforePreview = nil; candidate = nil; motion = nil
        lastMotion = nil
        motionMessage = "Motion alignment cancelled; previous alignment preserved."
    }

    /// A mounting change invalidates a fit, but must not turn RGB back to a
    /// previous preview orientation when the user is rotating IR only.
    func invalidateMotion() {
        lock.lock(); defer { lock.unlock() }
        beforePreview = nil; candidate = nil; motion = nil
        lastMotion = nil
        motionMessage = "Orientation changed. Run motion alignment again for this mounting."
    }

    /// Called on the IR queue only after valid temperatures are available.
    func observeMotion(temperatures: [Double], rotation: ImageRotation, arrival: TimeInterval) {
        lock.lock()
        lastIRArrival = arrival
        latestIR = (temperatures, rotation, arrival)
        guard let motion, !alignmentBusy, arrival - motion.lastTime >= 0.12,
              arrival - motion.started < MotionAlignmentSession.duration else { lock.unlock(); return }
        motion.lastTime = arrival
        guard let rgb = Self.nearest(samples, to: arrival, settings: settings) else {
            motion.streamIssue = "No RGB frame matched in time — check RGB Start, offset and tolerance"; lock.unlock(); return
        }
        motion.streamIssue = nil
        let alignment = settings
        alignmentBusy = true
        lock.unlock()
        // Vision must not hold the settings lock or stall thermal capture/UI.
        // Permit one job at a time; discard results if this session is replaced.
        alignmentQueue.async { [weak self] in
            guard let self else { return }
            let size = rotation.size(width: 256, height: 192)
            let inverse = ImageRotation(rawValue: (4 - rotation.rawValue) % 4)!
            let native = inverse.apply(temperatures, width: size.width, height: size.height)
            var ir = [Double](repeating: 0, count: 64 * 48)
            if native.count == 256 * 192 {
                for y in 0..<48 { for x in 0..<64 {
                    var sum = 0.0
                    for dy in 0..<4 { for dx in 0..<4 { sum += native[(y * 4 + dy) * 256 + x * 4 + dx] } }
                    ir[y * 64 + x] = sum / 16
                }}
            }
            let visible = Self.motionPixels(rgb.image)
            let hand = arrival - motion.started >= MotionAlignmentSession.backgroundSeconds
                ? RGBHandDetector.detect(rgb.image, degrees: alignment.degrees, mirrored: alignment.mirrored) : nil
            self.lock.lock(); defer { self.alignmentBusy = false; self.lock.unlock() }
            guard self.motion === motion, !motion.fitting, native.count == 256 * 192,
                  let visible else { return }
            motion.observe(ir: ir, rgb: visible, time: arrival, rotation: rotation, rgbTime: rgb.time, rgbHand: hand)
        }
    }

    static func motionPixels(_ image: CGImage) -> [Double]? {
        var bytes = [UInt8](repeating: 0, count: 64 * 48)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: 64, height: 48, bitsPerComponent: 8,
                                      bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            let scale = min(64 / Double(image.width), 48 / Double(image.height))
            let w = Double(image.width) * scale, h = Double(image.height) * scale
            ctx.draw(image, in: CGRect(x: (64 - w) / 2, y: (48 - h) / 2, width: w, height: h))
            return true
        }
        return drawn ? bytes.map(Double.init) : nil
    }

    static func devices() -> [AVCaptureDevice] {
        let thermalID = (try? ThermalCapture.findDevice())?.camera.uniqueID
        return AVCaptureDevice.DiscoverySession(deviceTypes: [.external, .builtInWideAngleCamera],
                                                mediaType: .video, position: .unspecified).devices.filter { camera in
            camera.uniqueID != thermalID && !camera.localizedName.lowercased().contains("t2s")
                && !UVCControl.Device.allCases.contains { ThermalCapture.matches(camera.modelID, $0) }
        }
    }

    var alignment: RGBAlignment {
        get { lock.lock(); defer { lock.unlock() }; return settings }
        set {
            guard newValue.isValid else { return }
            lock.lock(); defer { lock.unlock() }
            if newValue != settings {
                if motion != nil || candidate != nil {
                    motionMessage = "Settings changed. Run motion alignment again for this orientation."
                }
                motion = nil; candidate = nil
            }
            settings = newValue
        }
    }
    var status: String { lock.lock(); defer { lock.unlock() }; return cameraStatus }

    func select(_ deviceID: String) {
        stop()
        lock.lock()
        selectedID = deviceID
        settings = RGBAlignment()
        if let data = UserDefaults.standard.data(forKey: "rgbAlignment." + deviceID),
           let saved = try? JSONDecoder().decode(RGBAlignment.self, from: data), saved.isValid {
            settings = saved
            settings.mode = 0 // Never enable another camera automatically on launch.
        }
        lock.unlock()
    }

    func saveAlignment() {
        lock.lock()
        let id = selectedID, value = settings
        beforePreview = nil; candidate = nil; motion = nil
        lock.unlock()
        guard !id.isEmpty, let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: "rgbAlignment." + id)
    }

    func start() {
        lock.lock(); generation += 1; let token = generation, id = selectedID
        cameraStatus = "Opening RGB camera…"; samples.removeAll(); lock.unlock()
        let open: (Bool) -> Void = { [weak self] allowed in
            guard let self else { return }
            self.sessionQueue.async { [weak self] in self?.configure(id: id, token: token, allowed: allowed) }
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: open(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .video, completionHandler: open)
        default: open(false)
        }
    }

    private func configure(id: String, token: Int, allowed: Bool) {
        lock.lock(); let current = token == generation; lock.unlock()
        guard current else { return }
        session.stopRunning()
        session.beginConfiguration()
        for input in session.inputs { session.removeInput(input) }
        for output in session.outputs { session.removeOutput(output) }
        do {
            guard allowed else { throw NSError(domain: "RGB", code: 1, userInfo: [NSLocalizedDescriptionKey: "Camera permission denied. Enable camera access in macOS Settings."]) }
            guard let device = Self.devices().first(where: { $0.uniqueID == id }) else {
                throw NSError(domain: "RGB", code: 2, userInfo: [NSLocalizedDescriptionKey: "Select an available RGB camera."])
            }
            let input = try AVCaptureDeviceInput(device: device)
            let output = AVCaptureVideoDataOutput()
            guard session.canAddInput(input), session.canAddOutput(output) else {
                throw NSError(domain: "RGB", code: 3, userInfo: [NSLocalizedDescriptionKey: "Cannot open this RGB camera."])
            }
            session.addInput(input)
            if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
            output.alwaysDiscardsLateVideoFrames = true
            let receiver = RGBReceiver { [weak self] buffer in self?.receive(buffer, token: token) }
            self.receiver = receiver
            output.setSampleBufferDelegate(receiver, queue: framesQueue)
            session.addOutput(output)
            if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
            session.commitConfiguration()
            session.startRunning()
            lock.lock(); if token == generation { cameraStatus = "RGB running · " + device.localizedName }; lock.unlock()
        } catch {
            session.commitConfiguration()
            lock.lock(); if token == generation { cameraStatus = error.localizedDescription }; lock.unlock()
        }
    }

    private func receive(_ buffer: CMSampleBuffer, token: Int) {
        let arrival = ProcessInfo.processInfo.systemUptime
        guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        let image = CIImage(cvPixelBuffer: pixels)
        guard let rgb = ci.createCGImage(image, from: image.extent) else { return }
        lock.lock(); defer { lock.unlock() }
        guard token == generation else { return }
        samples.append(Sample(image: rgb, time: arrival))
        if samples.count > 16 { samples.removeFirst(samples.count - 16) }
    }

    static func nearest(_ samples: [Sample], to time: TimeInterval, settings: RGBAlignment) -> Sample? {
        guard time.isFinite, settings.isValid else { return nil }
        let target = time - settings.timeOffsetMS / 1000
        guard let sample = samples.min(by: { abs($0.time - target) < abs($1.time - target) }),
              abs(sample.time - target) <= settings.toleranceMS / 1000,
              abs(time - sample.time) <= 0.65 else { return nil }
        return sample
    }

    func planeSnapshot() throws -> PlaneSnapshot {
        lock.lock()
        guard let ir = latestIR, ProcessInfo.processInfo.systemUptime - ir.arrival < 0.65,
              let rgb = Self.nearest(samples, to: ir.arrival, settings: settings) else {
            lock.unlock()
            throw PlaneFitter.Failure.message("Start IR and RGB, wait for live images, then Freeze pair. Check timing if no pair is available.")
        }
        let base = settings, token = generation, device = selectedID
        lock.unlock()
        let size = ir.rotation.size(width: 256, height: 192)
        guard let thermal = PlaneImages.thermal(ir.values, width: size.width, height: size.height),
              let display = MotionAlignment.orientedPreview(rgb.image, degrees: base.degrees, mirrored: base.mirrored) else {
            throw PlaneFitter.Failure.message("Cannot prepare the frozen images.")
        }
        return PlaneSnapshot(rgb: rgb.image, rgbDisplay: display, thermal: thermal, rotation: ir.rotation,
            rgbAngle: base.degrees, rgbMirror: base.mirrored, generation: token, deviceID: device,
            arrivalDeltaMS: (rgb.time + base.timeOffsetMS / 1000 - ir.arrival) * 1000)
    }

    func clearIRSnapshot() {
        lock.lock(); latestIR = nil; lastIRArrival = -Double.infinity; lock.unlock()
    }

    func applyPlane(_ plane: PlaneCalibration, snapshot: PlaneSnapshot, preserveDisplay: Bool = false) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard plane.isValid, snapshot.generation == generation, snapshot.deviceID == selectedID else { return false }
        motion = nil; candidate = nil; beforePreview = nil
        settings.plane = plane
        if !preserveDisplay { settings.mode = 2; settings.alpha = 0.5 }
        motionMessage = "Plane profile active: \(plane.name). Alignment applies at the calibrated surface height."
        return true
    }

    func restorePlanePreview(_ previous: RGBAlignment, applied: RGBAlignment, snapshot: PlaneSnapshot) {
        lock.lock(); defer { lock.unlock() }
        guard snapshot.generation == generation, snapshot.deviceID == selectedID, settings.plane == applied.plane,
              settings.x == applied.x, settings.y == applied.y, settings.zoom == applied.zoom,
              settings.degrees == applied.degrees, settings.mirrored == applied.mirrored else { return }
        var restored = previous
        if settings.alpha != applied.alpha { restored.alpha = settings.alpha }
        if settings.mode != applied.mode { restored.mode = settings.mode }
        restored.timeOffsetMS = settings.timeOffsetMS; restored.toleranceMS = settings.toleranceMS
        settings = restored
    }

    func pair(at arrival: TimeInterval, rotation: ImageRotation = .none) -> Pair {
        lock.lock(); defer { lock.unlock() }
        guard settings.mode != 0 else { return Pair(image: nil, alignment: settings, note: "") }
        guard let sample = Self.nearest(samples, to: arrival, settings: settings) else {
            return Pair(image: nil, alignment: settings, note: "RGB unavailable / not matched — thermal view")
        }
        var matched = settings
        if let plane = settings.plane {
            guard abs(Double(sample.image.width) / Double(sample.image.height) - plane.rgbAspect) < 0.01 else {
                return Pair(image: nil, alignment: settings, note: "RGB format changed — recalibrate plane")
            }
            matched.plane = plane.oriented(to: rotation)
            return Pair(image: sample.image, alignment: matched, note: "PLANE BETA · \(plane.name) · calibrated surface height")
        }
        return Pair(image: sample.image, alignment: matched,
                    note: String(format: "IR + RGB BETA · arrival Δt %+.0f ms", (sample.time + settings.timeOffsetMS / 1000 - arrival) * 1000))
    }

    func stop() {
        cancelMotion()
        lock.lock(); generation += 1; samples.removeAll(); latestIR = nil; cameraStatus = "RGB stopped"; lock.unlock()
        sessionQueue.async { [weak self] in self?.session.stopRunning() }
    }
}

private final class RGBReceiver: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let callback: (CMSampleBuffer) -> Void
    init(_ callback: @escaping (CMSampleBuffer) -> Void) { self.callback = callback }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        callback(sampleBuffer)
    }
}
