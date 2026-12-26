import Cocoa

/// Display-only enhancement, RGB contours and temperature comparison.
enum EnhancementChecks {
    static func run() {
        for model in UVCControl.Device.allCases {
            precondition(ThermalCapture.matches(model.modelID, model))
            precondition(!ThermalCapture.matches(model.modelID + "0", model))
            precondition(!ThermalCapture.matches("T2S+ Thermal Camera", model))
        }
        var preview = frame()
        preview.temperatures = []
        preview.isSignalPreview = true
        preview.scaleMin = .nan
        preview.scaleMax = .nan
        preview.normalized = ThermalProcessor.normalizeHighPreview(Array(repeating: 100, count: 256 * 192))
        precondition(ThermalRenderer.render(preview) != nil)
        checkContours()
        checkNoiseReduction()
        checkDetail()
        checkAutoContrast()
        checkComparison()
        checkUpscaling()
    }

    static func frame(_ rotation: ImageRotation = .none) -> ThermalRenderer.Frame {
        let size = rotation.size(width: 256, height: 192)
        let temps = [Double](repeating: 25, count: 256 * 192)
        var frame = ThermalRenderer.Frame(temperatures: temps, normalized: [UInt8](repeating: 128, count: temps.count),
            imageWidth: size.width, imageHeight: size.height, extremes: ThermalProcessor.extremes(temps),
            centerTemp: 25, palette: .whiteHot, calibrationNote: "", scaleMin: 20, scaleMax: 30)
        frame.showsMax = false; frame.showsMin = false; frame.showsCentre = false
        return frame
    }

    static func pixels(_ frame: ThermalRenderer.Frame) -> [UInt8] {
        [UInt8](ThermalRenderer.bgraBytes(from: ThermalRenderer.render(frame)!)!)
    }

    /// RGB scene split into two greys at `edge`; nil gives one flat grey.
    private static func scene(edge: CGFloat?) -> CGImage {
        let ctx = CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 2560,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red: 0.7, green: 0.7, blue: 0.7, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        if let edge {
            ctx.setFillColor(red: 0.3, green: 0.3, blue: 0.3, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: edge, height: 480))
        }
        return ctx.makeImage()!
    }

    private static func checkContours() {
        let w = ThermalRenderer.outputWidth, h = ThermalRenderer.outputHeight
        for rotation in ImageRotation.allCases { for mirrored in [false, true] {
            var f = frame(rotation)
            let place = ThermalRenderer.layout(imgW: f.imageWidth, imgH: f.imageHeight)
            let plain = pixels(f)
            // Half size, so the RGB picture's own border is inside the view.
            f.rgbAlignment = RGBAlignment(zoom: 0.5, mirrored: mirrored, alpha: 1, mode: 3)
            f.rgbImage = scene(edge: nil)
            precondition(pixels(f) == plain, "Flat RGB must change nothing, including at the RGB picture's border")

            f.rgbImage = scene(edge: 400)
            let contoured = pixels(f)
            let expected = Double(place.rect.midX) + (mirrored ? -1 : 1) * 80 * 0.4 * 0.5 * Double(place.pixel)
            let row = h / 2
            let changed = (0..<w).filter { contoured[(row * w + $0) * 4] != plain[(row * w + $0) * 4] }
            precondition(!changed.isEmpty, "An RGB edge must be drawn over the thermal image")
            precondition(changed.allSatisfy { abs(Double($0) - expected) < 16 },
                         "Contour must stay on the RGB edge (\(rotation), mirrored \(mirrored))")
            let values = changed.map { Int(contoured[(row * w + $0) * 4]) - Int(plain[(row * w + $0) * 4]) }
            precondition(values.min()! < -20 && values.max()! > 20, "Contours need a dark and a light side to show on any palette")

            f.rgbImage = nil
            precondition(pixels(f) == plain, "Without a matched RGB frame the thermal image stays as it was")
            f.rgbImage = scene(edge: 400); f.rgbAlignment.alpha = 0
            precondition(pixels(f) == plain, "Zero contour strength must be invisible")
        }}
        var f = frame()
        let plain = pixels(f)
        f.rgbImage = scene(edge: 400)
        f.rgbAlignment = RGBAlignment(alpha: 1, mode: 3)
        f.rgbAlignment.plane = PlaneCalibration(name: "Bench", transform: PlaneHomography(m: [1, 0, 0, 0, 1, 0, 0, 0, 1]),
                                                irRotation: 0, rgbAspect: 4.0 / 3, rms: 0, pointCount: 4)
        let plane = pixels(f), row = h / 2
        let changed = (0..<w).filter { plane[(row * w + $0) * 4] != plain[(row * w + $0) * 4] }
        precondition(!changed.isEmpty && changed.allSatisfy { abs(Double($0) - 400.0 / 640 * 1536) < 16 },
                     "Contours must follow the plane calibration too")
        precondition(RGBAlignment(mode: 3).isValid && !RGBAlignment(mode: 4).isValid)
        print("PASS: RGB contours at all IR rotations, mirroring and plane calibration; no false border; thermal fallback.")
    }

    private static func deviation(_ v: [Double]) -> Double {
        let mean = v.reduce(0, +) / Double(v.count)
        return sqrt(v.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(v.count))
    }

    private static func checkNoiseReduction() {
        let w = 64, h = 48
        var seed: UInt64 = 7
        func noise() -> Double { // deterministic, roughly normal, sigma 0.1
            (0..<12).reduce(-6.0) { sum, _ in
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return sum + Double(seed >> 33) / Double(1 << 31)
            } * 0.1
        }
        func scene(_ level: Double) -> [Double] { (0..<(w * h)).map { _ in level + noise() } }
        let enhancer = DisplayEnhancer()
        let first = scene(25)
        precondition(enhancer.process(first, width: w, height: h) == first, "Both options must start switched off")
        enhancer.reducesNoise = true
        var out: [Double] = []
        for _ in 0..<40 { out = enhancer.process(scene(25), width: w, height: h) }
        precondition(deviation(out) < deviation(first) / 2, "A still scene must lose at least half its noise")
        let jump = scene(30)
        precondition(enhancer.process(jump, width: w, height: h) == jump, "A 5 C change must show in the same frame, without a trail")
        enhancer.reset()
        let fresh = scene(30.3)
        precondition(enhancer.process(fresh, width: w, height: h) == fresh, "Reset must drop the previous frames")
        let turned = scene(30.3)
        precondition(enhancer.process(turned, width: h, height: w) == turned, "A turned frame must not mix with the old layout")
        print("PASS: temporal noise reduction, immediate large changes and history reset.")
    }

    private static func checkDetail() {
        let w = 64, h = 48
        let enhancer = DisplayEnhancer()
        enhancer.enhancesDetail = true
        let flat = enhancer.process([Double](repeating: 25, count: w * h), width: w, height: h)
        precondition(flat.allSatisfy { abs($0 - 25) < 1e-9 }, "A uniform scene has no detail to add")
        let step = (0..<(w * h)).map { $0 % w < w / 2 ? 25.0 : 25.4 }
        let out = enhancer.process(step, width: w, height: h)
        let i = (h / 2) * w + w / 2
        precondition(out[i] - out[i - 1] > 0.6, "A faint edge must gain contrast")
        precondition(abs(out[(h / 2) * w] - 25) < 1e-9, "Areas away from detail keep their level")
        print("PASS: local detail contrast leaves uniform areas unchanged.")
    }

    private static func checkAutoContrast() {
        let w = 256, h = 192
        // A room between 20 and 24 degrees with one small spot at 120.
        var room = (0..<(w * h)).map { 20 + 4 * Double($0 % w) / Double(w - 1) }
        for y in 90..<96 { for x in 100..<106 { room[y * w + x] = 120 } }
        let enhancer = DisplayEnhancer()
        let linear = ThermalProcessor.normalize(room, from: 20, to: 120)
        let off = enhancer.normalize(room, from: 20, to: 120)
        precondition(off.pixels == linear && off.curve == nil, "Off must stay linear")

        enhancer.autoContrast = true
        let (pixels, curve) = enhancer.normalize(room, from: 20, to: 120)
        precondition(Int(linear[w - 1]) - Int(linear[0]) < 15 && Int(pixels[w - 1]) - Int(pixels[0]) > 60, "The room must gain contrast")
        precondition(pixels[92 * w + 102] == 255 && pixels[0] == 0, "The ends of the scale must stay")
        let levels = curve!.levels
        precondition(zip(levels, levels.dropFirst()).allSatisfy { $0 < $1 }, "Hotter must never look colder")
        for f in stride(from: 0.0, through: 1, by: 0.05) {
            precondition(abs(curve!.fraction(curve!.level(f)) - f) < 1e-6, "Scale labels must match the colours")
        }
        var hotter = room; for i in 0..<(w * 40) { hotter[i] = 40 + 20 * Double(i % w) / Double(w) }
        let before = enhancer.normalize(room, from: 20, to: 120).curve!.level(0.4)
        let next = enhancer.normalize(hotter, from: 20, to: 120).curve!.level(0.4)
        var settled = next
        for _ in 0..<60 { settled = enhancer.normalize(hotter, from: 20, to: 120).curve!.level(0.4) }
        precondition(abs(next - before) < 0.3 * abs(settled - before) && abs(settled - before) > 0.02, "Colours must follow without a jump")

        let flat = (0..<(w * h)).map { 25 + 0.05 * Double($0 % 7) }
        let calm = enhancer.normalize(flat, from: 25, to: 25.3)
        precondition(calm.curve == nil && calm.pixels == ThermalProcessor.normalize(flat, from: 25, to: 25.3), "Noise must not be stretched")
        precondition(enhancer.normalize(room, from: 200, to: 300).pixels.allSatisfy { $0 == 0 }, "Nothing inside a manual scale")
        precondition(enhancer.normalize(flat, from: 25, to: 25).pixels.allSatisfy { $0 == 128 })

        var f = frame()
        let plain = Self.pixels(f)
        f.toneCurve = curve
        precondition(plain != Self.pixels(f), "The scale bar must show the uneven colours")
        print("PASS: automatic contrast range, order, exact scale labels, steady colours and noise limit.")
    }

    private static func checkComparison() {
        var c = TemperatureComparison()
        precondition(c.update(["Ar1": 40, "Ar2": 90], at: 0).readings.isEmpty, "Comparison must start switched off")
        c.reference = .object("Ar1")
        var r = c.update(["Ar1": 40, "Ar2": 47, "Ar3": 38], at: 0)
        precondition(r.readings["Ar1"] == nil && r.readings["Ar2"]?.delta == 7 && r.readings["Ar3"]?.delta == -2)
        precondition(r.readings["Ar2"]?.alarm == false && r.started.isEmpty, "Alarm must wait for one second")
        r = c.update(["Ar1": 40, "Ar2": 47], at: 0.9)
        precondition(r.readings["Ar2"]?.alarm == false)
        r = c.update(["Ar1": 40, "Ar2": 47], at: 1.0)
        precondition(r.readings["Ar2"]?.alarm == true && r.started == ["Ar2"])
        r = c.update(["Ar1": 40, "Ar2": 44.7], at: 1.1)
        precondition(r.readings["Ar2"]?.alarm == true && r.started.isEmpty, "Alarm must hold just below the limit and start once")
        r = c.update(["Ar1": 40, "Ar2": 44.4], at: 1.2)
        precondition(r.readings["Ar2"]?.alarm == false)
        // A brief dip restarts the delay.
        _ = c.update(["Ar1": 40, "Ar2": 46], at: 2); _ = c.update(["Ar1": 40, "Ar2": 41], at: 2.5)
        precondition(c.update(["Ar1": 40, "Ar2": 46], at: 3.1).readings["Ar2"]?.alarm == false)
        // Colder counts as well.
        _ = c.update(["Ar1": 40, "Ar2": 30], at: 5)
        precondition(c.update(["Ar1": 40, "Ar2": 30], at: 6.1).readings["Ar2"]?.alarm == true)
        precondition(c.update(["Ar2": 30], at: 6.2).readings.isEmpty, "A missing reference gives no reading and no alarm")
        precondition(c.update(["Ar1": 40, "Ar2": 30], at: 6.3).readings["Ar2"]?.alarm == false, "Returning data must earn the alarm again")

        c.saveBaseline(["Ar1": 40, "Sp1": 20])
        precondition(c.reference == .baseline && c.hasBaseline)
        r = c.update(["Ar1": 43, "Sp1": 20, "Sp2": 99], at: 10)
        precondition(r.readings["Ar1"]?.delta == 3 && r.readings["Sp1"]?.delta == 0 && r.readings["Sp2"] == nil,
                     "Objects placed after the baseline have nothing to compare with")
        c.forget("Ar1")
        precondition(c.update(["Ar1": 43, "Sp1": 20], at: 11).readings["Ar1"] == nil)
        c.clearBaseline()
        precondition(c.reference == .off && !c.hasBaseline)
        c.reference = .object("Ar1"); c.clearBaseline()
        precondition(c.reference == .object("Ar1"), "Clearing a baseline must not disturb an object reference")
        c.forget("Ar1")
        precondition(c.reference == .off, "Removing the reference object switches comparison off")

        let spot = Measurement(id: 1, kind: .spot, x: 5, y: 5, w: 1, h: 1, emissivity: nil)
        let area = Measurement(id: 1, kind: .area, x: 5, y: 5, w: 9, h: 9, emissivity: nil)
        var result = MeasurementResult.zero; result.minValue = 10; result.average = 20; result.maxValue = 30
        precondition(TemperatureComparison.value(spot, result) == 20 && TemperatureComparison.value(area, result) == 30)

        var f = frame()
        f.measurements = [(area, result)]
        let before = pixels(f)
        f.comparisons = ["Ar1": .init(delta: 7.2, alarm: false)]
        let compared = pixels(f)
        f.comparisons = ["Ar1": .init(delta: 7.2, alarm: true)]
        precondition(before != compared && compared != pixels(f), "The difference and its alarm must reach the rendered frame")
        print("PASS: temperature difference sign, limit, delay, hysteresis, missing data, baseline and rendering.")
    }

    private static func wait(_ seconds: Double, until done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return done()
    }

    private static func checkUpscaling() {
        let w = 256, h = 192
        // No symmetry, so a wrong rotation cannot pass.
        let picture = (0..<(w * h)).map { i -> UInt8 in
            let x = i % w, y = i / w
            return (x > 180 && y < 40) ? 220 : UInt8(60 + x / 4 + (x + 2 * y) % 24 + (y > 120 && x < 90 ? 60 : 0))
        }
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["T2S_MODELS"]!)
        for network in SuperResolution.Network.allCases where network != .off {
            let upscaler = SuperResolution()
            precondition(upscaler.process(picture, rotation: .none, photo: true) == nil, "Off must leave the picture alone")
            upscaler.select(network, folder: folder)
            precondition(wait(30) { upscaler.isReady }, "\(network.displayName) must load")
            precondition((upscaler.process(picture, rotation: .none) == nil) == network.photoOnly, "Slow networks are for photos only")
            let large = upscaler.process(picture, rotation: .none, photo: true)!.pixels
            precondition(large.count == 4 * w * h)
            var plain = 0
            for y in 0..<h { for x in 0..<w {
                let i = 4 * y * w + 2 * x
                let block = [i, i + 1, i + 2 * w, i + 2 * w + 1].map { Int(large[$0]) }
                precondition(abs(Double(block.reduce(0, +)) / 4 - Double(picture[y * w + x])) <= 1, "Block mean must stay")
                if Set(block).count == 1 { plain += 1 }
            } }
            precondition(plain < w * h / 2, "The network must actually add something")
            for rotation in ImageRotation.allCases {
                let result = upscaler.process(rotation.apply(picture, width: w, height: h), rotation: rotation, photo: true)!
                let expected = rotation.apply(large, width: 2 * w, height: 2 * h)
                precondition(zip(result.pixels, expected).allSatisfy { abs(Int($0) - Int($1)) <= 1 }, "Upscaling must follow rotation \(rotation)")
            }
            // Black and white disc: a pixel far from every edge must keep its colour.
            let disc = (0..<(w * h)).map { i -> UInt8 in hypot(Double(i % w) - 128, Double(i / w) - 96) < 40 ? 255 : 0 }
            let hard = upscaler.process(disc, rotation: .none, photo: true)!.pixels
            for i in hard.indices {
                let distance = hypot(Double(i % (2 * w)) / 2 - 128, Double(i / (2 * w)) / 2 - 96)
                if abs(distance - 40) > 3 {
                    precondition(abs(Int(hard[i]) - (distance < 40 ? 255 : 0)) < 50, "\(network.displayName) must not add specks near hard edges")
                }
            }
            precondition(upscaler.process([1, 2, 3], rotation: .none, photo: true) == nil)
            upscaler.select(.off)
            precondition(!upscaler.isReady && upscaler.process(picture, rotation: .none, photo: true) == nil)
        }
        let broken = SuperResolution()
        var message = ""
        broken.onMessage = { message = $0 }
        broken.select(.span, folder: URL(fileURLWithPath: "/nonexistent"))
        precondition(wait(10) { !message.isEmpty } && broken.network == .off && message.contains("SPAN"), "A missing model must fall back and say so")

        for rotation in ImageRotation.allCases {
            var f = frame(rotation)
            let place = ThermalRenderer.layout(imgW: f.imageWidth, imgH: f.imageHeight)
            let before = pixels(f)
            // Same grey at twice the size: only the label may differ.
            f.upscaled = .init(pixels: [UInt8](repeating: 128, count: 4 * w * h), network: .span)
            let after = pixels(f), width = ThermalRenderer.outputWidth
            func offset(_ x: Int, _ y: Int) -> Int {
                let p = place.centre(x: x, y: y)
                return ((ThermalRenderer.outputHeight - 1 - Int(p.y)) * width + Int(p.x)) * 4
            }
            precondition(before != after, "Upscaling must be labelled")
            for (x, y) in [(10, 10), (f.imageWidth - 10, 10), (f.imageWidth / 2, f.imageHeight / 2)] {
                let i = offset(x, y); precondition(before[i..<(i + 4)] == after[i..<(i + 4)])
            }
            f.upscaled!.pixels = [UInt8](repeating: 0, count: 4 * w * h)
            f.isothermAbove = 50
            for y in 20..<30 { for x in 40..<60 { f.temperatures[y * f.imageWidth + x] = 60 } }
            let hot = pixels(f)
            for (x, y, alarm) in [(41, 21, true), (58, 28, true), (37, 25, false), (62, 25, false), (50, 33, false)] {
                precondition((hot[offset(x, y) + 2] > 200) == alarm, "Hot threshold must come from measured temperatures")
            }
        }
        print("PASS: AI upscaling placement at all rotations, preserved block means, label, thresholds and fallback.")
    }

    /// Controls in the real window, without a camera.
    static func checkControls(_ controller: ThermalViewController) {
        let all = WorkspaceChecks.descendants(controller.view)
        let buttons = all.compactMap { $0 as? NSButton }
        let picker = all.compactMap { $0 as? NSPopUpButton }.first { $0.itemTitles.first == "Compare: off" }!
        let noise = buttons.first { $0.title == "Reduce noise" }!, detail = buttons.first { $0.title == "Enhance detail" }!
        precondition(noise.state == .off && detail.state == .off && !controller.reducesNoise && !controller.enhancesDetail)
        noise.performClick(nil); detail.performClick(nil)
        precondition(controller.reducesNoise && controller.enhancesDetail)
        controller.toggleNoiseReduction(nil); controller.toggleDetail(nil)
        precondition(noise.state == .off && detail.state == .off, "Menu and checkboxes must agree")
        precondition(picker.itemTitles == ["Compare: off", "Sp1", "Ar1", "Li1"], "Every object can be the reference: \(picker.itemTitles)")
        picker.selectItem(withTitle: "Ar1")
        NSApp.sendAction(picker.action!, to: picker.target, from: picker)
        precondition(controller.comparisonReference == .object("Ar1"))
        picker.selectItem(at: 0)
        NSApp.sendAction(picker.action!, to: picker.target, from: picker)
        precondition(controller.comparisonReference == .off)
        let contrast = buttons.first { $0.title == "Auto contrast" }!
        contrast.performClick(nil)
        precondition(controller.autoContrast)
        controller.toggleAutoContrast(nil)
        precondition(contrast.state == .off && !controller.autoContrast)
        let upscale = all.compactMap { $0 as? NSPopUpButton }.first { $0.itemTitles.contains("SPAN") }!
        precondition(upscale.itemTitles == ["Off", "SPAN", "RLFN", "SwinIR-light (photo only)"] && controller.upscaling == .off)
        upscale.menu!.update()
        precondition(upscale.itemArray.map { $0.state == .on } == [true, false, false, false], "Only the chosen network may be ticked")
        upscale.selectItem(at: 1)
        NSApp.sendAction(upscale.action!, to: upscale.target, from: upscale)
        precondition(controller.upscaling == .span)
        // The check has no app bundle, so the model is missing here.
        precondition(wait(10) { upscale.indexOfSelectedItem == 0 } && controller.upscaling == .off, "A failed network must switch the list back")
        print("PASS: enhancement and comparison controls.")

        precondition(NUCAdvice(drift: 0.9) == .fine(0.9) && NUCAdvice(drift: -1) == .due(-1) && NUCAdvice(drift: 2) == .urgent(2))
        precondition(NUCAdvice(drift: 0.9, previous: .due(1)) == .due(0.9) && NUCAdvice(drift: 0.7, previous: .due(1)) == .fine(0.7), "The colour must not flicker at the limit")
        precondition(NUCAdvice(drift: 1.9, previous: .urgent(2)) == .urgent(1.9) && NUCAdvice(drift: 1.7, previous: .urgent(2)) == .due(1.7))
        let nuc = buttons.filter { $0.action == #selector(ThermalViewController.runNUC(_:)) }
        precondition(nuc.count == 2 && nuc.allSatisfy { $0.title == "NUC" && $0.bezelColor == nil })
        for (advice, colour) in [(NUCAdvice.due(1.3), NSColor.systemOrange), (.urgent(-2.4), .systemRed), (.missing, .systemRed)] {
            controller.showNUC(advice)
            precondition(nuc.allSatisfy { $0.title == "NUC !" && $0.bezelColor == colour && $0.layer!.borderWidth > 0 }, "Every NUC button must warn")
        }
        controller.showNUC(.urgent(-2.4))
        precondition(all.contains { ($0 as? NSTextField)?.stringValue == "Sensor -2.4 °C since last NUC · run NUC now" })
        controller.showNUC(.off)
        precondition(nuc.allSatisfy { $0.title == "NUC" && $0.bezelColor == nil && $0.layer!.borderWidth == 0 })
        print("PASS: NUC advice levels, steady colour and all buttons.")
    }
}
