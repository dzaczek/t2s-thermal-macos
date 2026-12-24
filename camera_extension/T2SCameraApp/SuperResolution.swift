import CoreML
import Foundation

/// Doubles the thermal picture with a neural network. Like `DisplayEnhancer`,
/// it only affects what is drawn: the networks were trained on photographs, so
/// the detail they add is a guess and must never reach a measurement.
final class SuperResolution {
    enum Network: Int, CaseIterable {
        case off = 0, span, rlfn, swinIR

        var displayName: String { ["Off", "SPAN", "RLFN", "SwinIR-light"][rawValue] }
        /// Too slow for 25 frames a second.
        var photoOnly: Bool { self == .swinIR }
        var menuTitle: String { photoOnly ? displayName + " (photo only)" : displayName }
        fileprivate var resource: String { ["", "span", "rlfn", "swinir"][rawValue] }
    }

    struct Picture {
        /// Twice the width and height of the picture it was made from.
        var pixels: [UInt8]
        var network: Network
    }

    private struct Failure: LocalizedError { var errorDescription: String? { "unexpected model output" } }

    /// Grey levels. A block the network moves further than this has gone wrong,
    /// not gained detail: SPAN scatters black and white specks around very hard
    /// edges, as with a hot object on a narrow manual scale.
    private static let largestShift: Float = 8
    private static let width = ThermalCapture.width, height = ThermalCapture.imageHeight

    /// Called on the main queue.
    var onMessage: ((String) -> Void)?
    /// Chosen on the main queue, used on the capture queue.
    private let lock = NSLock()
    private var selected = Network.off
    private var model: MLModel?
    private let loading = DispatchQueue(label: "cat.sysop.t2scamera.upscale", qos: .userInitiated)

    var network: Network { lock.lock(); defer { lock.unlock() }; return selected }
    var isReady: Bool { lock.lock(); defer { lock.unlock() }; return model != nil }

    /// Loads in the background; the picture stays as it was until then.
    /// `folder` is for the checks, which have no app bundle.
    func select(_ network: Network, folder: URL? = Bundle.main.resourceURL) {
        lock.lock(); selected = network; model = nil; lock.unlock()
        guard network != .off else { return }
        loading.async { [weak self] in
            guard let self, self.network == network else { return }
            do {
                guard let url = folder?.appendingPathComponent(network.resource + ".mlmodelc") else { throw Failure() }
                let configuration = MLModelConfiguration()
                // Faster than the Neural Engine for all three, and preparing
                // SwinIR for the Neural Engine takes minutes.
                configuration.computeUnits = .cpuAndGPU
                let model = try MLModel(contentsOf: url, configuration: configuration)
                // The first run compiles shaders, up to several seconds.
                _ = try Self.predict([UInt8](repeating: 128, count: Self.width * Self.height), model)
                self.lock.lock()
                let current = self.selected == network
                if current { self.model = model }
                self.lock.unlock()
                if current {
                    self.report("AI upscaling ready: \(network.displayName)"
                                + (network.photoOnly ? ", for Save Photo only." : "."))
                }
            } catch { self.fail(network, error) }
        }
    }

    /// Live picture. The network runs on the GPU and RGB contours on the CPU;
    /// one after the other they would not fit in a frame.
    func apply(to frame: inout ThermalRenderer.Frame, rotation: ImageRotation) {
        guard isReady, !network.photoOnly else { return }
        let source = frame
        var picture: Picture?, contours: CGImage?
        DispatchQueue.concurrentPerform(iterations: 2) { part in
            if part == 0 { picture = process(source.normalized, rotation: rotation) }
            else { contours = ThermalRenderer.contourLayer(for: source) }
        }
        frame.upscaled = picture
        frame.contours = contours
    }

    /// `values` is the 0...255 picture as shown, already rotated. Returns nil
    /// when the normal picture should be used.
    func process(_ values: [UInt8], rotation: ImageRotation, photo: Bool = false) -> Picture? {
        lock.lock()
        let network = selected, model = model
        lock.unlock()
        guard let model, photo || !network.photoOnly, values.count == Self.width * Self.height else { return nil }
        // The networks have a fixed landscape input.
        let turned = rotation.size(width: Self.width, height: Self.height)
        let back = ImageRotation(rawValue: (4 - rotation.rawValue) % 4)!
        do {
            let large = try Self.predict(back.apply(values, width: turned.width, height: turned.height), model)
            return Picture(pixels: rotation.apply(large, width: Self.width * 2, height: Self.height * 2), network: network)
        } catch {
            fail(network, error)
            return nil
        }
    }

    private static func predict(_ values: [UInt8], _ model: MLModel) throws -> [UInt8] {
        let input = try MLMultiArray(shape: [1, 1, height as NSNumber, width as NSNumber], dataType: .float32)
        input.withUnsafeMutableBufferPointer(ofType: Float.self) { target, strides in
            for i in 0..<values.count { target[i / width * strides[2] + i % width] = Float(values[i]) / 255 }
        }
        let result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["grey": input]))
        let w = width * 2, h = height * 2
        guard let output = result.featureValue(for: "upscaled")?.multiArrayValue, output.dataType == .float32,
              output.shape == [1, 1, h as NSNumber, w as NSNumber], output.strides[3] == 1 else { throw Failure() }
        let stride = output.strides[2].intValue
        var pixels = [UInt8](repeating: 0, count: w * h)
        var finite = true
        output.withUnsafeBufferPointer(ofType: Float.self) { source in
            for y in 0..<height {
                for x in 0..<width {
                    // Shift each 2x2 block so its mean is the original pixel:
                    // the network may add detail, not change the colour.
                    let a = (y * 2) * stride + x * 2, b = a + stride
                    let block = (source[a], source[a + 1], source[b], source[b + 1])
                    let shift = Float(values[y * width + x]) - (block.0 + block.1 + block.2 + block.3) * 255 / 4
                    guard shift.isFinite else { finite = false; return }
                    let i = (y * 2) * w + x * 2
                    guard abs(shift) <= largestShift else {
                        let original = values[y * width + x]
                        pixels[i] = original; pixels[i + 1] = original
                        pixels[i + w] = original; pixels[i + w + 1] = original
                        continue
                    }
                    func level(_ v: Float) -> UInt8 { UInt8(max(0, min(255, (v * 255 + shift).rounded()))) }
                    pixels[i] = level(block.0); pixels[i + 1] = level(block.1)
                    pixels[i + w] = level(block.2); pixels[i + w + 1] = level(block.3)
                }
            }
        }
        guard finite else { throw Failure() }
        return pixels
    }

    private func fail(_ network: Network, _ error: Error) {
        lock.lock()
        let current = selected == network
        if current { selected = .off; model = nil }
        lock.unlock()
        if current { report("AI upscaling is off: \(network.displayName) failed (\(error.localizedDescription)).") }
    }

    private func report(_ text: String) {
        DispatchQueue.main.async { [weak self] in self?.onMessage?(text) }
    }
}
