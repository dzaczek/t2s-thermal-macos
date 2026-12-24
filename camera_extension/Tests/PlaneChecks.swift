import AppKit

enum PlaneChecks {
    static func run() throws {
        let known = PlaneHomography(m: [0.82, 0.08, 0.05, -0.03, 0.87, 0.06, 0.11, -0.07, 1])
        precondition(known.isValid)
        let source = [CGPoint(x: 0.1, y: 0.1), .init(x: 0.9, y: 0.1), .init(x: 0.9, y: 0.9), .init(x: 0.1, y: 0.9),
                      .init(x: 0.35, y: 0.3), .init(x: 0.6, y: 0.7), .init(x: 0.75, y: 0.4), .init(x: 0.25, y: 0.75)]
        let pairs = source.map { PlaneFitter.Pair(rgb: $0, ir: known.project($0)!) }
        let fitted = try PlaneFitter.fit(pairs, irSize: CGSize(width: 256, height: 192))
        precondition(fitted.rms < 1e-8)
        for p in source {
            let a = known.project(p)!, b = fitted.transform.project(p)!
            precondition(hypot(a.x - b.x, a.y - b.y) < 1e-8)
        }
        let line = (0..<6).map { i in PlaneFitter.Pair(rgb: .init(x: Double(i)/6, y: 0.5), ir: .init(x: Double(i)/6, y: 0.6)) }
        precondition((try? PlaneFitter.fit(line, irSize: CGSize(width: 256, height: 192))) == nil)
        let irSize = CGSize(width: 256, height: 192)
        precondition(PlaneFitter.suspect(pairs, irSize: irSize) == nil)
        precondition(PlaneFitter.suspect(Array(pairs.prefix(4)), irSize: irSize) == nil)
        var wrong = pairs; wrong[5].ir = CGPoint(x: 0.1, y: 0.95)
        precondition(PlaneFitter.suspect(wrong, irSize: irSize)?.index == 5)
        precondition((try? PlaneFitter.fit(wrong, irSize: CGSize(width: 256, height: 192))) == nil)
        precondition(!PlaneHomography(m: [1,0,0,0,1,0,-2,0,1]).isValid, "Reject a pole through the image")
        precondition(!PlaneHomography(m: [1,2]).isValid)

        let legacy = Data("{\"x\":12,\"y\":-8,\"zoom\":1.2,\"degrees\":20,\"mirrored\":false,\"alpha\":0.5,\"mode\":2,\"timeOffsetMS\":0,\"toleranceMS\":100}".utf8)
        let decodedLegacy = try JSONDecoder().decode(RGBAlignment.self, from: legacy)
        precondition(decodedLegacy.plane == nil)
        let profile = PlaneCalibration(name: "Test bench", transform: fitted.transform, irRotation: 0, rgbAspect: 16.0/9, rms: fitted.rms, pointCount: pairs.count)
        var settings = RGBAlignment(); settings.plane = profile
        precondition(settings.isValid)
        let decoded = try JSONDecoder().decode(RGBAlignment.self, from: JSONEncoder().encode(settings))
        precondition(decoded == settings)
        precondition(settings.scaled(to: 2) == nil)
        for turn in ImageRotation.allCases {
            let changed = profile.oriented(to: turn)
            let back = changed.oriented(to: .none)
            for p in source {
                let a = back.transform.project(p)!, b = known.project(p)!
                precondition(hypot(a.x-b.x, a.y-b.y) < 1e-8)
            }
        }
        try checkRendering(known: known, source: source)
        checkContoursAndSnapshot()
        try checkSuggestions()
        try checkPanel()
        print("PASS: plane projective fit, degeneracy/outlier/pole rejection, legacy settings migration, profile persistence and mounting orientation.")
    }
    private static func image(width: Int, height: Int, points: [CGPoint]) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
        for p in points { ctx.fillEllipse(in: CGRect(x: p.x * Double(width) - 3, y: (1-p.y) * Double(height) - 3, width: 6, height: 6)) }
        return ctx.makeImage()!
    }
    private static func checkRendering(known: PlaneHomography, source: [CGPoint]) throws {
        let rgb = image(width: 640, height: 360, points: source)
        for turn in ImageRotation.allCases {
            let transform = known.followed(by: .rotation(turn.rawValue))
            let size = turn.size(width: 256, height: 192)
            let values = [Double](repeating: 25, count: 256 * 192)
            var frame = ThermalRenderer.Frame(temperatures: values, normalized: [UInt8](repeating: 0, count: values.count),
                imageWidth: size.width, imageHeight: size.height, extremes: ThermalProcessor.extremes(values), centerTemp: 25,
                palette: .whiteHot, calibrationNote: "", scaleMin: 20, scaleMax: 30)
            frame.showsMax = false; frame.showsMin = false; frame.showsCentre = false
            frame.rgbImage = rgb; frame.rgbAlignment.mode = 1
            frame.rgbAlignment.plane = PlaneCalibration(name: "Render", transform: transform, irRotation: turn.rawValue,
                rgbAspect: 16.0/9, rms: 0, pointCount: 8)
            let bytes = ThermalRenderer.bgraBytes(from: ThermalRenderer.render(frame)!)!
            let place = ThermalRenderer.layout(imgW: size.width, imgH: size.height)
            for p in source {
                let target = transform.project(p)!
                let x = Int(place.rect.minX + target.x * place.rect.width)
                let y = Int(Double(ThermalRenderer.outputHeight) - place.rect.maxY + target.y * place.rect.height)
                let i = (y * ThermalRenderer.outputWidth + x) * 4
                precondition(bytes[i+1] > 100 && bytes[i] < 50 && bytes[i+2] < 50, "Warp must reach the projected IR location in actual renderer")
            }
            let before = frame.temperatures
            frame.rgbAlignment.plane?.rgbAspect = 1
            let fallback = ThermalRenderer.bgraBytes(from: ThermalRenderer.render(frame)!)!
            frame.rgbImage = nil
            precondition(fallback == ThermalRenderer.bgraBytes(from: ThermalRenderer.render(frame)!)!, "Format mismatch must fall back to thermal")
            precondition(frame.temperatures == before)
        }
        print("PASS: projective RGB rendering at all IR orientations, 16:9 source, unchanged temperature data and thermal fallback.")
    }
    private static func checkPanel() throws {
        let rgb = image(width: 640, height: 360, points: [])
        let ir = image(width: 256, height: 192, points: [])
        let camera = VisibleCamera()
        let deviceID = "plane-test-" + UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: "rgbAlignment." + deviceID) }
        camera.select(deviceID)
        let panel = PlaneCalibrationPanel(camera: camera)
        let snapshot = PlaneSnapshot(rgb: rgb, rgbDisplay: rgb, thermal: ir, rotation: .none, rgbAngle: 0, rgbMirror: false,
                                     generation: 1, deviceID: deviceID, arrivalDeltaMS: 12)
        panel.setSnapshot(snapshot)
        panel.rgbView.points = PlaneHomography.corners.map { CGPoint(x: 0.1 + $0.x * 0.8, y: 0.1 + $0.y * 0.8) }
        panel.irView.points = panel.rgbView.points
        panel.preview(nil)
        precondition(camera.alignment.plane != nil)
        let before = camera.alignment
        panel.window?.appearance = NSAppearance(named: .aqua)
        panel.window?.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        panel.window?.contentView?.layoutSubtreeIfNeeded()
        let view = panel.window!.contentView!
        view.displayIfNeeded()
        let controls = WorkspaceChecks.descendants(view)
        for b in controls.compactMap({ $0 as? NSButton }) {
            precondition(b.bounds.width > 20 && b.bounds.height > 10, "Plane actions must stay visible")
            let rect = b.convert(b.bounds, to: view)
            precondition(view.bounds.insetBy(dx: -1, dy: -1).contains(rect), "Plane controls must fit in window")
        }
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "/tmp/t2s-plane-panel.png"))
        panel.close()
        precondition(camera.alignment.plane == nil, "Closing an unaccepted preview restores prior alignment")
        precondition(before.plane != nil)
        panel.preview(nil)
        var opacity = camera.alignment; opacity.alpha = 0.3; camera.alignment = opacity
        panel.close()
        // Call cancellation explicitly as close on an already closed NSWindow
        // need not produce a second delegate notification.
        let cancel = controls.compactMap { $0 as? NSButton }.first { $0.title == "Cancel preview" }!
        cancel.performClick(nil)
        precondition(camera.alignment.plane == nil && camera.alignment.alpha == 0.3)
        panel.preview(nil)
        let save = controls.compactMap { $0 as? NSButton }.first { $0.title == "Save plane profile" }!
        save.performClick(nil)
        camera.select(deviceID)
        precondition(camera.alignment.plane?.name == "Electronics bench" && camera.alignment.mode == 0,
                     "Saved plane must reload for its camera without enabling RGB automatically")
        precondition(!camera.applyPlane(before.plane!, snapshot: snapshot), "A stale frozen pair must not overwrite a restarted camera")
        let canvas = PlanePointView(frame: NSRect(x: 0, y: 0, width: 500, height: 400)); canvas.image = rgb
        precondition(canvas.normalized(CGPoint(x: 250, y: 200)) == CGPoint(x: 0.5, y: 0.5))
        precondition(canvas.normalized(CGPoint(x: 250, y: 1)) == nil, "Letterbox clicks must not become measurements")
        print("PASS: native plane panel, preview/cancel transaction and aspect-preserving point coordinates.")
    }

    private static func checkSuggestions() throws {
        func board(inverted: Bool) -> CGImage {
            let ctx = CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 2560,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.setFillColor(CGColor(gray: inverted ? 0.9 : 0.1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
            ctx.setFillColor(CGColor(gray: inverted ? 0.1 : 0.9, alpha: 1)); ctx.fill(CGRect(x: 115, y: 90, width: 410, height: 300))
            return ctx.makeImage()!
        }
        for inverted in [false, true] {
            let image = board(inverted: inverted)
            let points = try PlaneImages.rectangle(image, region: CGRect(x: 0, y: 0, width: 1, height: 1))
            precondition(points.count == 4 && PlaneFitter.area(points) > 0.35)
            let left = CGFloat(115) / 640, right = CGFloat(525) / 640
            let top = CGFloat(90) / 480, bottom = CGFloat(390) / 480
            let expected: [CGPoint] = [.init(x: left, y: top), .init(x: right, y: top),
                                       .init(x: right, y: bottom), .init(x: left, y: bottom)]
            for (a, b) in zip(points, expected) { precondition(hypot(a.x-b.x, a.y-b.y) < 0.02) }
        }
        let blank = image(width: 640, height: 480, points: [])
        precondition((try? PlaneImages.rectangle(blank, region: CGRect(x: 0, y: 0, width: 1, height: 1))) == nil)
        print("PASS: automatic board-corner proposals in both contrast polarities; blank scenes rejected.")
    }

    private static func checkContoursAndSnapshot() {
        let rgb = image(width: 640, height: 360, points: [CGPoint(x: 0.25, y: 0.5)])
        let ir = image(width: 256, height: 192, points: [CGPoint(x: 0.75, y: 0.5)])
        let overlay = PlaneImages.overlay(rgb: rgb, thermal: ir, transform: .identity, contours: true)!
        let bytes = ThermalRenderer.bgraBytes(from: overlay)!
        let w = overlay.width, h = overlay.height
        let background = ((h / 4) * w + w / 2) * 4
        precondition(bytes[background] < 5 && bytes[background+1] < 5 && bytes[background+2] < 5,
                     "Contour tint must preserve transparent non-edge regions")
        var pink = 0, cyan = 0
        for y in h/2-18..<h/2+18 { for x in w/4-18..<w/4+18 {
            let i = (y*w+x)*4
            if bytes[i+2] > 100 && bytes[i] > 70 && bytes[i+1] < 160 { pink += 1 }
            let j = (y*w+x+w/2)*4
            if bytes[j+1] > 100 && bytes[j] > 70 && bytes[j+2] < 80 { cyan += 1 }
        }}
        precondition(pink > 5 && cyan > 5, "RGB and IR contours must remain distinguishable")
        for angle in [0.0, 37, 90, 180, -90] { for mirror in [false, true] {
            let display = MotionAlignment.orientedPreview(rgb, degrees: angle, mirrored: mirror)!
            let snapshot = PlaneSnapshot(rgb: rgb, rgbDisplay: display, thermal: ir, rotation: .upsideDown,
                rgbAngle: angle, rgbMirror: mirror, generation: 0, deviceID: "", arrivalDeltaMS: 0)
            let p = CGPoint(x: 0.27, y: 0.61), radians = angle * .pi / 180
            let x = (p.x - 0.5) * Double(rgb.width) * (mirror ? -1 : 1), y = (p.y - 0.5) * Double(rgb.height)
            let visible = CGPoint(x: 0.5 + (cos(radians)*x - sin(radians)*y) / Double(display.width),
                                  y: 0.5 + (sin(radians)*x + cos(radians)*y) / Double(display.height))
            let result = snapshot.nativeRGB(visible)
            precondition(hypot(result.x-p.x, result.y-p.y) < 1e-10)
        }}
        print("PASS: contour colours/transparency and frozen-point mapping through independent RGB rotation/mirror.")
    }
}
