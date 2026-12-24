import Foundation

/// Turns a raw T2S+ frame into per-pixel temperatures.
///
/// Ported from irpythermal.py (github.com/diminDDL/IR-Py-Thermal, GPLv3),
/// which reverse-engineered this camera family's radiometry. The model uses
/// the unit's own factory calibration constants (cal00..cal05), read out of
/// the 4 metadata rows the sensor appends below each image.
///
/// Two things that model needs, both learned the hard way with the Python
/// prototype:
///   * Emissivity and friends must actually be committed to the camera (see
///     UVCControl.saveParameters) or they sit at a bogus default (0.02) and
///     the table comes out full of NaN.
///   * `shutterOffset` corrects the V2 hardware's unusable shutter-temperature
///     register, which the upstream library gave up on ("left that as hard
///     coded room temperature"). It's solved for against a known reference
///     temperature -- see Calibrator.
struct ThermalDecoder {

    /// The camera has two measurement ranges, and they are not just a clamp:
    /// each reports different calibration metadata and needs different
    /// corrections. Decoding a frame with the wrong one assumed gives
    /// confidently wrong temperatures -- measured on this unit, a room read
    /// 23.6-26.4C in the normal range and 77-189C in the high range with the
    /// normal-range maths applied.
    enum Range {
        /// -20 to 120C.
        case normal
        /// -20 to 450C.
        case high

        /// Applied to cal00 when building the table offset.
        var appliesCal00Correction: Bool { self == .normal }

        /// No correction until one is measured.
        ///
        /// Upstream's high-range figure of 0.1 is marked unverified there, and
        /// two attempts to estimate a better one from scene spans gave 0.039
        /// and then 1.26 -- an order of magnitude apart, because each was
        /// comparing different scenes. The factor is not guessable from the
        /// outside, so the default applies none and the app says plainly that
        /// high-range readings are invalid until two references are measured.
        /// An obviously wrong number is safer than a plausible wrong one.
        var defaultScale: Double { 1.0 }
        var defaultBias: Double { 0.0 }
    }

    static let zeroC = 273.15
    /// Table covers the sensor's 14-bit raw range.
    static let tableSize = 16384

    struct Metadata {
        var fpaRaw: UInt16
        var shutterRaw: UInt16
        var cal00: Double
        var cal01: Double
        var cal02: Double
        var cal03: Double
        var cal04: Double
        var cal05: Double
        var correction: Double
        var reflectedTemp: Double
        var airTemp: Double
        var humidity: Double
        var emissivity: Double
        var distance: Double

        var fpaC: Double { 20 - (Double(fpaRaw) - fpaOffset) / fpaDivisor }

        // A successful USB transfer alone does not confirm a firmware commit.
        var parameterError: String? {
            guard abs(emissivity - 0.95) < 0.001 else {
                return String(format: "Camera reports emissivity %.3f, expected 0.95.", emissivity)
            }
            guard distance == 1, abs(airTemp - 20) < 0.1, abs(reflectedTemp - 20) < 0.1 else {
                return String(format: "Camera reports %.0f m, air %.1f°C, reflected %.1f°C. Expected 1 m and 20°C.", distance, airTemp, reflectedTemp)
            }
            return nil
        }
    }

    /// Layout constants for the 256-wide sensor, from irpythermal's
    /// init_parameters()/info() for width == 256.
    private static let amountPixels = 256
    private static let fpaOffset = 8617.0
    private static let fpaDivisor = 37.682
    private static let cal00Offset = 170.0
    /// Zero scene-to-shutter contrast in the same count space as the LUT.
    static func shutterLevel(meta: Metadata, range: Range) -> Double {
        meta.cal00 - (range.appliesCal00Correction ? cal00Offset : 0)
    }

    private static var userArea: Int { amountPixels + 127 }

    private static func readU16(_ raw: [UInt16], _ index: Int) -> UInt16 {
        (index >= 0 && index < raw.count) ? raw[index] : 0
    }

    /// The metadata rows store some values as little-endian float32 spread
    /// across two consecutive u16 slots.
    private static func readF32(_ raw: [UInt16], _ index: Int) -> Double {
        guard index >= 0, index + 1 < raw.count else { return 0 }
        let bits = UInt32(raw[index]) | (UInt32(raw[index + 1]) << 16)
        return Double(Float(bitPattern: bits))
    }

    static func metadata(from raw: [UInt16]) -> Metadata {
        let base = ThermalCapture.width * ThermalCapture.imageHeight
        return Metadata(
            fpaRaw: readU16(raw, base + 1),
            shutterRaw: readU16(raw, base + amountPixels + 1),
            cal00: Double(readU16(raw, base + amountPixels)),
            cal01: readF32(raw, base + amountPixels + 3),
            cal02: readF32(raw, base + amountPixels + 5),
            cal03: readF32(raw, base + amountPixels + 7),
            cal04: readF32(raw, base + amountPixels + 9),
            cal05: readF32(raw, base + amountPixels + 11),
            correction: readF32(raw, base + userArea),
            reflectedTemp: readF32(raw, base + userArea + 2),
            airTemp: readF32(raw, base + userArea + 4),
            humidity: readF32(raw, base + userArea + 6),
            emissivity: readF32(raw, base + userArea + 8),
            distance: Double(readU16(raw, base + userArea + 10))
        )
    }

    /// Complete the factory quadratic around the shutter reference.
    /// The squared distance from its vertex varies linearly with ADC count.
    private struct SensorResponse {
        let referenceCount: Double
        let squaredReference: Double
        let slope: Double
        let vertexKelvin: Double

        init?(_ m: Metadata, range: Range, shutterOffset: Double) {
            let fpa = m.fpaC
            let shutter = shutterOffset + (range == .normal ? fpa : 0)
            let vertex = -0.5 * m.cal02 / m.cal01
            let delta = shutter - vertex
            referenceCount = shutterLevel(meta: m, range: range)
            squaredReference = delta * delta
            slope = ((m.cal03 * fpa + m.cal04) * fpa + m.cal05) / m.cal01
            vertexKelvin = zeroC + vertex
            guard squaredReference.isFinite, slope.isFinite, vertexKelvin.isFinite else { return nil }
        }

        func apparentKelvin(at count: Int) -> Double {
            let contrast = Double(count) - referenceCount
            // Preserve the camera model's mirrored branch below the vertex.
            return vertexKelvin + abs(squaredReference + contrast * slope).squareRoot()
        }
    }

    /// Radiance in units proportional to K⁴. Only the object term varies per pixel.
    private struct OpticalPath {
        let background: Double
        let transmission: Double
        let distanceCorrection: Double

        init?(_ m: Metadata, emissivity: Double) {
            let metres = min(m.distance, 20)
            let air = m.airTemp
            let logWater = 1.5587 + air * (0.06939 + air * (-2.7816e-4 + air * 6.8455e-7))
            let moisture = (m.humidity * exp(logWater)).squareRoot()
            let length = metres.squareRoot()
            let near = exp(length * (0.002276 * moisture - 0.006569))
            let far = exp(length * (0.00667 * moisture - 0.01262))
            let atmosphere = 1.9 * near - 0.9 * far

            transmission = emissivity * atmosphere
            background = (1 - atmosphere) * Self.radiance(air + zeroC)
                + atmosphere * (1 - emissivity) * Self.radiance(m.reflectedTemp + zeroC)
            distanceCorrection = 0.0085 * metres - 0.01125
            guard transmission.isFinite, transmission > 0, background.isFinite else { return nil }
        }

        private static func radiance(_ kelvin: Double) -> Double {
            let squared = kelvin * kelvin
            return squared * squared
        }

        func objectCelsius(apparentKelvin: Double) -> Double {
            let energy = (Self.radiance(apparentKelvin) - background) / transmission
            guard energy.isFinite, energy > 0 else { return .nan }
            return energy.squareRoot().squareRoot() - zeroC
        }
    }

    /// Lookup table mapping raw sensor count -> temperature in Celsius.
    /// Index it with the (NUC-corrected) pixel value.
    /// `emissivity` overrides the camera-wide value, for measuring a patch of a
    /// different material without disturbing the rest of the frame. The
    /// override is applied host-side only -- the camera keeps its own setting.
    /// Returns nil when the model cannot be evaluated for this frame.
    ///
    /// This happens for real: the first frames after opening the device, and
    /// frames caught mid-shutter, carry metadata with cal01 or emissivity at
    /// zero. Previously such a frame yielded an all-zero table, so the whole
    /// image read as 0C and those zeros leaked into the min/max markers, the
    /// CSV export and the trend history. Callers must skip the frame instead.
    static func temperatureTable(meta: Metadata, shutterOffset: Double, userOffset: Double = 0,
                                 emissivity: Double? = nil,
                                 range: Range = .normal,
                                 scale: Double = 1.0, bias: Double = 0.0) -> [Double]? {
        let emis = emissivity ?? meta.emissivity
        // Reject broken metadata before doing arithmetic. NaN comparisons do
        // not behave like zero checks, and used to produce plausible numbers
        // or an artificial absolute-zero floor instead of a missing reading.
        guard [meta.cal00, meta.cal01, meta.cal02, meta.cal03, meta.cal04, meta.cal05,
               meta.correction, meta.reflectedTemp, meta.airTemp, meta.humidity,
               meta.distance, emis, shutterOffset, userOffset, scale, bias]
                .allSatisfy({ $0.isFinite }),
              meta.cal01 != 0, emis > 0, emis <= 1,
              meta.humidity >= 0, meta.humidity <= 1, meta.distance >= 0,
              meta.airTemp > -zeroC, meta.reflectedTemp > -zeroC,
              scale > 0 else { return nil }
        guard let sensor = SensorResponse(meta, range: range, shutterOffset: shutterOffset),
              let path = OpticalPath(meta, emissivity: emis) else { return nil }

        // Preserve invalid counts as NaN so callers can reject individual readings.
        return (0..<tableSize).map { count in
            let object = path.objectCelsius(apparentKelvin: sensor.apparentKelvin(at: count))
            let corrected = object + path.distanceCorrection * (object - meta.airTemp) + meta.correction
            return scale * corrected + bias + userOffset
        }
    }
}
