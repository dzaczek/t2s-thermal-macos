import Cocoa

enum RGBChecks {
    static func run() throws {
        checkDetectorPreviewRotations()
        checkFitDiagnosticsAndCoverage()
        try checkRGBHandLandmarks()
        checkThermalBackgroundGhosts()
        checkAnchoredRGBZoom()
        try checkAutomaticForegroundAlignment()
        for scale in [0.15, 0.65, 1.35, 7.5] {
            let angle = 0.37 * Double.pi / 180
            let pairs = (0..<48).map { i -> MotionAlignment.Observation in
                let phase = Double(i) * 0.25
                let x = 35 * cos(phase), y = 25 * sin(phase)
                return .init(rgb: CGPoint(x: 128 + x, y: 96 + y),
                             thermal: CGPoint(x: 128 + 0.25 + scale * (cos(angle) * x - sin(angle) * y),
                                              y: 96 - 0.5 + scale * (sin(angle) * x + cos(angle) * y)))
            }
            let fit = MotionAlignment.fit(pairs, base: RGBAlignment())!.alignment
            precondition(abs(fit.zoom - scale) < 0.000001 && abs(fit.degrees - 0.37) < 0.000001,
                         "Fine angle and different field-of-view scales must survive motion fitting")
        }
        for scale in [0.1, 0.25, 1.0, 5.0, 10.0] {
            var settings = RGBAlignment(); settings.zoom = scale
            precondition(settings.isValid)
        }
        for scale in [0.0, 0.099, 10.001, Double.nan, Double.infinity] {
            var settings = RGBAlignment(); settings.zoom = scale
            precondition(!settings.isValid)
        }
        for mirrored in [false, true] {
            let angle = 0.23, scale = 1.16, tx = 14.0, ty = -8.0
            let pairs: [MotionAlignment.Observation] = (0..<64).map { i in
                let t = Double(i) * 0.19
                let rgb = CGPoint(x: 128 + 60 * cos(t), y: 96 + 42 * sin(t))
                let x = (mirrored ? 256 - rgb.x : rgb.x) - 128, y = rgb.y - 96
                var thermal = CGPoint(x: 128 + scale * (cos(angle) * x - sin(angle) * y) + tx,
                                      y: 96 + scale * (sin(angle) * x + cos(angle) * y) + ty)
                if i % 11 == 3 { thermal = CGPoint(x: Double(i * 23 % 250), y: Double(i * 31 % 180)) }
                return .init(rgb: rgb, thermal: thermal)
            }
            let result = MotionAlignment.fit(pairs, base: RGBAlignment())
            precondition(result != nil, "Good cross-camera motion rejected")
            let s = result!.alignment
            precondition(abs(s.x - tx) < 0.01 && abs(s.y - ty) < 0.01)
            precondition(abs(s.zoom - scale) < 0.001 && abs(s.degrees - angle * 180 / .pi) < 0.01)
            precondition(s.mirrored == mirrored)
            for rotation in ImageRotation.allCases {
                let rotatedPairs = pairs.map {
                    MotionAlignment.Observation(rgb: $0.rgb,
                        thermal: MotionAlignment.orientedThermalPoint($0.thermal, rotation: rotation))
                }
                let fitted = MotionAlignment.fit(rotatedPairs, base: RGBAlignment())!.alignment
                let shift = MotionAlignment.orientedThermalPoint(CGPoint(x: 128 + tx, y: 96 + ty), rotation: rotation)
                let expectedAngle = angle + Double(rotation.rawValue) * .pi / 2
                let fittedAngle = fitted.degrees * .pi / 180
                precondition(abs(fitted.x - (shift.x - 128)) < 0.01 && abs(fitted.y - (shift.y - 96)) < 0.01)
                precondition(abs(sin(fittedAngle) - sin(expectedAngle)) < 0.001
                             && abs(cos(fittedAngle) - cos(expectedAngle)) < 0.001)
                precondition(fitted.mirrored == mirrored && abs(fitted.zoom - scale) < 0.001,
                             "Motion alignment must target displayed IR orientation")
            }
        }
        let stationary = (0..<30).map { _ in MotionAlignment.Observation(rgb: .init(x: 100, y: 100), thermal: .init(x: 90, y: 80)) }
        precondition(MotionAlignment.fit(stationary, base: RGBAlignment()) == nil)
        let line = (0..<30).map { i in MotionAlignment.Observation(rgb: .init(x: 40 + i * 4, y: 50), thermal: .init(x: 50 + i * 4, y: 70)) }
        precondition(MotionAlignment.fit(line, base: RGBAlignment()) == nil)
        let wrong = (0..<60).map { (i: Int) -> MotionAlignment.Observation in
            let rgb = CGPoint(x: i * 29 % 250, y: i * 13 % 180)
            let thermal = CGPoint(x: i * i * 17 % 250, y: i * i * 11 % 180)
            return MotionAlignment.Observation(rgb: rgb, thermal: thermal)
        }
        precondition(MotionAlignment.fit(wrong, base: RGBAlignment()) == nil)
        let flat = [Double](repeating: 0, count: 64 * 48)
        precondition(MotionAlignment.motionCentre(current: flat, previous: flat, threshold: 0.5) == nil)
        precondition(MotionAlignment.motionCentre(current: flat.map { $0 + 20 }, previous: flat, threshold: 0.5) == nil)
        var moving = flat
        for y in 18..<26 { for x in 24..<34 { moving[y * 64 + x] = 10 } }
        let centre = MotionAlignment.motionCentre(current: moving, previous: flat, threshold: 0.5)!
        precondition(abs(centre.x - 116) < 1 && abs(centre.y - 88) < 1)

        let context = CGContext(data: nil, width: 256, height: 192, bitsPerComponent: 8,
                                bytesPerRow: 1024, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.green.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 256, height: 192))
        let green = context.makeImage()!
        let samples = [VisibleCamera.Sample(image: green, time: 10), VisibleCamera.Sample(image: green, time: 10.04)]
        var settings = RGBAlignment()
        precondition(VisibleCamera.nearest(samples, to: 10.03, settings: settings)?.time == 10.04)
        precondition(VisibleCamera.nearest(samples, to: 11, settings: settings) == nil)
        settings.timeOffsetMS = 100
        precondition(VisibleCamera.nearest(samples, to: 10.14, settings: settings)?.time == 10.04)

        let temps = [Double](repeating: 25, count: 256 * 192)
        var frame = ThermalRenderer.Frame(temperatures: temps, normalized: [UInt8](repeating: 100, count: temps.count),
                                           extremes: ThermalProcessor.extremes(temps), centerTemp: 25,
                                           palette: .whiteHot, calibrationNote: "RGB TEST FIXTURE", scaleMin: 20, scaleMax: 30)
        frame.showsMax = false; frame.showsMin = false; frame.showsCentre = false
        let thermalOnly = ThermalRenderer.render(frame)!
        frame.rgbImage = green; frame.rgbAlignment.mode = 1
        let rgbOnly = ThermalRenderer.render(frame)!
        precondition(thermalOnly.dataProvider!.data! as Data != rgbOnly.dataProvider!.data! as Data)
        frame.rgbImage = nil
        let fallback = ThermalRenderer.render(frame)!
        precondition(thermalOnly.dataProvider!.data! as Data == fallback.dataProvider!.data! as Data,
                     "Missing RGB must preserve the thermal view")

        // Four different quadrants expose accidental coupling of RGB to IR
        // rotation; compare interior samples in displayed IR-pixel units.
        for (i, color) in [NSColor.red, .green, .blue, .yellow].enumerated() {
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: (i % 2) * 128, y: (i / 2) * 96, width: 128, height: 96))
        }
        var mountingFrame = frame
        mountingFrame.rgbImage = context.makeImage()!
        func quadrantSamples(_ frame: ThermalRenderer.Frame) -> Data {
            let image = ThermalRenderer.render(frame)!
            let data = ThermalRenderer.bgraBytes(from: image)!
            let place = ThermalRenderer.layout(imgW: frame.imageWidth, imgH: frame.imageHeight)
            var values = Data()
            for dy in [-24.0, 24.0] { for dx in [-24.0, 24.0] {
                let x = Int(place.rect.midX + dx * place.pixel)
                let y = Int(place.rect.midY + dy * place.pixel)
                let offset = (y * image.width + x) * 4
                values.append(data[offset..<(offset + 4)])
            }}
            return values
        }
        var rgbOrientations = Set<Data>()
        for degrees in [0.0, 90.0, 180.0, -90.0] {
            mountingFrame.rgbAlignment.degrees = degrees
            mountingFrame.imageWidth = 256; mountingFrame.imageHeight = 192
            let expected = quadrantSamples(mountingFrame)
            rgbOrientations.insert(expected)
            for irRotation in ImageRotation.allCases {
                let size = irRotation.size(width: 256, height: 192)
                mountingFrame.imageWidth = size.width; mountingFrame.imageHeight = size.height
                mountingFrame.temperatures = irRotation.apply(temps, width: 256, height: 192)
                precondition(quadrantSamples(mountingFrame) == expected,
                             "Changing IR mounting orientation must not rotate RGB")
            }
        }
        precondition(rgbOrientations.count == 4, "RGB quarter-turn controls must change RGB orientation")
        frame.rgbImage = green
        frame.histories = ["Sp1": [22, 23, 24, 25, 24, 25, 26]]
        let spot = Measurement(id: 1, kind: .spot, x: 90, y: 80, w: 3, h: 3)
        frame.measurements = [(spot, MeasurementEngine.evaluate(spot, temps: temps, width: 256, height: 192))]
        let withPlot = ThermalRenderer.render(frame)!
        precondition(rgbOnly.dataProvider!.data! as Data != withPlot.dataProvider!.data! as Data,
                     "RGB composition lost measurement overlays")

        let camera = VisibleCamera()
        var irRotation = ImageRotation.none
        let panel = RGBAlignmentPanel(camera: camera, irRotation: { irRotation }, setIRRotation: { irRotation = $0 })
        let controls = WorkspaceChecks.descendants(panel.window!.contentView!)
        let irControl = controls.compactMap { $0 as? NSSegmentedControl }.first { $0.segmentCount == 4 }!
        let right = controls.compactMap { $0 as? NSButton }.first { $0.title == "↻ 90°" }!
        let left = controls.compactMap { $0 as? NSButton }.first { $0.title == "↺ 90°" }!
        let reset = controls.compactMap { $0 as? NSButton }.first { $0.title == "Reset angle" }!
        var alignment = camera.alignment
        alignment.x = 12; alignment.y = -8; alignment.zoom = 1.25; alignment.degrees = 15
        camera.alignment = alignment
        for rotation in ImageRotation.allCases {
            irControl.selectedSegment = rotation.rawValue
            NSApp.sendAction(irControl.action!, to: irControl.target, from: irControl)
            precondition(irRotation == rotation && camera.alignment == alignment,
                         "IR orientation control must leave RGB settings unchanged")
        }
        for expected in [105.0, -165.0, -75.0, 15.0] {
            right.performClick(nil)
            precondition(camera.alignment.degrees == expected && irRotation == .left)
        }
        left.performClick(nil)
        precondition(camera.alignment.degrees == -75 && irRotation == .left)
        reset.performClick(nil)
        precondition(camera.alignment.degrees == 0 && irRotation == .left)
        precondition(camera.alignment.x == 12 && camera.alignment.y == -8 && camera.alignment.zoom == 1.25)

        func click(_ title: String) {
            controls.compactMap { $0 as? NSButton }.first { $0.title == title }!.performClick(nil)
        }
        alignment.degrees = 0.037; alignment.zoom = 0.73456
        camera.alignment = alignment
        click("+0.05°")
        precondition(abs(camera.alignment.degrees - 0.087) < 1e-10)
        click("−0.05°")
        click("Scale +0.1%")
        precondition(abs(camera.alignment.zoom - 0.73556) < 1e-10)
        click("Scale −0.1%")
        click("X +0.25"); click("Y −0.25")
        precondition(abs(camera.alignment.x - 12.25) < 1e-10 && abs(camera.alignment.y + 8.25) < 1e-10)
        click("X −0.25"); click("Y +0.25")
        let opacity = controls.compactMap { $0 as? NSSlider }.first!
        opacity.doubleValue = 0.7
        NSApp.sendAction(opacity.action!, to: opacity.target, from: opacity)
        precondition(abs(camera.alignment.degrees - 0.037) < 1e-10
                     && abs(camera.alignment.zoom - 0.73456) < 1e-10,
                     "Changing opacity must not round away fine angle or scale corrections")
        precondition(abs(camera.alignment.x - 12) < 1e-10 && abs(camera.alignment.y + 8) < 1e-10 && irRotation == .left)
        click("← 1 px"); click("↓ 1 px")
        precondition(abs(camera.alignment.x - 11) < 1e-10 && abs(camera.alignment.y + 7) < 1e-10)
        click("→ 1 px"); click("↑ 1 px")
        let zoomField = controls.compactMap { $0 as? NSTextField }.first { $0.accessibilityLabel() == "RGB scale %" }!
        let beforeTypedScale = camera.alignment
        zoomField.stringValue = "80"
        NSApp.sendAction(zoomField.action!, to: zoomField.target, from: zoomField)
        precondition(abs(camera.alignment.x - beforeTypedScale.x * 0.8 / beforeTypedScale.zoom) < 1e-9)
        let afterTypedScale = camera.alignment
        opacity.doubleValue = 0.6
        NSApp.sendAction(opacity.action!, to: opacity.target, from: opacity)
        precondition(abs(camera.alignment.x - afterTypedScale.x) < 1e-9
                     && abs(camera.alignment.y - afterTypedScale.y) < 1e-9,
                     "Changing opacity must preserve the X/Y compensation made by typed scale")
        click("Keep IR view centre fixed when scaling RGB")
        click("Scale +0.1%")
        precondition(camera.alignment.x == afterTypedScale.x && camera.alignment.y == afterTypedScale.y,
                     "Unchecking centre lock must retain the original RGB-centred zoom behaviour")
        click("Keep IR view centre fixed when scaling RGB")
        var limit = camera.alignment; limit.zoom = 0.1; camera.alignment = limit
        click("Scale −0.1%")
        precondition(camera.alignment.zoom == 0.1)
        limit.zoom = 10; camera.alignment = limit
        click("Scale +0.1%")
        precondition(camera.alignment.zoom == 10)
        camera.alignment = alignment
        click("+0.05°") // Restore normal values for the panel preview.
        let savedAlignment = try JSONDecoder().decode(RGBAlignment.self, from: JSONEncoder().encode(camera.alignment))
        precondition(savedAlignment == camera.alignment)
        panel.window?.appearance = NSAppearance(named: .aqua)
        panel.window?.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let view = panel.window!.contentView!
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "/tmp/t2s-rgb-alignment-panel.png"))
        let tabs = controls.compactMap { $0 as? NSSegmentedControl }.first { $0.segmentCount == 5 }!
        let save = controls.compactMap { $0 as? NSButton }.first { $0.title == "Save for this camera" }!
        for index in 0..<tabs.segmentCount {
            tabs.selectedSegment = index
            NSApp.sendAction(tabs.action!, to: tabs.target, from: tabs)
            view.layoutSubtreeIfNeeded()
            let frame = save.convert(save.bounds, to: view)
            precondition(!save.isHiddenOrHasHiddenAncestor && frame.width > 0)
            if index == 0 { precondition(view.bounds.intersects(frame), "Save must be visible on Setup") }
            let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: image)
            try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "/tmp/t2s-rgb-page-\(index).png"))
        }
        let precise = camera.alignment
        click("Blend 50%")
        precondition(camera.alignment.zoom == precise.zoom && camera.alignment.degrees == precise.degrees
                     && camera.alignment.x == precise.x && camera.alignment.y == precise.y)
        precondition(camera.alignment.mode == 2 && camera.alignment.alpha == 0.5)
        panel.close()
        print("PASS: sub-degree angle, 10–1000% RGB scale, subpixel nudges, fine-value precision and different-scale motion fits.")
        print("PASS: independent IR/RGB orientation controls, all 16 rendering combinations, rotated motion fitting and alignment persistence.")
        print("PASS: RGB arrival pairing/staleness, thermal fallback/overlays, motion fit with outliers/mirroring, rejection of stationary/collinear/unrelated motion.")
    }
    private static func checkAutomaticForegroundAlignment() throws {
        let backgroundIR = [Double](repeating: 20, count: 64 * 48)
        let backgroundRGB = [Double](repeating: 40, count: 64 * 48)
        var handWithArm = backgroundRGB
        for y in 14..<28 { for x in 23..<37 { handWithArm[y * 64 + x] = 160 } }
        for y in 28..<48 { for x in 27..<33 { handWithArm[y * 64 + x] = 160 } }
        let palm = MotionAlignment.foregroundCentre(current: handWithArm, background: backgroundRGB, threshold: 12)
        precondition(palm != nil, "A forearm leaving the frame must not make the hand undetectable")
        precondition(abs(palm!.x - 120) < 8 && abs(palm!.y - 84) < 12,
                     "Track the palm rather than the whole forearm centroid")
        let detected = MotionAlignment.detectForeground(current: handWithArm, background: backgroundRGB, threshold: 12)
        precondition(detected.reason == "Palm core found")
        precondition(MotionAlignment.detectionPreview(values: handWithArm, detection: detected)?.width == 64)
        let absent = MotionAlignment.detectForeground(current: backgroundRGB, background: backgroundRGB, threshold: 12)
        precondition(absent.point == nil && absent.reason.contains("No contrast"))
        var clipped = backgroundRGB
        for y in 14..<28 { for x in 0..<8 { clipped[y * 64 + x] = 160 } }
        let clippedDetection = MotionAlignment.detectForeground(current: clipped, background: backgroundRGB, threshold: 12)
        precondition(clippedDetection.point == nil && clippedDetection.reason.contains("clipped"))
        precondition(MotionAlignment.foregroundCentre(current: backgroundRGB.map { $0 + 50 },
                                                       background: backgroundRGB, threshold: 12) == nil)
        var ambiguous = backgroundRGB
        for y in 10..<17 { for x in 10..<17 { ambiguous[y * 64 + x] = 160; ambiguous[y * 64 + x + 30] = 160 } }
        precondition(MotionAlignment.foregroundCentre(current: ambiguous, background: backgroundRGB, threshold: 12) == nil)

        func hand(_ x: Double, _ y: Double) -> Bool {
            // Palm, fingers and an attached forearm leaving the frame,
            // sampled independently by each sensor.
            if pow(x / 13, 2) + pow(y / 15, 2) <= 1 { return true }
            if y > 8 && abs(x) < 5 { return true }
            return (-24 ... -8).contains(y) && [-8.0, 0.0, 8.0].contains { abs(x - $0) < 3 }
        }
        let angle = 0.19, zoom = 0.82, tx = 13.0, ty = -9.0
        for mirrored in [false, true] {
            for rotation in ImageRotation.allCases {
                let session = MotionAlignmentSession(started: 0)
                var lastRGB: CGImage?
                var lastIR = backgroundIR
                for i in 0..<8 {
                    session.observe(ir: backgroundIR, rgb: backgroundRGB, time: Double(i) * 0.2, rotation: rotation)
                }
                for i in 0..<64 {
                    let phase = Double(i) * 0.16
                    let cx = 128 + 44 * cos(phase), cy = 96 + 32 * sin(phase)
                    var ir = backgroundIR, rgb = backgroundRGB
                    for y in 0..<48 { for x in 0..<64 {
                        let px = Double(x) * 4 + 2, py = Double(y) * 4 + 2
                        if hand(px - cx, py - cy) { rgb[y * 64 + x] = 160 }
                        let u = (px - 128 - tx) / zoom, v = (py - 96 - ty) / zoom
                        var sourceX = cos(angle) * u + sin(angle) * v
                        let sourceY = -sin(angle) * u + cos(angle) * v
                        if mirrored { sourceX = -sourceX }
                        if hand(sourceX + 128 - cx, sourceY + 96 - cy) { ir[y * 64 + x] = 32 }
                    }}
                    let provider = CGDataProvider(data: Data(rgb.map { UInt8($0) }) as CFData)!
                    let image = CGImage(width: 64, height: 48, bitsPerComponent: 8, bitsPerPixel: 8,
                                        bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(),
                                        bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: false,
                                        intent: .defaultIntent)!
                    let sampledRGB = VisibleCamera.motionPixels(image)!
                    lastRGB = image; lastIR = ir
                    session.observe(ir: ir, rgb: sampledRGB, time: 2 + Double(i) * 0.2, rotation: rotation)
                }
                precondition(session.observations.count >= 40, "Foreground detector lost the synthetic hand")
                let fit = MotionAlignment.fit(session.observations, base: RGBAlignment())!.alignment
                let shift = MotionAlignment.orientedThermalPoint(CGPoint(x: 128 + tx, y: 96 + ty), rotation: rotation)
                let expectedAngle = angle + Double(rotation.rawValue) * .pi / 2
                precondition(abs(fit.x - (shift.x - 128)) < 3 && abs(fit.y - (shift.y - 96)) < 3)
                precondition(abs(fit.zoom - zoom) < 0.03 && fit.mirrored == mirrored)
                precondition(abs(sin(fit.degrees * .pi / 180) - sin(expectedAngle)) < 0.05
                             && abs(cos(fit.degrees * .pi / 180) - cos(expectedAngle)) < 0.05,
                             "Raster RGB → foreground → fit must preserve render coordinates")

                // Validate the fitted transform through the actual export
                // renderer, rather than only comparing fitted coefficients.
                var native = [Double](repeating: 20, count: 256 * 192)
                for y in 0..<192 { for x in 0..<256 {
                    native[y * 256 + x] = lastIR[(y / 4) * 64 + x / 4]
                }}
                let temperatures = rotation.apply(native, width: 256, height: 192)
                let size = rotation.size(width: 256, height: 192)
                var frame = ThermalRenderer.Frame(temperatures: temperatures,
                    normalized: temperatures.map { $0 > 25 ? 255 : 0 },
                    imageWidth: size.width, imageHeight: size.height,
                    extremes: ThermalProcessor.extremes(temperatures), centerTemp: 20,
                    palette: .whiteHot, calibrationNote: "", scaleMin: 20, scaleMax: 32)
                frame.showsMax = false; frame.showsMin = false; frame.showsCentre = false
                let thermalBytes = ThermalRenderer.bgraBytes(from: ThermalRenderer.render(frame)!)!
                frame.rgbImage = lastRGB; frame.rgbAlignment = fit; frame.rgbAlignment.mode = 1
                let visibleBytes = ThermalRenderer.bgraBytes(from: ThermalRenderer.render(frame)!)!
                var intersection = 0, union = 0
                for y in stride(from: 100, to: ThermalRenderer.outputHeight - 100, by: 8) {
                    for x in stride(from: 0, to: ThermalRenderer.imageAreaWidth, by: 8) {
                        let index = (y * ThermalRenderer.outputWidth + x) * 4
                        let a = thermalBytes[index] > 200, b = visibleBytes[index] > 100
                        if a || b { union += 1 }
                        if a && b { intersection += 1 }
                    }
                }
                precondition(union > 0 && Double(intersection) / Double(union) > 0.55,
                             "Fitted RGB must overlap the rotated thermal hand in the rendered image (IR \(rotation), mirror \(mirrored))")
            }
        }
        var held = backgroundRGB
        for y in 18..<26 { for x in 24..<34 { held[y * 64 + x] = 160 } }
        precondition(MotionAlignment.foregroundCentre(current: held, background: backgroundRGB, threshold: 12) != nil,
                     "A hand held still after moving must remain detected against the background")
        precondition(MotionAlignment.motionCentre(current: held, previous: held, threshold: 12) == nil,
                     "Fixture must expose the old adjacent-frame detector's blind spot")
        print("PASS: background capture, RGB raster sampling, hand-shaped foreground segmentation and automatic scale/rotation/translation across both mirror states and all IR rotations.")
        print("PASS: forearm crossing the frame edge, palm-core location, clipped-palm rejection and explicit detector diagnostics.")
        print("PASS: foreground detection → fit → actual rendered overlap for all IR rotations and RGB mirror states.")
    }

    private static func checkAnchoredRGBZoom() {
        // The camera optical centres do not coincide. A feature away from the
        // RGB sensor centre is aligned to IR centre; scaling must retain it.
        for mirrored in [false, true] { for rotation in ImageRotation.allCases {
            let settings = RGBAlignment(x: -27, y: 13, zoom: 1.7, degrees: 37, mirrored: mirrored, mode: 1)
            let changed = settings.scaled(to: 2.2)!
            let a = settings.degrees * .pi / 180
            let px = -(cos(a) * settings.x + sin(a) * settings.y) / settings.zoom * (mirrored ? -1 : 1)
            let py = -(-sin(a) * settings.x + cos(a) * settings.y) / settings.zoom
            let image = CGContext(data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 2560,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            image.setFillColor(CGColor(gray: 0, alpha: 1)); image.fill(CGRect(x: 0, y: 0, width: 640, height: 360))
            image.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
            image.fillEllipse(in: CGRect(x: 320 + px / 0.4 - 5, y: 180 - py / 0.4 - 5, width: 10, height: 10))
            let size = rotation.size(width: 256, height: 192)
            let place = ThermalRenderer.layout(imgW: size.width, imgH: size.height)
            let temps = [Double](repeating: 25, count: 256 * 192)
            var frame = ThermalRenderer.Frame(temperatures: temps, normalized: [UInt8](repeating: 0, count: temps.count),
                imageWidth: size.width, imageHeight: size.height, extremes: ThermalProcessor.extremes(temps),
                centerTemp: 25, palette: .whiteHot, calibrationNote: "", scaleMin: 20, scaleMax: 30)
            frame.showsMax = false; frame.showsMin = false; frame.showsCentre = false
            frame.rgbImage = image.makeImage()
            for alignment in [settings, changed] {
                frame.rgbAlignment = alignment
                let bytes = ThermalRenderer.bgraBytes(from: ThermalRenderer.render(frame)!)!
                let cx = place.rect.midX, cy = Double(ThermalRenderer.outputHeight) - place.rect.midY
                var weight = 0.0, sx = 0.0, sy = 0.0
                for y in (Int(cy) - 40)..<(Int(cy) + 40) { for x in (Int(cx) - 40)..<(Int(cx) + 40) {
                    let i = (y * ThermalRenderer.outputWidth + x) * 4
                    let green = max(0, Double(bytes[i + 1]) - max(Double(bytes[i]), Double(bytes[i + 2])))
                    weight += green; sx += (Double(x) + 0.5) * green; sy += (Double(y) + 0.5) * green
                }}
                precondition(weight > 0 && abs(sx / weight - cx) < 0.6 && abs(sy / weight - cy) < 0.6,
                             "Rendered off-axis RGB feature must stay at IR centre across zoom, mirror and IR mounting")
            }
        }}
        let extreme = RGBAlignment(x: 250, y: 0)
        precondition(extreme.scaled(to: 2) == nil, "Do not silently clamp translation and move the anchor")
        print("PASS: zoom with displaced camera centres through the actual renderer, including 16:9 RGB, all IR rotations and RGB mirroring.")
    }

    private static func checkThermalBackgroundGhosts() {
        let empty = [Double](repeating: 20, count: 64 * 48)
        func hand(_ cx: Double, _ cy: Double, warmth: Double = 32) -> [Double] {
            var values = empty
            for y in 0..<48 { for x in 0..<64 {
                let dx = Double(x) + 0.5 - cx, dy = Double(y) + 0.5 - cy
                let palm = pow(dx / 7, 2) + pow(dy / 8, 2) <= 1
                let arm = abs(dx) < 2.5 && dy > 5
                let fingers = (-14 ... -5).contains(dy) && [-5.0, 0, 5].contains { abs(dx - $0) < 1.5 }
                if palm || arm || fingers { values[y * 64 + x] = warmth }
            }}
            return values
        }
        let current = hand(32, 24)
        let clean = MotionAlignment.detectThermalHand(current: current, background: empty)
        precondition(clean.point != nil)
        // Cover disjoint and overlapping reference hands, partial reference
        // exposure, and uniform sensor drift. The *current* contour must stay
        // complete: signed subtraction alone would leave holes in the overlap.
        for oldX in [16.0, 22, 28, 38, 44] {
            for warmth in [26.0, 32.0] {
                let reference = hand(oldX, 24, warmth: warmth)
                let detected = MotionAlignment.detectThermalHand(current: current.map { $0 + 1.5 }, background: reference)
                precondition(detected.point == clean.point && detected.mask == clean.mask,
                             "A hand in the reference must not create a ghost or cut a hole in the present palm")
            }
        }
        let ghost = MotionAlignment.detectThermalHand(current: empty, background: current)
        precondition(ghost.point == nil && !ghost.mask.contains(true), "A departed warm hand is not a current target")
        let stale = MotionAlignment.detectThermalHand(current: current, background: current)
        precondition(stale.point == nil && stale.reason.contains("background"), "An unchanged warm object cannot seed calibration")
        var reference = empty, withHeater = current
        for y in 5..<14 { for x in 3..<13 { reference[y * 64 + x] = 40; withHeater[y * 64 + x] = 40 } }
        let heater = MotionAlignment.detectThermalHand(current: withHeater, background: reference)
        precondition(heater.point == clean.point && heater.mask == clean.mask, "Ignore a stationary warm object")
        let legacy = MotionAlignment.detectForeground(current: current, background: hand(22, 24), threshold: 0.8)
        precondition(legacy.point != clean.point, "Regression fixture must reproduce the old double-contour error")

        for rotation in ImageRotation.allCases {
            let session = MotionAlignmentSession(started: 0, irRotation: rotation)
            let contaminated = hand(24, 24)
            for i in 0..<8 { session.observe(ir: contaminated, rgb: empty, time: Double(i) * 0.2, rotation: rotation) }
            for i in 0..<64 {
                let t = Double(i) * 0.18
                let ir = hand(32 + 10 * cos(t), 24 + 6 * sin(t))
                let expected = MotionAlignment.detectThermalHand(current: ir, background: empty)
                session.observe(ir: ir, rgb: empty, time: 2.1 + Double(i) * 0.2, rotation: rotation,
                                rgbHand: .init(point: expected.point, reason: "Known palm fixture"))
            }
            precondition(session.observations.count >= 40)
            let fit = MotionAlignment.fit(session.observations, base: RGBAlignment())!
            precondition(fit.error < 1e-6 && abs(fit.alignment.zoom - 1) < 1e-6)
            precondition(abs(fit.alignment.x) < 1e-6 && abs(fit.alignment.y) < 1e-6)
            precondition(abs(cos(fit.alignment.degrees * .pi / 180) - cos(Double(rotation.rawValue) * .pi / 2)) < 1e-6)
        }
        print("PASS: cold reference ghosts, overlapping palm recovery, partial reference exposure, sensor drift, static heaters, and contaminated-background calibration at all IR rotations.")
    }

    private static func checkRGBHandLandmarks() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("UnstableRGBHand.csv")
        let rows = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").dropFirst()
        let recorded = rows.map { row -> MotionAlignment.Observation in
            let v = row.split(separator: ",").map { Double($0)! }
            return .init(rgb: .init(x: v[2], y: v[3]), thermal: .init(x: v[4], y: v[5]), time: v[0], rgbTime: v[1])
        }
        precondition(recorded.count == 80 && MotionAlignment.fit(recorded, base: RGBAlignment()) == nil)
        // Move the same trajectory past the coverage guard without changing
        // its geometry: inconsistent detections must still fail the robust fit.
        let enlarged = recorded.map { MotionAlignment.Observation(
            rgb: .init(x: 128 + ($0.rgb.x - 128) * 1.25, y: 96 + ($0.rgb.y - 96) * 1.25), thermal: $0.thermal) }
        let diagnosis = MotionAlignment.assess(enlarged, base: RGBAlignment())
        precondition(diagnosis.result == nil && diagnosis.failure != .insufficientMotion,
                     "Reducing the coverage threshold cannot rescue the recorded mismatched palm points")

        // Independent forward geometry: native top-left landmarks → rotated
        // image → Vision's lower-left normalized coordinates → production map.
        let joints = [CGPoint(x: 0.53, y: 0.65), .init(x: 0.42, y: 0.44),
                      .init(x: 0.49, y: 0.42), .init(x: 0.56, y: 0.43), .init(x: 0.62, y: 0.47)]
        for source in [CGSize(width: 640, height: 480), CGSize(width: 1280, height: 720)] {
            for angle in [0.0, 90, 180, 270, 17.35] { for mirror in [false, true] {
                let a = angle * .pi / 180
                let oriented = CGSize(width: ceil(abs(cos(a)) * source.width + abs(sin(a)) * source.height - 1e-9),
                                      height: ceil(abs(sin(a)) * source.width + abs(cos(a)) * source.height - 1e-9))
                let landmarks = joints.map { p -> RGBHandDetector.Landmark in
                    let x = (p.x - 0.5) * source.width * (mirror ? -1 : 1)
                    let y = (p.y - 0.5) * source.height
                    return .init(point: .init(x: 0.5 + (cos(a) * x - sin(a) * y) / oriented.width,
                                             y: 0.5 - (sin(a) * x + cos(a) * y) / oriented.height), confidence: 0.95)
                }
                let detected = RGBHandDetector.detection(landmarks: landmarks, source: source, oriented: oriented,
                                                        degrees: angle, mirrored: mirror)
                let expectedX = (joints[0].x + joints.dropFirst().reduce(0) { $0 + $1.x } / 4) / 2
                let expectedY = (joints[0].y + joints.dropFirst().reduce(0) { $0 + $1.y } / 4) / 2
                let scale = min(256 / source.width, 192 / source.height)
                precondition(abs(detected.point!.x - (128 + (expectedX - 0.5) * source.width * scale)) < 1e-6)
                precondition(abs(detected.point!.y - (96 + (expectedY - 0.5) * source.height * scale)) < 1e-6)
                precondition(detected.mask.contains(true))
                var uncertain = landmarks
                uncertain[0] = .init(point: landmarks[0].point, confidence: 0.2)
                precondition(RGBHandDetector.detection(landmarks: uncertain, source: source, oriented: oriented,
                                                      degrees: angle, mirrored: mirror).point == nil)
            }}
        }
        let session = MotionAlignmentSession(started: 0)
        let background = [Double](repeating: 20, count: 64 * 48)
        for i in 0..<8 { session.observe(ir: background, rgb: background, time: Double(i) * 0.2, rotation: .none) }
        var blob = background
        for y in 18..<30 { for x in 24..<40 { blob[y * 64 + x] = 80 } }
        session.observe(ir: blob, rgb: blob, time: 2.2, rotation: .none,
                        rgbHand: .init(reason: "No RGB hand recognised"))
        precondition(session.detectedIR && !session.detectedRGB && session.observations.isEmpty,
                     "A rejected Vision hand must never fall back to a plausible foreground blob")
        session.observe(ir: blob, rgb: blob, time: 2.4, rotation: .none,
                        rgbHand: .init(point: .init(x: 120, y: 90), reason: "Palm landmarks found"))
        precondition(session.observations.count == 1 && session.observations[0].rgb == CGPoint(x: 120, y: 90))
        let ctx = CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 2560,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 0.5, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        let blank = RGBHandDetector.detect(ctx.makeImage()!, degrees: 180, mirrored: false)
        precondition(blank.point == nil && blank.reason.hasPrefix("No RGB hand recognised"), blank.reason)
        print("PASS: recorded unstable detections rejected even beyond coverage gate; RGB landmark mapping across angles, mirrors and aspect ratios; confidence rejection, no blob fallback and Vision blank-frame integration.")
    }

    private static func checkFitDiagnosticsAndCoverage() {
        // A wider RGB lens produces a small but well-resolved 2-D path.
        // The former per-axis variance/baseline guards rejected these exact fits.
        for angle in [0.0, 0.37, Double.pi / 2, 2.4] {
            let pairs = (0..<64).map { i -> MotionAlignment.Observation in
                let t = Double(i) * 2 * .pi / 64
                let x = 12 * cos(t), y = 8 * sin(t)
                return .init(rgb: .init(x: 128 + cos(angle) * x - sin(angle) * y,
                                        y: 96 + sin(angle) * x + cos(angle) * y),
                             thermal: .init(x: 140 + 3 * x, y: 90 + 3 * y))
            }
            let assessment = MotionAlignment.assess(pairs, base: RGBAlignment())
            precondition(assessment.failure == nil, assessment.message)
            let fit = assessment.result!
            precondition(abs(fit.alignment.zoom - 3) < 1e-6 && fit.error < 1e-6)
            precondition(abs(fit.alignment.degrees + angle * 180 / .pi) < 1e-6)
            precondition(abs(fit.alignment.x - 12) < 1e-6 && abs(fit.alignment.y + 6) < 1e-6)

            let narrow = (0..<64).map { i -> MotionAlignment.Observation in
                let t = Double(i) * 2 * .pi / 64
                let x = 35 * cos(t), y = 1.5 * sin(t)
                return .init(rgb: .init(x: 128 + cos(angle) * x - sin(angle) * y,
                                        y: 96 + sin(angle) * x + cos(angle) * y),
                             thermal: .init(x: 128 + x, y: 96 + y))
            }
            precondition(MotionAlignment.assess(narrow, base: RGBAlignment()).failure == .insufficientMotion,
                         "Nearly straight paths must be rejected at every mounting angle")
        }
        let pairs = (0..<64).map { i -> MotionAlignment.Observation in
            let t = Double(i) * 0.2
            let p = CGPoint(x: 128 + 45 * cos(t), y: 96 + 32 * sin(t))
            return .init(rgb: p, thermal: p)
        }
        precondition(MotionAlignment.assess(Array(pairs.prefix(10)), base: RGBAlignment()).failure == .tooFewPairs)
        let unrepeatable = pairs.enumerated().map { i, o in
            MotionAlignment.Observation(rgb: o.rgb, thermal: i % 4 == 0 ? .init(x: 240, y: 180) : o.thermal)
        }
        let assessment = MotionAlignment.assess(unrepeatable, base: RGBAlignment())
        precondition(assessment.result == nil && assessment.failure == .validationFailed,
                     "Held-out disagreement must get its own diagnosis, not a request for wider motion")
        let impossible = pairs.map { MotionAlignment.Observation(rgb: $0.rgb, thermal: .init(x: $0.thermal.x + 400, y: $0.thermal.y)) }
        precondition(MotionAlignment.assess(impossible, base: RGBAlignment()).failure == .invalidTransform)
        print("PASS: wider RGB field of view, rotation-invariant motion coverage and specific fit failure diagnostics.")
    }

    private static func checkDetectorPreviewRotations() {
        let width = 64, height = 48
        let source: [UInt8] = (0..<(width * height)).map { i in
            [UInt8(40), 90, 150, 220][(i / width >= height / 2 ? 2 : 0) + (i % width >= width / 2 ? 1 : 0)]
        }
        let provider = CGDataProvider(data: Data(source.flatMap { [$0, $0, $0, 255] }) as CFData)!
        let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        for mirrored in [false, true] {
            let input = mirrored ? (0..<source.count).map { source[($0 / width) * width + width - 1 - ($0 % width)] } : source
            for rotation in ImageRotation.allCases {
                let preview = MotionAlignment.orientedPreview(image, degrees: Double(rotation.rawValue) * 90, mirrored: mirrored)!
                let size = rotation.size(width: width, height: height)
                precondition(preview.width == size.width && preview.height == size.height,
                             "Portrait previews must retain their actual aspect ratio")
                let expected = rotation.apply(input, width: width, height: height)
                let bytes = preview.dataProvider!.data! as Data
                for y in [size.height / 4, size.height * 3 / 4] {
                    for x in [size.width / 4, size.width * 3 / 4] {
                        precondition(abs(Int(bytes[y * preview.bytesPerRow + x * 4]) - Int(expected[y * size.width + x])) <= 1,
                                     "Preview rotation/mirror must agree with sensor rotation")
                    }
                }
            }
        }
        let session = MotionAlignmentSession(started: 0, irRotation: .right)
        let values = [Double](repeating: 20, count: 64 * 48)
        session.observe(ir: values, rgb: values, time: 0.1, rotation: .none)
        precondition(session.backgroundFrames == 0 && session.observations.isEmpty,
                     "Do not mix stale frames from the previous orientation into calibration")
        session.observe(ir: values, rgb: values, time: 0.2, rotation: .right)
        precondition(session.backgroundFrames == 1)
        print("PASS: detector preview rotations/mirroring, portrait aspect ratio and fixed calibration orientation.")
    }
}
