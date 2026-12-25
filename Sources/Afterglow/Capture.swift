import AfterglowCore
// The macOS 15 SDK lacks Sendable annotations for SCShareableContent.
@preconcurrency import ScreenCaptureKit
import Synchronization

final class FrameReceiver: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    private let sampler: ColorSampler
    private let width, height: Int
    let latest = Mutex<Result<[RGB], Problem>?>(nil)

    init(width: Int, height: Int, channels: [Channel]) {
        self.width = width
        self.height = height
        sampler = ColorSampler(width: width, height: height, channels: channels)
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        latest.withLock { $0 = .failure(Problem(error.localizedDescription)) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid,
              let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = info.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
        if status == .blank || status == .suspended || status == .stopped {
            latest.withLock { $0 = .failure(Problem("The display stopped sharing.")) }
            return
        }
        guard status == .complete, let buffer = sample.imageBuffer,
              CVPixelBufferGetWidth(buffer) == width, CVPixelBufferGetHeight(buffer) == height,
              CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let address = CVPixelBufferGetBaseAddress(buffer) else { return }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let bytes = UnsafeRawBufferPointer(start: address, count: stride * height)
        let colors = sampler.sample(bgra: bytes, bytesPerRow: stride)
        latest.withLock {
            if case .failure = $0 { return }
            $0 = .success(colors)
        }
    }
}

@MainActor
final class Capture {
    private let receiver: FrameReceiver
    private let stream: SCStream

    init(displayID: CGDirectDisplayID, channels: [Channel]) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw Problem("Select an available display.")
        }
        let excluded = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.width = 256
        config.height = 144
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.captureDynamicRange = .SDR
        config.queueDepth = 3
        config.showsCursor = false
        config.capturesAudio = false
        receiver = FrameReceiver(width: config.width, height: config.height, channels: channels)
        stream = SCStream(filter: filter, configuration: config, delegate: receiver)
        try stream.addStreamOutput(receiver, type: .screen, sampleHandlerQueue: DispatchQueue(label: "Afterglow.Frames"))
    }

    func start() async throws {
        try await stream.startCapture()
        do {
            for _ in 0..<100 {
                if try colors() != nil { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw Problem("No frames received. Check Screen Recording permission.")
        } catch {
            await stop()
            throw error
        }
    }

    func colors() throws -> [RGB]? {
        try receiver.latest.withLock { try $0?.get() }
    }

    func stop() async { try? await stream.stopCapture() }
}
