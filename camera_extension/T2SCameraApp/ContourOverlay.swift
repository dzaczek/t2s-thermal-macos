import CoreGraphics

/// Fine detail of the ordinary camera's picture, for drawing over the thermal
/// image: transparent where nothing changes, white and black along edges, so
/// it leaves the thermal colours alone elsewhere and shows on light and dark
/// palettes alike. Equals a hard-light blend of a high-pass picture, which
/// CoreGraphics is too slow at for live video.
enum ContourOverlay {
    private static let radius = 3
    private static let gain = 3.0
    /// Grey levels ignored as RGB sensor noise.
    private static let floor = 3.0

    /// `draw` places the RGB picture; whatever it leaves empty stays empty.
    static func layer(width: Int, height: Int, draw: (CGContext) -> Bool) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              draw(ctx), let data = ctx.data else { return nil }
        let count = width * height
        let px = data.bindMemory(to: UInt8.self, capacity: count * 4)
        var grey = [Double](repeating: 0, count: count)
        var inside = grey
        for i in 0..<count where px[i * 4 + 3] == 255 {
            grey[i] = (Double(px[i * 4]) * 77 + Double(px[i * 4 + 1]) * 150 + Double(px[i * 4 + 2]) * 29) / 256
            inside[i] = 1
        }
        // Averaging only pixels the RGB picture covers: its border would
        // otherwise look like the strongest edge in the scene.
        let sums = BoxFilter.sum(grey, width: width, height: height, radius: radius)
        let counts = BoxFilter.sum(inside, width: width, height: height, radius: radius)
        for i in 0..<count {
            let detail = inside[i] == 1 ? grey[i] - sums[i] / counts[i] : 0
            let strength = abs(detail) - floor
            guard strength > 0 else {
                px[i * 4] = 0; px[i * 4 + 1] = 0; px[i * 4 + 2] = 0; px[i * 4 + 3] = 0
                continue
            }
            let opacity = UInt8(min(255, strength * gain * 2))
            let value = detail < 0 ? 0 : opacity // premultiplied black or white
            px[i * 4] = value; px[i * 4 + 1] = value; px[i * 4 + 2] = value; px[i * 4 + 3] = opacity
        }
        return ctx.makeImage()
    }
}
