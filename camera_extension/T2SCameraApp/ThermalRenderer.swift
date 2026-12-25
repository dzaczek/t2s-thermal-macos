import Foundation
import CoreGraphics
import AppKit

/// Draws a finished thermal frame: false-coloured image, min/max/centre
/// markers, and the temperature scale bar.
///
/// One render feeds both the on-screen view and the virtual camera, so what
/// a Teams participant sees is exactly what's in the window.
struct ThermalRenderer {

    /// Sensor pixels per rendered pixel. The frame is rendered at twice the
    /// size it is shown at, because this same image is what the virtual camera
    /// publishes: a video-call client scales the feed up to its tile, and at
    /// the old 858x576 that turned the readouts into mush.
    static let scale = 6
    static let barWidth = 180
    static var outputWidth: Int { ThermalCapture.width * scale + barWidth }
    static var outputHeight: Int { ThermalCapture.imageHeight * scale }
    /// The part of the frame the sensor image goes in; the scale bar owns the
    /// rest. Fixed, whichever way the image is turned -- the virtual camera
    /// publishes this frame and its size is agreed with the extension.
    static var imageAreaWidth: Int { ThermalCapture.width * scale }

    /// Where the sensor image sits inside that area, and how big a sensor
    /// pixel is there.
    ///
    /// Turned a quarter, the image is portrait and cannot fill a landscape
    /// frame: it is scaled to fit and centred, with bars either side. Every
    /// overlay is placed through here, so markers, boxes and lines follow the
    /// picture instead of having to be adjusted one by one.
    struct Layout {
        var imgW: Int, imgH: Int
        var pixel: CGFloat
        var origin: CGPoint

        var rect: CGRect {
            CGRect(x: origin.x, y: origin.y,
                   width: CGFloat(imgW) * pixel, height: CGFloat(imgH) * pixel)
        }
        /// Sensor rows run top-down; CoreGraphics is bottom-up.
        func point(x: Int, y: Int) -> CGPoint {
            CGPoint(x: origin.x + CGFloat(x) * pixel,
                    y: origin.y + CGFloat(imgH - y) * pixel)
        }
        func point(index: Int) -> CGPoint {
            point(x: index % imgW, y: index / imgW)
        }
        func centre(x: Int, y: Int) -> CGPoint {
            CGPoint(x: origin.x + (CGFloat(x) + 0.5) * pixel,
                    y: origin.y + (CGFloat(imgH - 1 - y) + 0.5) * pixel)
        }
        /// The box covering a span of pixels, both ends included.
        func box(x0: Int, y0: Int, x1: Int, y1: Int) -> CGRect {
            CGRect(x: origin.x + CGFloat(x0) * pixel,
                   y: origin.y + CGFloat(imgH - 1 - y1) * pixel,
                   width: CGFloat(x1 - x0 + 1) * pixel,
                   height: CGFloat(y1 - y0 + 1) * pixel)
        }
    }

    static func layout(imgW: Int, imgH: Int) -> Layout {
        let areaW = CGFloat(imageAreaWidth), areaH = CGFloat(outputHeight)
        let pixel = min(areaW / CGFloat(imgW), areaH / CGFloat(imgH))
        return Layout(imgW: imgW, imgH: imgH, pixel: pixel,
                      origin: CGPoint(x: (areaW - CGFloat(imgW) * pixel) / 2,
                                      y: (areaH - CGFloat(imgH) * pixel) / 2))
    }

    /// The window shows the render downscaled by this much; downsampling is
    /// sharp, so the on-screen view loses nothing.
    static let displayScale = 2
    static var displayWidth: Int { outputWidth / displayScale }
    static var displayHeight: Int { outputHeight / displayScale }

    /// Overlay scaling: text, strokes and marker sizes. Deliberately larger
    /// than `displayScale`, so the readouts take up more of the frame than
    /// they used to -- in a small video tile the old ones were unreadable
    /// however sharp they were.
    private static let ui: CGFloat = 2.6
    private static func u(_ v: CGFloat) -> CGFloat { v * ui }

    struct Frame {
        var temperatures: [Double]      // per pixel, Celsius
        var normalized: [UInt8]         // per pixel, 0...255 for display
        /// Dimensions of those buffers. Not the sensor's: a quarter turn has
        /// already been applied to them by the time they get here.
        var imageWidth: Int = ThermalCapture.width
        var imageHeight: Int = ThermalCapture.imageHeight
        var extremes: ThermalProcessor.Extremes
        var centerTemp: Double
        var palette: Palette
        var calibrationNote: String
        /// Ends of the colour ramp, which are the frame's own extremes under
        /// auto-exposure but fixed values under manual level/span.
        var scaleMin: Double
        var scaleMax: Double
        var measurements: [(Measurement, MeasurementResult)] = []
        /// Recent values per object name, drawn as a sparkline beside each
        /// marker when inline plotting is on. Empty otherwise.
        var histories: [String: [Double]] = [:]
        /// Alarm thresholds: pixels above/below are painted a flat colour.
        var isothermAbove: Double?
        var isothermBelow: Double?
        var recordingNote: String?
        /// The three built-in markers are independently hideable: on a scene
        /// with user-placed objects they are mostly clutter, and the global
        /// max in particular tends to sit on a reflection.
        var showsMax = true
        var showsMin = true
        var showsCentre = true
        /// Areas that recently changed relative to the baseline.
        var changes: [ChangeDetector.Region] = []
        /// Tracked objects whose target was not found in this frame. They are
        /// still drawn, marked, where they were last seen.
        var lostTracks: Set<String> = []
        var rgbImage: CGImage?
        var rgbAlignment = RGBAlignment()
        var fusionNote = ""
        /// Local contrast was raised, so colours no longer match the scale bar exactly.
        var detailEnhanced = false
        /// Set when colours are not spread evenly over the scale.
        var toneCurve: ToneCurve?
        /// Set in the Building workspace only.
        var building: BuildingAnalysis?
        /// Drawn instead of `normalized` when present.
        var upscaled: SuperResolution.Picture?
        /// Result of `contourLayer(for:)` when it was made ahead of time.
        var contours: CGImage?

        /// Marked areas stand out only on grey.
        var shownPalette: Palette { building?.bands.isEmpty == false ? .whiteHot : palette }

        /// Temperature drawn with palette position `level`, 0...1.
        func temperature(at level: Double) -> Double {
            let level = building?.reversesColours == true ? 1 - level : level
            return scaleMin + (toneCurve?.fraction(level) ?? level) * (scaleMax - scaleMin)
        }
        /// Difference from the chosen reference, per object name.
        var comparisons: [String: TemperatureComparison.Reading] = [:]
        /// The live sensor image is available while temperature readings are suspended.
        var isSignalPreview = false
    }

    private static let alarmHot = NSColor(calibratedRed: 1.0, green: 0.15, blue: 0.15, alpha: 1)
    private static let alarmCold = NSColor(calibratedRed: 0.2, green: 0.6, blue: 1.0, alpha: 1)

    static func render(_ frame: Frame) -> CGImage? {
        let w = outputWidth, h = outputHeight
        let imgW = frame.imageWidth, imgH = frame.imageHeight
        guard frame.isSignalPreview || frame.temperatures.count >= imgW * imgH,
              frame.normalized.count >= imgW * imgH else { return nil }
        let place = layout(imgW: imgW, imgH: imgH)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                      | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }

        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let hasRGB = frame.rgbImage.map { [1, 2].contains(frame.rgbAlignment.mode) && drawRGB($0, alignment: frame.rgbAlignment, place: place, in: ctx) } ?? false

        // Thermal image, upscaled.
        let lut = frame.shownPalette.lut
        let bands = frame.building?.bands ?? []
        let upscaled = frame.upscaled.flatMap { $0.pixels.count == imgW * imgH * 4 ? $0 : nil }
        let shown = upscaled?.pixels ?? frame.normalized
        let factor = upscaled == nil ? 1 : 2
        let picW = imgW * factor, picH = imgH * factor
        var rgba = [UInt8](repeating: 255, count: picW * picH * 4)
        let hot = rgbComponents(alarmHot), cold = rgbComponents(alarmCold)
        for i in 0..<(picW * picH) {
            // Thresholds always use the measured pixel, not the enlarged picture.
            let t = frame.isSignalPreview ? .nan
                : frame.temperatures[factor == 1 ? i : (i / picW / 2) * imgW + (i % picW) / 2]
            if !frame.isSignalPreview && !t.isFinite {
                // Hatch outside the measured span independently of the palette,
                // thresholds and building bands. Never paint invalid data as cold.
                let stripe: UInt8 = ((i / picW + i % picW) / factor) % 6 < 2 ? 145 : 40
                rgba[i * 4] = stripe
                rgba[i * 4 + 1] = stripe
                rgba[i * 4 + 2] = stripe
                continue
            }
            if let above = frame.isothermAbove, t >= above {
                rgba[i * 4 + 0] = hot.0; rgba[i * 4 + 1] = hot.1; rgba[i * 4 + 2] = hot.2
                continue
            }
            if let below = frame.isothermBelow, t <= below {
                rgba[i * 4 + 0] = cold.0; rgba[i * 4 + 1] = cold.1; rgba[i * 4 + 2] = cold.2
                continue
            }
            if !bands.isEmpty, let band = bands.first(where: { t < $0.limit }) {
                rgba[i * 4 + 0] = band.colour.0; rgba[i * 4 + 1] = band.colour.1; rgba[i * 4 + 2] = band.colour.2
                continue
            }
            let v = Int(shown[i])
            rgba[i * 4 + 0] = lut[v * 3 + 0]
            rgba[i * 4 + 1] = lut[v * 3 + 1]
            rgba[i * 4 + 2] = lut[v * 3 + 2]
        }
        if let provider = CGDataProvider(data: Data(rgba) as CFData),
           let thermal = CGImage(width: picW, height: picH, bitsPerComponent: 8,
                                 bitsPerPixel: 32, bytesPerRow: picW * 4,
                                 space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                 provider: provider, decode: nil,
                                 shouldInterpolate: true, intent: .defaultIntent) {
            ctx.interpolationQuality = .high
            if hasRGB {
                ctx.setAlpha(frame.rgbAlignment.mode == 1 ? 0 : frame.rgbAlignment.alpha)
            }
            ctx.draw(thermal, in: place.rect)
            ctx.setAlpha(1)
        }
        if let contours = frame.contours ?? contourLayer(for: frame) {
            ctx.saveGState()
            ctx.setAlpha(frame.rgbAlignment.alpha)
            ctx.interpolationQuality = .low
            ctx.draw(contours, in: CGRect(x: 0, y: 0, width: imageAreaWidth, height: outputHeight))
            ctx.restoreGState()
        }

        var buildingNote = ""
        if let building = frame.building {
            if building.shown != .picture { buildingNote = building.note }
            if building.showsIsotherms {
                let lines = BuildingAnalysis.isotherms(frame.temperatures, width: imgW, height: imgH, step: building.isothermStep)
                drawIsotherms(lines.path, place: place, in: ctx)
                buildingNote = (buildingNote.isEmpty ? building.note : buildingNote) + String(format: " · LINES EVERY %g °C", lines.step)
            }
        }

        if !frame.isSignalPreview {
            drawScaleBar(ctx, frame: frame, x: imageAreaWidth, width: barWidth, height: h)
        }

        // Markers. Pixel rows run top-down; CoreGraphics is bottom-up.
        let canvas = CGSize(width: CGFloat(imageAreaWidth), height: CGFloat(h))
        let maxPt = place.point(index: frame.extremes.maxIndex)
        let minPt = place.point(index: frame.extremes.minIndex)
        let centerPt = place.point(x: imgW / 2, y: imgH / 2)
        if frame.showsMax {
            marker(ctx, at: maxPt, color: .systemRed,
                   label: String(format: "%.1fC", frame.extremes.maxValue), bounds: canvas)
        }
        if frame.showsMin {
            marker(ctx, at: minPt, color: .systemBlue,
                   label: String(format: "%.1fC", frame.extremes.minValue), bounds: canvas)
        }
        if frame.showsCentre && (frame.isSignalPreview || frame.centerTemp.isFinite) {
            let label = frame.isSignalPreview ? "" : String(format: "%.1fC", frame.centerTemp)
            marker(ctx, at: centerPt, color: .white, label: label, bounds: canvas)
        }

        drawChanges(ctx, frame: frame, place: place)
        drawMeasurements(ctx, frame: frame, place: place)

        let hud = "\(frame.palette.displayName)   \(frame.calibrationNote)"
            + (frame.detailEnhanced ? "   DETAIL ENHANCED" : "")
            + (frame.toneCurve != nil ? "   AUTO CONTRAST" : "")
            + (upscaled.map { "   AI UPSCALED · \($0.network.displayName)" } ?? "")
        draw(text: hud, in: ctx, at: CGPoint(x: u(10), y: u(8)), size: u(13), color: .systemYellow)
        if !frame.fusionNote.isEmpty {
            draw(text: frame.fusionNote, in: ctx, at: CGPoint(x: u(10), y: u(28)), size: u(10), color: .white)
        }

        if !buildingNote.isEmpty {
            draw(text: buildingNote, in: ctx, at: CGPoint(x: u(10), y: u(frame.fusionNote.isEmpty ? 28 : 44)),
                 size: u(10), color: .white)
        }

        if let note = frame.recordingNote {
            let y = CGFloat(h) - u(22)
            ctx.setFillColor(NSColor.systemRed.cgColor)
            ctx.fillEllipse(in: CGRect(x: u(10), y: y + u(3), width: u(10), height: u(10)))
            draw(text: note, in: ctx, at: CGPoint(x: u(26), y: y), size: u(13), color: .white)
        }

        return ctx.makeImage()
    }

    private static func drawIsotherms(_ path: CGPath, place: Layout, in ctx: CGContext) {
        ctx.saveGState()
        ctx.clip(to: place.rect)
        ctx.translateBy(x: place.rect.minX, y: place.rect.maxY)
        ctx.scaleBy(x: place.pixel, y: -place.pixel)
        // Dark under light, to show on any palette.
        for (width, white, alpha) in [(u(1.8), 0.0, 0.45), (u(0.7), 1.0, 0.9)] {
            ctx.setLineWidth(width / place.pixel)
            ctx.setStrokeColor(CGColor(gray: white, alpha: alpha))
            ctx.addPath(path)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// Half size: edges of a 256-pixel sensor image do not need more, and this
    /// has to fit in the frame's time.
    static func contourLayer(for frame: Frame) -> CGImage? {
        guard frame.rgbAlignment.mode == 3, let image = frame.rgbImage else { return nil }
        let place = layout(imgW: frame.imageWidth, imgH: frame.imageHeight)
        return ContourOverlay.layer(width: imageAreaWidth / 2, height: outputHeight / 2, draw: {
            $0.scaleBy(x: 0.5, y: 0.5)
            return drawRGB(image, alignment: frame.rgbAlignment, place: place, in: $0, detail: 0.5)
        })
    }

    /// `detail` below 1 is for a context of that relative size: resampling to
    /// full quality would be thrown away there.
    private static func drawRGB(_ image: CGImage, alignment: RGBAlignment,
                                place: Layout, in ctx: CGContext, detail: CGFloat = 1) -> Bool {
        guard alignment.isValid else { return false }
        if let plane = alignment.plane {
            guard abs(Double(image.width) / Double(image.height) - plane.rgbAspect) < 0.01,
                  let warped = PlaneImages.warp(image, transform: plane.transform,
                      width: Int((place.rect.width * detail).rounded()), height: Int((place.rect.height * detail).rounded())) else { return false }
            ctx.saveGState(); ctx.clip(to: place.rect); ctx.draw(warped, in: place.rect); ctx.restoreGState()
            return true
        }
        ctx.saveGState()
        ctx.clip(to: place.rect)
        ctx.translateBy(x: place.rect.midX, y: place.rect.midY)
        // RGB mounting orientation is independent of the already-rotated IR
        // temperature buffer. Translation uses the displayed IR axes.
        ctx.translateBy(x: alignment.x * place.pixel, y: -alignment.y * place.pixel)
        ctx.rotate(by: -alignment.degrees * .pi / 180)
        let scale = min(CGFloat(ThermalCapture.width) / CGFloat(image.width),
                        CGFloat(ThermalCapture.imageHeight) / CGFloat(image.height)) * place.pixel * alignment.zoom
        ctx.scaleBy(x: alignment.mirrored ? -scale : scale, y: scale)
        ctx.interpolationQuality = detail < 1 ? .low : .high
        ctx.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2,
                                   width: CGFloat(image.width), height: CGFloat(image.height)))
        ctx.restoreGState()
        return true
    }

    /// Dashed outline around anything that just got hotter or colder, so a
    /// new spot reads differently from the solid boxes of placed objects.
    private static func drawChanges(_ ctx: CGContext, frame: Frame, place: Layout) {
        for r in frame.changes {
            let rect = place.box(x0: r.x0, y0: r.y0, x1: r.x1, y1: r.y1)
                .insetBy(dx: -u(3), dy: -u(3))
            let color: NSColor = r.isHot ? .systemRed : .systemCyan

            ctx.saveGState()
            ctx.setLineWidth(u(2.5))
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.75).cgColor)
            ctx.stroke(rect.insetBy(dx: -u(1), dy: -u(1)))
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineDash(phase: 0, lengths: [u(6), u(4)])
            ctx.stroke(rect)
            ctx.restoreGState()

            let label = String(format: "%@ %+.1fC", r.isHot ? "NEW HOT" : "NEW COLD", r.peakDelta)
            draw(text: label, in: ctx,
                 at: CGPoint(x: rect.minX, y: rect.minY - u(15)), size: u(11), color: color)
        }
    }

    private static func rgbComponents(_ color: NSColor) -> (UInt8, UInt8, UInt8) {
        (UInt8(color.redComponent * 255),
         UInt8(color.greenComponent * 255),
         UInt8(color.blueComponent * 255))
    }

    /// Draws each spot/area with its readout, plus a dot on where the hottest
    /// and coldest pixel inside an area actually sit -- an area average alone
    /// hides a hot spot in the corner, which is usually the thing you're
    /// looking for.
    private static func drawMeasurements(_ ctx: CGContext, frame: Frame, place: Layout) {
        for (m, r) in frame.measurements where m.kind == .line {
            drawLine(ctx, m: m, r: r, place: place, frame: frame)
        }
        for (m, r) in frame.measurements where m.kind != .line {
            let b = m.bounds(width: place.imgW, height: place.imgH)
            let rect = place.box(x0: b.x0, y0: b.y0, x1: b.x1, y1: b.y1)
            let track = trackColour(m, frame: frame)
            let colour = alarmColour(m, frame: frame) ?? track ?? .white

            ctx.saveGState()
            ctx.setLineWidth(u(2))
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.7).cgColor)
            ctx.stroke(rect.insetBy(dx: -u(1), dy: -u(1)))
            ctx.setStrokeColor(colour.cgColor)
            // A tracked object is drawn dashed while it is lost, so a marker
            // that has stopped following something is obvious at a glance
            // rather than looking like a perfectly good reading.
            if track != nil && frame.lostTracks.contains(m.name) {
                ctx.setLineDash(phase: 0, lengths: [u(6), u(4)])
            }
            ctx.stroke(rect)
            ctx.restoreGState()

            if m.kind == .area {
                drawMeasurementMarkers(ctx, r: r, place: place)
            }

            let label = m.kind == .spot
                ? String(format: "%@ %.1fC", m.name, r.average)
                : String(format: "%@ %.1f/%.1f/%.1fC", m.name, r.minValue, r.average, r.maxValue)
            let suffix = (m.emissivity.map { String(format: " e%.2f", $0) } ?? "")
                + comparisonSuffix(m, frame: frame) + trackSuffix(m, frame: frame)
            draw(text: label + suffix, in: ctx,
                 at: CGPoint(x: rect.minX, y: rect.maxY + u(3)), size: u(12),
                 color: colour)

            if let history = frame.histories[m.name], history.count > 1 {
                sparkline(ctx, values: history,
                          in: CGRect(x: rect.minX, y: rect.minY - u(34),
                                     width: u(96), height: u(30)))
            }
        }
    }

    /// A line profile: the line itself, its overall readout, and a marker on
    /// each of the N peaks found along it.
    private static func drawLine(_ ctx: CGContext, m: Measurement, r: MeasurementResult,
                                 place: Layout, frame: Frame) {
        let a = place.centre(x: m.x, y: m.y), b = place.centre(x: m.x2, y: m.y2)
        let track = trackColour(m, frame: frame)
        let colour = alarmColour(m, frame: frame) ?? track ?? .white

        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineWidth(u(3.5))
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.7).cgColor)
        ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
        ctx.setLineWidth(u(2))
        ctx.setStrokeColor(colour.cgColor)
        if track != nil && frame.lostTracks.contains(m.name) {
            ctx.setLineDash(phase: 0, lengths: [u(6), u(4)])
        }
        ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
        ctx.restoreGState()

        // End caps, so a line is distinguishable from an area's edge.
        for p in [a, b] {
            ctx.setFillColor(colour.cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x - u(3), y: p.y - u(3), width: u(6), height: u(6)))
        }

        drawMeasurementMarkers(ctx, r: r, place: place)

        let label = String(format: "%@ min %.1f  avg %.1f  med %.1f  max %.1fC",
                           m.name, r.minValue, r.average, r.median, r.maxValue)
            + comparisonSuffix(m, frame: frame) + trackSuffix(m, frame: frame)
        var ly = Swift.max(a.y, b.y) + u(4)
        if ly > place.rect.maxY - u(16) { ly = Swift.min(a.y, b.y) - u(16) }
        draw(text: label, in: ctx, at: CGPoint(x: Swift.min(a.x, b.x), y: ly),
             size: u(12), color: colour)
    }

    /// Shared overlay for live view, photos, recordings and virtual output.
    private static func drawMeasurementMarkers(_ ctx: CGContext, r: MeasurementResult, place: Layout) {
        var labels: [CGRect] = []
        for (marks, prefix, color, below) in [
            (r.maxima, "Max", NSColor.systemRed, false),
            (r.minima, "Min", NSColor.systemBlue, true),
            (r.extrema, "≈", NSColor.systemYellow, false)
        ] {
            for (rank, e) in marks.enumerated() {
                let p = place.centre(x: e.index % place.imgW, y: e.index / place.imgW)
                dot(ctx, at: p, color: color)
                let label = String(format: "%@%d %.1f", prefix, rank + 1, e.value)
                let fontSize = u(10)
                let size = (label as NSString).size(withAttributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .medium)])
                var positions: [CGRect] = []
                let verticalOffsets: [CGFloat] = below ? [-17, 5, -35, 23, -53, 41] : [5, -17, 23, -35, 41, -53]
                for dy in verticalOffsets {
                    for dx in [u(6), -size.width - u(10)] {
                        let x = max(place.rect.minX, min(p.x + dx, place.rect.maxX - size.width - u(4)))
                        let y = max(place.rect.minY, min(p.y + u(dy), place.rect.maxY - size.height - u(2)))
                        positions.append(CGRect(x: x, y: y, width: size.width + u(4), height: size.height + u(2)))
                    }
                }
                let box = positions.first { candidate in !labels.contains { $0.intersects(candidate) } } ?? positions[0]
                labels.append(box)
                ctx.setFillColor(NSColor.black.withAlphaComponent(0.65).cgColor)
                ctx.fill(box)
                draw(text: label, in: ctx, at: CGPoint(x: box.minX + u(2), y: box.minY + u(1)),
                     size: fontSize, color: .white)
            }
        }
    }

    /// Green while an object is following what it was placed on, amber once it
    /// has lost it and is sitting where it last saw it.
    private static func trackColour(_ m: Measurement, frame: Frame) -> NSColor? {
        guard m.tracked else { return nil }
        return frame.lostTracks.contains(m.name) ? .systemOrange : .systemGreen
    }

    private static func alarmColour(_ m: Measurement, frame: Frame) -> NSColor? {
        frame.comparisons[m.name]?.alarm == true ? .systemRed : nil
    }

    private static func comparisonSuffix(_ m: Measurement, frame: Frame) -> String {
        frame.comparisons[m.name].map { String(format: "  \u{0394}%+.1f", $0.delta) } ?? ""
    }

    private static func trackSuffix(_ m: Measurement, frame: Frame) -> String {
        guard m.tracked else { return "" }
        return frame.lostTracks.contains(m.name) ? "  track lost" : "  track"
    }

    /// Small trend plot beside a measurement, normalised to its own range so a
    /// fraction of a degree is still visible.
    private static func sparkline(_ ctx: CGContext, values: [Double], in rect: CGRect) {
        guard let lo = values.min(), let hi = values.max() else { return }
        let span = Swift.max(hi - lo, 0.2)

        ctx.setFillColor(NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.fill(rect)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.25).cgColor)
        ctx.setLineWidth(u(1))
        ctx.stroke(rect)

        ctx.setStrokeColor(NSColor.systemYellow.cgColor)
        ctx.setLineWidth(u(1.5))
        ctx.setLineJoin(.round)
        let inner = rect.insetBy(dx: u(3), dy: u(4))
        for (i, v) in values.enumerated() {
            let x = inner.minX + inner.width * CGFloat(i) / CGFloat(values.count - 1)
            let y = inner.minY + inner.height * CGFloat((v - lo) / span)
            if i == 0 { ctx.move(to: CGPoint(x: x, y: y)) }
            else { ctx.addLine(to: CGPoint(x: x, y: y)) }
        }
        ctx.strokePath()

        draw(text: String(format: "%.1f", hi), in: ctx,
             at: CGPoint(x: rect.maxX + u(2), y: rect.maxY - u(11)), size: u(9), color: .white)
        draw(text: String(format: "%.1f", lo), in: ctx,
             at: CGPoint(x: rect.maxX + u(2), y: rect.minY), size: u(9), color: .white)
    }

    private static func dot(_ ctx: CGContext, at p: CGPoint, color: NSColor) {
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fillEllipse(in: CGRect(x: p.x - u(3.5), y: p.y - u(3.5), width: u(7), height: u(7)))
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: CGRect(x: p.x - u(2.5), y: p.y - u(2.5), width: u(5), height: u(5)))
    }

    private static func drawScaleBar(_ ctx: CGContext, frame: Frame, x: Int, width: Int, height: Int) {
        let lut = frame.shownPalette.lut
        let building = frame.building.flatMap { $0.shown == .picture ? nil : $0 }
        let bands = building?.bands ?? []
        let barX = x + Int(u(10)), barW = Int(u(20))
        for y in 0..<height {
            // Top of the bar is the hot end.
            let t = 1.0 - Double(y) / Double(height - 1)
            let v = Int(max(0, min(255, t * 255)))
            ctx.setFillColor(red: CGFloat(lut[v * 3 + 0]) / 255.0,
                             green: CGFloat(lut[v * 3 + 1]) / 255.0,
                             blue: CGFloat(lut[v * 3 + 2]) / 255.0, alpha: 1)
            if !bands.isEmpty, let band = bands.first(where: { frame.temperature(at: t) < $0.limit }) {
                ctx.setFillColor(red: CGFloat(band.colour.0) / 255, green: CGFloat(band.colour.1) / 255,
                                 blue: CGFloat(band.colour.2) / 255, alpha: 1)
            }
            ctx.fill(CGRect(x: barX, y: height - 1 - y, width: barW, height: 1))
        }
        // Ends of the bar are the ends of the colour ramp, not the frame's
        // extremes -- under manual level/span those differ, and labelling the
        // bar with anything but the ramp makes the colours mean nothing.
        func label(_ level: Double) -> String {
            let value = frame.temperature(at: level)
            return building?.scaleLabel(value) ?? String(format: "%.1f", value)
        }
        draw(text: label(1), in: ctx,
             at: CGPoint(x: CGFloat(barX + barW) + u(4), y: CGFloat(height) - u(16)),
             size: u(11), color: .white)
        draw(text: label(0), in: ctx,
             at: CGPoint(x: CGFloat(barX + barW) + u(4), y: u(4)), size: u(11), color: .white)
        // Uneven colours: say what the ones in between stand for.
        if frame.toneCurve != nil || building != nil {
            for step in 1..<8 {
                let level = Double(step) / 8
                draw(text: label(level), in: ctx,
                     at: CGPoint(x: CGFloat(barX + barW) + u(4), y: CGFloat(height) * level - u(7)),
                     size: u(11), color: .white)
            }
        }
    }

    private static func marker(_ ctx: CGContext, at p: CGPoint, color: NSColor, label: String,
                               bounds: CGSize) {
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineWidth(u(2))
        ctx.strokeEllipse(in: CGRect(x: p.x - u(5), y: p.y - u(5), width: u(10), height: u(10)))
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: CGRect(x: p.x - u(4), y: p.y - u(4), width: u(8), height: u(8)))
        guard !label.isEmpty else { return }
        // Keep the readout inside the frame. A marker that lands near an edge
        // otherwise has its temperature clipped off -- and the hottest point,
        // which is the one you most want to read, is often at the very top.
        let size = label.size(withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: u(12), weight: .medium)])
        var tx = p.x + u(8)
        var ty = p.y + u(2)
        if tx + size.width > bounds.width - u(4) { tx = p.x - u(8) - size.width }
        ty = Swift.min(Swift.max(ty, u(2)), bounds.height - size.height - u(2))
        draw(text: label, in: ctx, at: CGPoint(x: tx, y: ty), size: u(12), color: .white)
    }

    private static func draw(text: String, in ctx: CGContext, at p: CGPoint,
                             size: CGFloat, color: NSColor) {
        let gc = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        let shadow = NSShadow()
        shadow.shadowColor = .black
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = .zero
        (text as NSString).draw(at: p, withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium),
            .foregroundColor: color,
            .shadow: shadow
        ])
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Packs a rendered frame as raw 32BGRA for the camera extension.
    static func bgraBytes(from image: CGImage) -> Data? {
        let w = image.width, h = image.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &buffer, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                      | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Data(buffer)
    }
}
