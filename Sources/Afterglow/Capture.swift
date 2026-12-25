import AfterglowCore
// The macOS 15 SDK lacks Sendable annotations for SCShareableContent.
@preconcurrency import ScreenCaptureKit
import Synchronization
import IOKit.ps

final class FrameReceiver: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    private let sampler: ColorSampler?
    private let detectBars: Bool
    // The editor can move anchors even when ScreenCaptureKit has no new frame.
    let editorFrame = Mutex<(data: Data, stride: Int)?>(nil)
    private let width, height: Int
    let latest = Mutex<Result<[RGB], Problem>?>(nil)

    init(width: Int, height: Int, channels: [Channel]?, detectBars: Bool, preferEdges: Bool) {
        self.width = width
        self.height = height
        self.detectBars = detectBars
        sampler = channels.map { ColorSampler(width: width, height: height, channels: $0, preferEdges: preferEdges) }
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
        let colors = sampler?.sample(bgra: bytes, bytesPerRow: stride, detectBars: detectBars) ?? []
        if sampler == nil { editorFrame.withLock { $0 = (Data(bytes), stride) } }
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
    private let configuration: SCStreamConfiguration
    private let editor: Bool
    private var cadence = CaptureCadence()
    private var nextPowerCheck = ContinuousClock.now
    private var battery = false
    private(set) var interval = 40

    init(displayID: CGDirectDisplayID, channels: [Channel]?, detectBars: Bool, preferEdges: Bool = false) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw Problem("Select an available display.")
        }
        let excluded = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.width = 256
        config.height = 144
        editor = channels == nil
        config.minimumFrameInterval = CMTime(value: 1, timescale: editor ? 10 : 30)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.captureDynamicRange = .SDR
        config.queueDepth = 3
        config.showsCursor = false
        config.capturesAudio = false
        configuration = config
        receiver = FrameReceiver(width: config.width, height: config.height, channels: channels,
                                 detectBars: detectBars, preferEdges: preferEdges)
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

    func editorColors(using sampler: ColorSampler, detectBars: Bool) throws -> [RGB]? {
        _ = try colors()
        guard let frame = receiver.editorFrame.withLock({ $0 }) else { return nil }
        return frame.data.withUnsafeBytes { sampler.sample(bgra: $0, bytesPerRow: frame.stride, detectBars: detectBars) }
    }

    func adapt(to colors: [RGB]) async {
        let now = ContinuousClock.now
        if now >= nextPowerCheck {
            if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() {
                battery = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPSBatteryPowerValue
            }
            battery = battery || ProcessInfo.processInfo.isLowPowerModeEnabled
            nextPowerCheck = now + .seconds(5)
        }
        let fps = cadence.framesPerSecond(colors: colors, battery: battery, editor: editor, now: now)
        interval = max(40, 1000 / Int(fps))
        guard configuration.minimumFrameInterval.timescale != fps else { return }
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: fps)
        try? await stream.updateConfiguration(configuration)
    }

    func stop() async { try? await stream.stopCapture() }
}
