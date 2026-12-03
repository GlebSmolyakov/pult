import Foundation
import AppKit
import ScreenCaptureKit
import CoreMedia
import CoreVideo

public struct VideoCaptureRequest: Equatable, Sendable {
    public var displayID: CGDirectDisplayID
    public var sourceRect: CGRect
    public var width: Int
    public var height: Int
    public var excludedBundleIDs: [String]

    public init(displayID: CGDirectDisplayID, sourceRect: CGRect, width: Int, height: Int, excludedBundleIDs: [String]) {
        self.displayID = displayID
        self.sourceRect = sourceRect
        self.width = width
        self.height = height
        self.excludedBundleIDs = excludedBundleIDs
    }
}

public protocol VideoStreamSource: AnyObject {
    func start(_ request: VideoCaptureRequest, video: @escaping (CMSampleBuffer) -> Void, audio: @escaping (CMSampleBuffer) -> Void, failed: @escaping (Error) -> Void) async throws
    func enableMicrophone() async throws
    func stop() async
}

public final class ScreenCaptureVideoSource: NSObject, VideoStreamSource, SCStreamOutput, SCStreamDelegate {
    private let queue = DispatchQueue(label: "local.pult.video.capture")
    private var stream: SCStream?
    private var configuration: SCStreamConfiguration?
    private var video: ((CMSampleBuffer) -> Void)?
    private var audio: ((CMSampleBuffer) -> Void)?
    private var failed: ((Error) -> Void)?

    public override init() { super.init() }

    public func start(_ request: VideoCaptureRequest, video: @escaping (CMSampleBuffer) -> Void, audio: @escaping (CMSampleBuffer) -> Void, failed: @escaping (Error) -> Void) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == request.displayID }) else { throw VideoRecorderError.empty }
        let excluded = content.applications.filter { request.excludedBundleIDs.contains($0.bundleIdentifier) }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.sourceRect = request.sourceRect
        config.width = request.width
        config.height = request.height
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.showsCursor = true
        config.showMouseClicks = true
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.queueDepth = 6
        config.capturesAudio = false
        config.captureMicrophone = false
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
        queue.sync {
            self.video = video
            self.audio = audio
            self.failed = failed
        }
        self.stream = stream
        configuration = config
        do { try await stream.startCapture() }
        catch { await stop(); throw error }
    }

    public func enableMicrophone() async throws {
        guard let stream, let configuration else { throw VideoRecorderError.writerFailed }
        configuration.captureMicrophone = true
        do { try await stream.updateConfiguration(configuration) }
        catch { configuration.captureMicrophone = false; throw error }
    }

    public func stop() async {
        if let stream { try? await stream.stopCapture() }
        stream = nil
        configuration = nil
        queue.sync {
            video = nil
            audio = nil
            failed = nil
        }
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen:
            video?(sampleBuffer)
        case .microphone: audio?(sampleBuffer)
        default: break
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { [weak self] in self?.failed?(error) }
    }
}
