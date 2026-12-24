import Cocoa

enum MeasurementChecks {
    static func run() {
        let width = 80, height = 60
        var temps = [Double](repeating: 20, count: width * height)
        let hot = [(10, 10), (30, 10), (50, 10), (10, 30), (30, 30), (50, 30)]
        let cold = [(20, 20), (40, 20), (60, 20)]
        for (rank, p) in hot.enumerated() { temps[p.1 * width + p.0] = 90 - Double(rank) }
        for (rank, p) in cold.enumerated() { temps[p.1 * width + p.0] = 5 + Double(rank) }
        let area = Measurement(id: 1, kind: .area, x: 4, y: 4, w: 65, h: 40)
        func evaluate(_ m: Measurement, _ values: [Double], _ maxCount: Int, _ minCount: Int,
                      w: Int = 80, h: Int = 60) -> MeasurementResult {
            MeasurementEngine.evaluate(m, temps: values, width: w, height: h,
                markers: MeasurementMarkers(maxCount: maxCount, minCount: minCount))
        }
        let mixed = evaluate(area, temps, 3, 2)
        precondition(mixed.maxima.map(\.value) == [90, 89, 88])
        precondition(mixed.minima.map(\.value) == [5, 6])
        let six = evaluate(area, temps, 6, 0)
        precondition(six.maxima.count == 6 && six.minima.isEmpty)
        precondition(evaluate(area, temps, 0, 2).maxima.isEmpty)
        let off = evaluate(area, temps, 0, 0)
        precondition(off.maxima.isEmpty && off.minima.isEmpty)
        precondition(off.minValue == mixed.minValue && off.maxValue == mixed.maxValue
                     && off.average == mixed.average, "Hiding markers must preserve measurement statistics")

        // Outside pixels cannot compete with the selected area's local extrema.
        temps[0] = 1000; temps[width - 1] = -1000
        precondition(evaluate(area, temps, 6, 2).maxima.map(\.index) == six.maxima.map(\.index))
        let flat = [Double](repeating: 20, count: width * height)
        let flatResult = evaluate(area, flat, 20, 20)
        precondition(flatResult.maxima.count == 1 && flatResult.minima.count == 1)
        var plateau = flat
        for y in 15...25 { for x in 15...45 { plateau[y * width + x] = 50 } }
        let plateauResult = evaluate(area, plateau, 20, 0)
        precondition(plateauResult.maxima.count == 1 && plateauResult.maxima[0].index == 20 * width + 30)

        var profile = [Double](repeating: 20, count: 80)
        for (rank, x) in [8, 20, 32, 44, 56, 68].enumerated() { profile[x] = 90 - Double(rank) }
        profile[14] = 5; profile[38] = 6
        let line = Measurement(id: 1, kind: .line, x: 0, y: 0, w: 1, h: 1, x2: 79, y2: 0)
        let lineMixed = evaluate(line, profile, 3, 2, w: 80, h: 1)
        precondition(lineMixed.maxima.map(\.value) == [90, 89, 88])
        precondition(lineMixed.minima.map(\.value) == [5, 6])
        let lineSix = evaluate(line, profile, 6, 0, w: 80, h: 1)
        precondition(lineSix.maxima.count == 6 && lineSix.minima.isEmpty)
        let lineOff = evaluate(line, profile, 0, 0, w: 80, h: 1)
        precondition(lineOff.maxima.isEmpty && lineOff.minima.isEmpty)
        precondition(lineOff.average == lineMixed.average && lineOff.median == lineMixed.median)
        let vertical = Measurement(id: 1, kind: .line, x: 0, y: 0, w: 1, h: 1, x2: 0, y2: 79)
        precondition(evaluate(vertical, profile, 6, 2, w: 1, h: 80).maxima.map(\.value) == lineSix.maxima.map(\.value))
        var flatLine = [Double](repeating: 20, count: 80)
        for x in 10...40 { flatLine[x] = 50 }
        precondition(evaluate(line, flatLine, 20, 0, w: 80, h: 1).maxima.map(\.index) == [25])
        let crossings = MeasurementEngine.evaluate(line, temps: profile, width: 80, height: 1,
            markers: MeasurementMarkers(maxCount: 3, minCount: 2, crossingCount: 4, crossingMode: .average))
        precondition(!crossings.extrema.isEmpty && crossings.maxima.count == 3 && crossings.minima.count == 2)

        let store = MeasurementStore()
        store.addArea(x: area.x, y: area.y, w: area.w, h: area.h)
        let turned = ImageRotation.right.apply(temps, width: width, height: height)
        store.rotate(.right, width: width, height: height)
        let rotated = evaluate(store.items[0], turned, 6, 2, w: height, h: width)
        precondition(rotated.maxima.map(\.value) == six.maxima.map(\.value))
        precondition(rotated.minima.map(\.value) == mixed.minima.map(\.value))
        var invalid = temps; invalid[area.y * width + area.x] = .nan
        precondition(!evaluate(area, invalid, 3, 2).average.isFinite)
        precondition(!evaluate(area, [], 3, 2).average.isFinite)
        checkPartialFrame()
        checkRenderer(area: area, temps: temps, mixed: mixed, off: off, width: width, height: height)
        print("PASS: area/line 3 Max + 2 Min, 6 Max only, independent Off, plateaus, rotation, crossings and unchanged statistics.")
    }

    private static func checkPartialFrame() {
        let width = 80, height = 60
        var values = [Double](repeating: 20, count: width * height)
        for y in 20..<40 {
            for x in 20..<50 { values[y * width + x] = .nan }
        }
        let frame = ThermalRenderer.Frame(temperatures: values,
            normalized: ThermalProcessor.normalize(values, from: 10, to: 30),
            imageWidth: width, imageHeight: height, extremes: ThermalProcessor.extremes(values),
            centerTemp: .nan, palette: .ironbow, calibrationNote: "Empirical · masked",
            scaleMin: 10, scaleMax: 30, isothermBelow: 25,
            showsMax: false, showsMin: false, showsCentre: false)
        let rendered = NSBitmapImageRep(cgImage: ThermalRenderer.render(frame)!)
        let layout = ThermalRenderer.layout(imgW: width, imgH: height)
        func pixel(_ x: Int) -> NSColor {
            let p = layout.centre(x: x, y: 30)
            return rendered.colorAt(x: Int(p.x), y: rendered.pixelsHigh - 1 - Int(p.y))!.usingColorSpace(.deviceRGB)!
        }
        let dark = pixel(33), light = pixel(30)
        precondition(abs(dark.redComponent - dark.blueComponent) < 0.02)
        precondition(light.redComponent - dark.redComponent > 0.2, "Invalid pixels need a visible hatch")
        let valid = pixel(60)
        precondition(valid.blueComponent > valid.redComponent, "Alarm colour remains on measured pixels")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        defer { try? FileManager.default.removeItem(at: url) }
        try! Recorder.writeCSV([.nan, 30, .infinity, -3.25], width: 2, height: 2, to: url)
        let text = try! String(contentsOf: url, encoding: .utf8)
        precondition(text == ",30.00\n,-3.25\n", "Masked cells must be empty, preserving position")

        let changes = ChangeDetector()
        _ = changes.update(values, width: width, height: height)
        let clear = [Double](repeating: 20, count: values.count)
        precondition(changes.update(clear, width: width, height: height).isEmpty)
        let heated = values.map { $0.isNaN ? 30.0 : $0 }
        precondition(changes.update(heated, width: width, height: height).count == 1)
        print("PASS: empirical hatch, CSV blanks and change detection after re-entering the span.")
    }

    private static func checkRenderer(area: Measurement, temps: [Double], mixed: MeasurementResult,
                                      off: MeasurementResult, width: Int, height: Int) {
        var frame = ThermalRenderer.Frame(temperatures: temps,
            normalized: [UInt8](repeating: 110, count: temps.count), imageWidth: width, imageHeight: height,
            extremes: ThermalProcessor.extremes(temps), centerTemp: 20, palette: .whiteHot,
            calibrationNote: "Marker verification", scaleMin: 5, scaleMax: 90,
            measurements: [(area, mixed)], showsMax: false, showsMin: false, showsCentre: false)
        let marked = NSBitmapImageRep(cgImage: ThermalRenderer.render(frame)!)
        frame.measurements = [(area, off)]
        let unmarked = NSBitmapImageRep(cgImage: ThermalRenderer.render(frame)!)
        let layout = ThermalRenderer.layout(imgW: width, imgH: height)
        for (points, hot) in [(mixed.maxima, true), (mixed.minima, false)] {
            for mark in points {
                let p = layout.centre(x: mark.index % width, y: mark.index / width)
                let x = Int(p.x), y = marked.pixelsHigh - 1 - Int(p.y)
                let color = marked.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                let hidden = unmarked.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                precondition(hot ? color.redComponent > color.blueComponent + 0.3
                                 : color.blueComponent > color.redComponent + 0.3,
                             "Rendered area marker must sit on its measured pixel and use the correct colour")
                precondition(abs(hidden.redComponent - hidden.blueComponent) < 0.02,
                             "Disabling area markers must remove both families from the rendered output")
            }
        }
        precondition(frame.temperatures == temps)
        try! marked.representation(using: .png, properties: [:])!.write(
            to: URL(fileURLWithPath: "/tmp/t2s-measurement-markers.png"))
        print("PASS: shared renderer places red Max / blue Min correctly and removes disabled area markers.")
    }

    static func checkControls(_ controller: ThermalViewController) {
        let views = WorkspaceChecks.descendants(controller.view)
        func field(_ id: String) -> NSTextField {
            views.first { $0.identifier?.rawValue == id } as! NSTextField
        }
        func toggle(_ id: String, on: Bool) {
            let button = views.first { $0.identifier?.rawValue == id } as! NSButton
            button.state = on ? .on : .off
            NSApp.sendAction(button.action!, to: button.target, from: button)
        }
        func count(_ id: String, _ text: String) {
            let f = field(id); f.stringValue = text
            NSApp.sendAction(f.action!, to: f.target, from: f)
        }
        for (name, kind) in [("Area", Measurement.Kind.area), ("Line", .line)] {
            toggle("\(name).Max.enabled", on: true)
            toggle("\(name).Min.enabled", on: true)
            count("\(name).Max.count", "3"); count("\(name).Min.count", "2")
            precondition(controller.measurementMarkers(for: kind).maxCount == 3)
            precondition(controller.measurementMarkers(for: kind).minCount == 2)
            toggle("\(name).Min.enabled", on: false)
            count("\(name).Max.count", "6")
            precondition(controller.measurementMarkers(for: kind).maxCount == 6)
            precondition(controller.measurementMarkers(for: kind).minCount == 0)
            precondition(!field("\(name).Min.count").isEnabled)
            toggle("\(name).Min.enabled", on: true)
            precondition(controller.measurementMarkers(for: kind).minCount == 2, "Off must remember the count")
            count("\(name).Max.count", "99")
            precondition(controller.measurementMarkers(for: kind).maxCount == 20)
            count("\(name).Max.count", "-1")
            precondition(controller.measurementMarkers(for: kind).maxCount == 1)
            count("\(name).Max.count", "bad")
            precondition(field("\(name).Max.count").stringValue == "1")
            count("\(name).Max.count", "3")
        }
        count("Area.Max.count", "6")
        precondition(controller.measurementMarkers(for: .line).maxCount == 3, "Area and line controls must be independent")
        print("PASS: native independent area/line counts, Max/Min toggles, remembered counts and input bounds.")
    }
}
