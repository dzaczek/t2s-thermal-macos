import Foundation
import AVFoundation
import CoreMedia

/// Live capture from the physical T2S+ over AVFoundation.
///
/// The Python proof-of-concept shells out to ffmpeg because OpenCV's
/// AVFoundation backend crashes opening this device. That turned out to be
/// OpenCV's wrapper, not the device: a plain AVCaptureSession requesting the
/// sensor's native `yuvs` format delivers the raw 16-bit counts directly
/// (verified: 256x196, bytesPerRow 512, values ~5188 straight out of the
/// buffer), so there is no subprocess or pipe copy here.
final class ThermalCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {

    /// Sensor geometry. The frame carries 4 extra rows of metadata below the
    /// image, which the decoder splits off.
    static let width = 256
    static let fullHeight = 196
    static let imageHeight = 192
    static let metadataRows = 4

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "cat.sysop.t2scamera.capture")

    /// Called on `queue` with one frame's worth of raw 16-bit values,
    /// width*fullHeight of them (image rows first, then metadata rows).
    private var frameHandler: (([UInt16]) -> Void)?
    /// Set from outside the frame queue. Replacing the callback also drains
    /// the previous handler before returning, so OFF cannot publish late frames.
    var onFrame: (([UInt16]) -> Void)? {
        get { queue.sync { frameHandler } }
        set { queue.sync { frameHandler = newValue } }
    }
    /// Serialize calibration writes with complete frame processing.
    func betweenFrames(_ update: () -> Void) { queue.sync(execute: update) }

    private(set) var frameArrivalTime: TimeInterval = 0

    enum CaptureError: LocalizedError {
        case deviceNotFound
        case unsupportedFormat(String)
        case cannotAddInput
        case cannotAddOutput

        var errorDescription: String? {
            switch self {
            case .deviceNotFound:
                return "T2S+ thermal camera not found. Is it plugged in?"
            case .unsupportedFormat(let name):
                return "\(name) does not offer the 256×196 YUY2 thermal stream."
            case .cannotAddInput:  return "Could not add the camera as a capture input."
            case .cannotAddOutput: return "Could not add a video output to the capture session."
            }
        }
    }

    static func findDevice() throws -> (camera: AVCaptureDevice, control: UVCControl) {
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external], mediaType: .video, position: .unspecified).devices
        for model in UVCControl.Device.allCases {
            if let camera = devices.first(where: { matches($0.modelID, model) }) {
                guard nativeFormat(camera) != nil else { throw CaptureError.unsupportedFormat(camera.localizedName) }
                return (camera, UVCControl(device: model))
            }
        }
        // Only pair an unidentified stream when the USB side is unambiguous.
        let candidates = devices.filter { nativeFormat($0) != nil && !$0.modelID.contains("VendorID_") }
        let named = candidates.filter { ["T2S+", "T2S+_R"].contains($0.localizedName) }
        let pool = named.isEmpty ? candidates : named
        let controls = UVCControl.Device.allCases.map { UVCControl(device: $0) }.filter {
            do { _ = try $0.serialNumber(); return true } catch { return false }
        }
        if pool.count == 1, controls.count == 1 { return (pool[0], controls[0]) }
        throw CaptureError.deviceNotFound
    }

    static func matches(_ id: String, _ model: UVCControl.Device) -> Bool {
        let tokens = id.split { !$0.isLetter && !$0.isNumber && $0 != "_" }
        return tokens.contains(Substring("VendorID_\(model.usbIDs.vendor)"))
            && tokens.contains(Substring("ProductID_\(model.usbIDs.product)"))
    }

    private static func nativeFormat(_ device: AVCaptureDevice) -> AVCaptureDevice.Format? {
        device.formats.first(where: {
            let desc = $0.formatDescription
            let size = CMVideoFormatDescriptionGetDimensions(desc)
            return Int(size.width) == Self.width && Int(size.height) == Self.fullHeight
                && CMFormatDescriptionGetMediaSubType(desc) == kCVPixelFormatType_422YpCbCr8_yuvs
        })
    }

    func start(device: AVCaptureDevice) throws {
        guard !session.isRunning else { return }
        // Release any partial configuration left by an unsuccessful start.
        stop()
        var started = false
        defer { if !started { stop() } }
        guard let format = Self.nativeFormat(device) else { throw CaptureError.unsupportedFormat(device.localizedName) }

        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CaptureError.cannotAddInput }
        session.addInput(input)
        try device.lockForConfiguration()
        device.activeFormat = format
        device.unlockForConfiguration()

        let output = AVCaptureVideoDataOutput()
        // Native 422 ('yuvs'), NOT BGRA: asking for BGRA would make CoreVideo
        // colour-convert the buffer and destroy the raw sensor counts that are
        // smuggled through the YUY2 container.
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:
                                    Int(kCVPixelFormatType_422YpCbCr8_yuvs)]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw CaptureError.cannotAddOutput }
        session.addOutput(output)

        session.startRunning()
        guard session.isRunning else { throw CaptureError.cannotAddInput }
        started = true
    }

    func stop() {
        if session.isRunning { session.stopRunning() }
        for output in session.outputs {
            (output as? AVCaptureVideoDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
            session.removeOutput(output)
        }
        for input in session.inputs { session.removeInput(input) }
        queue.sync {} // Finish the last in-flight frame before clearing live state.
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        frameArrivalTime = ProcessInfo.processInfo.systemUptime
        guard let handler = frameHandler,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }

        let height = CVPixelBufferGetHeight(pixels)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixels)
        guard CVPixelBufferGetWidth(pixels) == Self.width,
              height == Self.fullHeight, bytesPerRow >= Self.width * 2,
              CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_422YpCbCr8_yuvs
        else { return }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return }

        // Copy out row by row: bytesPerRow can exceed width*2 if the buffer is
        // padded, so don't assume the rows are contiguous.
        let valuesPerRow = ThermalCapture.width
        var raw = [UInt16](repeating: 0, count: valuesPerRow * height)
        raw.withUnsafeMutableBufferPointer { dst in
            for row in 0..<height {
                let src = base.advanced(by: row * bytesPerRow)
                    .assumingMemoryBound(to: UInt16.self)
                for col in 0..<valuesPerRow {
                    dst[row * valuesPerRow + col] = src[col]
                }
            }
        }
        handler(raw)
    }
}
