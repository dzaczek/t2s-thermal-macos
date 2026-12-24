import Cocoa

enum BuildingChecks {
    static func run() {
        // Reference values: psychrometric tables and hand calculation.
        func near(_ a: Double, _ b: Double, _ tolerance: Double) -> Bool { abs(a - b) <= tolerance }
        precondition(near(BuildingAnalysis.temperature(indoor: 20, humidity: 50, reaching: 100), 9.3, 0.1), "Dew point at 20 °C, 50 %")
        precondition(near(BuildingAnalysis.temperature(indoor: 20, humidity: 50, reaching: 80), 12.6, 0.1), "Mould limit at 20 °C, 50 %")
        precondition(near(BuildingAnalysis.temperature(indoor: 24, humidity: 100, reaching: 100), 24, 1e-9))
        var b = BuildingAnalysis()
        for view in BuildingAnalysis.View.allCases where view != .picture {
            b.view = view
            precondition(b.problem != nil && b.shown == .picture && b.bands.isEmpty && !b.reversesColours, "No input, no result")
        }
        b.indoor = 20; b.outdoor = -5; b.humidity = 50
        precondition(near(b.factor(13)!, 0.72, 1e-9) && near(b.heatLoss(17)!, 23.08, 0.01) && b.heatLoss(25) == 0)
        precondition(near(b.surfaceHumidity(20)!, 50, 1e-9) && near(b.surfaceHumidity(12.6)!, 80, 0.5))
        b.view = .factor
        precondition(b.problem == nil && near(b.bands[0].limit, 13, 1e-9))
        b.view = .moisture
        precondition(b.bands.count == 2 && b.bands[0].limit < b.bands[1].limit, "Condensation must win over mould")
        b.view = .factor; b.outdoor = 16
        precondition(b.problem != nil && b.factor(15) == nil, "Too little difference must give no fRsi")
        b.outdoor = 30
        precondition(b.problem != nil, "Summer must be refused")

        // Rendering: a warm wall with a cold corner, in every rotation.
        b.outdoor = -5
        let width = ThermalRenderer.outputWidth, height = ThermalRenderer.outputHeight
        for rotation in ImageRotation.allCases {
            var f = EnhancementChecks.frame(rotation)
            let w = f.imageWidth, place = ThermalRenderer.layout(imgW: w, imgH: f.imageHeight)
            for i in f.temperatures.indices { f.temperatures[i] = i % w < 40 ? 8 : i % w < 80 ? 11 : 19 }
            f.scaleMin = 0; f.scaleMax = 25; f.palette = .ironbow
            let plain = EnhancementChecks.pixels(f)
            func rgb(_ px: [UInt8], _ x: Int, _ y: Int) -> [Int] {
                let p = place.centre(x: x, y: y), i = ((height - 1 - Int(p.y)) * width + Int(p.x)) * 4
                return [Int(px[i + 2]), Int(px[i + 1]), Int(px[i])]
            }
            func isGrey(_ c: [Int]) -> Bool { c.max()! - c.min()! < 4 }
            b.view = .factor; f.building = b
            let factor = EnhancementChecks.pixels(f)
            for x in [20, 60] { let c = rgb(factor, x, 90); precondition(c[0] > 200 && c[2] < 60, "Below the limit must be orange: \(c)") }
            precondition(isGrey(rgb(factor, 120, 90)), "A good wall must stay grey")
            // The scale bar must use the same colours: 0...25 °C, limit at 13.
            func bar(_ px: [UInt8], _ celsius: Double) -> [Int] {
                let i = (Int((1 - celsius / 25) * Double(height - 1)) * width + ThermalRenderer.imageAreaWidth + 50) * 4
                return [Int(px[i + 2]), Int(px[i + 1]), Int(px[i])]
            }
            precondition(bar(factor, 5)[0] > 200 && bar(factor, 5)[2] < 60 && bar(factor, 12)[2] < 60, "The bar must be orange below the limit")
            precondition(isGrey(bar(factor, 14)) && isGrey(bar(factor, 24)), "The bar must be grey above the limit")
            b.view = .moisture; f.building = b
            let moist = EnhancementChecks.pixels(f)
            precondition(rgb(moist, 20, 90)[2] > 200 && rgb(moist, 60, 90)[0] > 200 && isGrey(rgb(moist, 120, 90))
                         && bar(moist, 5)[2] > 200 && bar(moist, 11)[0] > 200 && isGrey(bar(moist, 20)), "Condensation blue, mould yellow, rest grey")
            var empty = b; empty.humidity = nil; f.building = empty
            precondition(EnhancementChecks.pixels(f) == plain, "Missing input must leave the picture alone")
        }
        var f = EnhancementChecks.frame()
        b.view = .heatLoss; f.building = b; f.scaleMin = 10; f.scaleMax = 20
        precondition(f.temperature(at: 1) == 10 && f.temperature(at: 0) == 20 && b.scaleLabel(10) == "77", "Colder walls lose more")
        f.building = nil
        precondition(f.temperature(at: 1) == 20)

        // A ramp of 0.1 °C per pixel: whole degrees every 10 pixels.
        let ramp = (0..<(256 * 192)).map { 10.05 + 0.1 * Double($0 % 256) }
        let lines = BuildingAnalysis.isotherms(ramp, width: 256, height: 192, step: 2)
        precondition(lines.step == 2 && !lines.path.isEmpty)
        var count = 0
        lines.path.applyWithBlock { element in
            let p = element.pointee.points[0], value = 10 + 0.1 * Double(p.x)
            count += 1
            if p.x > 4 && p.x < 252 { precondition(abs(value / 2 - (value / 2).rounded()) < 0.01, "Isotherm at \(value)") }
        }
        precondition(count >= 2 * 95 * 11, "Isotherms must be unbroken")
        precondition(BuildingAnalysis.isotherms(ramp, width: 256, height: 192, step: 0.2).step == 1.6, "Too many lines must be thinned")
        precondition(BuildingAnalysis.isotherms([Double](repeating: 20, count: 256 * 192), width: 256, height: 192, step: 1).path.isEmpty)
        print("PASS: building physics, required input, marked areas at all rotations, heat loss scale and isotherms.")
    }

    static func checkControls(_ controller: ThermalViewController, modes: NSSegmentedControl) {
        let all = WorkspaceChecks.descendants(controller.view)
        let picker = all.compactMap { $0 as? NSPopUpButton }.first { $0.itemTitles.contains("Heat loss (estimate)") }!
        func field(_ label: String) -> NSTextField {
            all.compactMap { $0 as? NSTextField }.first { $0.accessibilityLabel() == label }!
        }
        func choose(_ mode: Int) {
            modes.selectedSegment = mode
            NSApp.sendAction(modes.action!, to: modes.target, from: modes)
            controller.view.layoutSubtreeIfNeeded()
        }
        func set(_ label: String, _ value: String) {
            let f = field(label); f.stringValue = value; NSApp.sendAction(f.action!, to: f.target, from: f)
        }
        for mode in 0..<5 {
            choose(mode)
            precondition(picker.isHiddenOrHasHiddenAncestor == (mode != 4), "Building tools belong to the Building mode only")
            precondition((controller.activeBuilding != nil) == (mode == 4))
        }
        picker.selectItem(at: 1); NSApp.sendAction(picker.action!, to: picker.target, from: picker)
        precondition(controller.activeBuilding!.problem != nil)
        set("Indoor air temperature Celsius", "21,5"); set("Outdoor air temperature Celsius", "-3"); set("Indoor relative humidity percent", "45")
        let active = controller.activeBuilding!
        precondition(active.shown == .factor && active.indoor == 21.5 && active.outdoor == -3 && active.humidity == 45)
        set("Indoor relative humidity percent", "450")
        precondition(controller.activeBuilding!.humidity == nil)
        choose(1)
        precondition(controller.activeBuilding == nil, "Electronics must never show building colours")
        choose(4)
        precondition(controller.activeBuilding!.shown == .factor, "Input must survive a mode change")
        picker.selectItem(at: 0); NSApp.sendAction(picker.action!, to: picker.target, from: picker)
        choose(0)
        print("PASS: building tools appear and work in the Building mode only.")
    }
}
