import Foundation

/// Independent transfer functions and synthetic sensor frames. No camera required.
enum EmpiricalChecks {
    typealias Model = EmpiricalRadiometry

    private static func point(_ x: Double, _ t: Double) -> Model.Point {
        .init(signal: x, celsius: t, fpa: 25)
    }

    static func run() throws {
        checkWindow()
        let samples = [point(-99.75, 0), point(0.25, 20), point(100.25, 40),
                       point(-49.75, 10), point(50.25, 30)]
        let model = try Model(validating: samples, high: false, referenceFPA: 25)
        let x = (0...800).map { Double($0) / 4 - 99.75 }
        let decoded = model.decode(x, fpa: 25)!
        precondition(decoded.missing == 0)
        for i in x.indices {
            CalibrationChecks.close(decoded.temperatures[i], Double(i) / 20, "signed empirical lookup")
        }
        precondition(model.decode([0], fpa: 26.1) == nil)
        precondition(model.decode([0], fpa: .nan) == nil)
        let holes = model.decode([-100, .infinity, -99.75, .nan, 100.25, 101], fpa: 25)!
        precondition(holes.missing == 4 && holes.temperatures.filter(\.isFinite) == [0, 40])
        let extremes = ThermalProcessor.extremes(holes.temperatures)
        precondition(extremes.minIndex == 2 && extremes.maxIndex == 4)
        let normalized = ThermalProcessor.normalize(holes.temperatures, from: 0, to: 40)
        precondition(normalized == [0, 0, 0, 0, 255, 0])

        func rejected(_ points: [Model.Point], reference: Double = 25) -> Bool {
            (try? Model(validating: points, high: false, referenceFPA: reference)) == nil
        }
        precondition(rejected([]) && rejected(samples, reference: 26.01))
        for bad in [point(-49.75, 14), point(0.25, 10), point(-84.75, 3),
                    point(.nan, 10), point(-49.75, .infinity)] {
            var invalid = samples
            invalid[3] = bad
            precondition(rejected(invalid))
        }
        precondition(rejected([point(0, 0), point(1000, 50), point(2000, 100),
                               point(60, 3), point(1940, 97)]))
        var noisy = samples
        noisy[0].signalSpread = 12
        precondition(rejected(noisy))
        var warm = samples
        warm[0].maxFPA = 25.8
        let drift = try Model(validating: warm, high: false, referenceFPA: 25)
        precondition(drift.decode([0], fpa: 24.5) == nil)
        let high = [point(-500, 0), point(0, 200), point(500, 400), point(-250, 100), point(250, 300)]
        precondition(rejected(high))
        let highModel = try Model(validating: high, high: true, referenceFPA: 25)
        precondition(highModel.decode([250], fpa: 25)!.temperatures == [300])

        let bent = [samples[0], point(0.25, 20), point(100.25, 60), point(-49.75, 9), point(50.25, 38)]
        let fit = try Model(validating: bent, high: false, referenceFPA: 25)
        let curve = fit.decode(x, fpa: 25)!.temperatures
        precondition(zip(curve, curve.dropFirst()).allSatisfy { $0 < $1 })
        for (i, sample) in bent.enumerated() {
            let error = curve[Int((sample.signal + 99.75) * 4)] - sample.celsius
            CalibrationChecks.close(error, i < 3 ? 0 : fit.checkErrors[i - 3], "fractional anchor or check")
        }
        checkMaskedFrame(model)
        try checkNonlinearResponse()
        print("PASS: empirical drift, signed counts, fractional anchors, saturation, partial frames and check placement.")
    }

    private static func checkWindow() {
        var window = Model.Window()
        for i in 1...15 {
            window.append(time: Double(i) / 25, signal: i == 3 ? 999 : -99.75, fpa: 25)
        }
        let a = window.sample(at: 0.65, celsius: 0)!
        precondition(a.signal == -99.75 && window.sample(at: 2, celsius: 0) == nil)
        window.append(time: 0.64, signal: 999, fpa: 25)
        precondition(window.sample(at: 0.65, celsius: 0) == nil)
        for mode in 0...4 {
            var target = Model.Window()
            for i in 1...15 {
                var patch = [Double](repeating: 10, count: 81)
                switch mode {
                case 0: patch[40] = 11
                case 1: for j in 0..<36 { patch[j] = 100 }
                case 2: if i == 15 { patch = patch.map { $0 + 100 } }
                case 3: if i == 10 { patch[40] = .nan }
                default: break
                }
                target.observe(patch, width: 9, height: 9, time: Double(i) / 25,
                               fpa: mode == 4 && i == 7 ? 33 : 25)
            }
            let value = target.sample(at: 0.61, celsius: 30)
            if mode == 0 { precondition(value?.signal == 10) }
            else { precondition(value == nil) }
        }
    }

    private static func checkMaskedFrame(_ model: Model) {
        let w = 256, h = 192, n = w * h
        let camera = Calibration()
        let reference = [UInt16](repeating: 8000, count: n)
        precondition(camera.empiricalSignal(reference) == nil)
        _ = camera.buildReference(from: [reference])
        let index = h / 2 * w + w / 2
        for turn in ImageRotation.allCases {
            var raw = [UInt16](repeating: 7950, count: n)
            raw[index] = 16383
            let signed = camera.empiricalSignal(raw)!
            let input = turn.apply(signed, width: w, height: h)
            let frame = model.decode(input, fpa: 25)!
            precondition(frame.missing == 25, "Saturation affects only its 5x5 filter neighbourhood")
            let size = turn.size(width: w, height: h)
            let valid = Measurement(id: 1, kind: .area, x: 1, y: 1, w: 10, h: 10)
            let result = MeasurementEngine.evaluate(valid, temps: frame.temperatures,
                                                    width: size.width, height: size.height)
            CalibrationChecks.close(result.average, 9.95, "Unrelated area must remain measurable")
            let all = Measurement(id: 2, kind: .area, x: 0, y: 0, w: size.width, h: size.height)
            precondition(!MeasurementEngine.evaluate(all, temps: frame.temperatures,
                                                      width: size.width, height: size.height).average.isFinite)
        }
        var field = [Double](repeating: 0, count: n)
        field[0] = 101
        let result = model.decode(field, fpa: 25)!
        precondition(result.missing == 1 && result.temperatures[0].isNaN)
        precondition(result.temperatures.dropFirst().allSatisfy(\.isFinite))
    }

    private static func checkNonlinearResponse() throws {
        // An independent synthetic response. Only the five reference points enter the fit.
        func signal(_ t: Double) -> Double { 10 * t + 0.04 * t * t - 250 }
        let samples = [0.0, 30, 60, 15, 45].map { point(signal($0), $0) }
        let model = try Model(validating: samples, high: false, referenceFPA: 25)
        let truth = (0...600).map { Double($0) / 10 }
        let result = model.decode(truth.map(signal), fpa: 25)!
        let error = zip(result.temperatures, truth).map { abs($0 - $1) }.max()!
        precondition(result.missing == 0 && error < 1)
        // Same FPA, different signal offset. Passing two checks does not
        // guarantee that a later change of setup can be detected.
        let shifted = model.decode([signal(30) + 40], fpa: 25)!.temperatures[0] - 30
        precondition(shifted > 2)
        let observedError = try model.verificationError(for: point(signal(30) + 40, 30))
        CalibrationChecks.close(observedError, shifted, "independent verification must expose unmodelled offset")
        precondition((try? model.verificationError(for: point(2000, 30))) == nil)
        precondition((try? model.verificationError(for: point(signal(30), 90))) == nil)
        let unchanged = try model.verificationError(for: point(signal(30), 30))
        CalibrationChecks.close(unchanged, 0, "verification must not change the fit")
        print(String(format: "Synthetic quadratic 0…60°C, worst %.3f°C. Unmodelled +40 counts at 30°C, error %+.3f°C.", error, shifted))
    }
}
