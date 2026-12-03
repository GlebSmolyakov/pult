import Foundation
import AVFoundation

public protocol VideoSampleWriter: AnyObject {
    func start(url: URL, width: Int, height: Int) throws
    func appendVideo(_ sample: CMSampleBuffer) -> Bool
    func appendAudio(_ sample: CMSampleBuffer) -> Bool
    func finish(at end: CMTime) async throws
    func cancel()
}

public final class AssetVideoWriter: VideoSampleWriter {
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var audio: AVAssetWriterInput?
    private var started = false

    public init() {}

    public func start(url: URL, width: Int, height: Int) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        self.writer = writer
        writer.shouldOptimizeForNetworkUse = true
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: VideoEncoding.videoSettings(width: width, height: height))
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)!
        var description: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: format.streamDescription, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &description) == noErr else { throw VideoRecorderError.writerFailed }
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: VideoEncoding.audioSettings, sourceFormatHint: description)
        video.expectsMediaDataInRealTime = true
        audio.expectsMediaDataInRealTime = true
        guard writer.canAdd(video) else { throw VideoRecorderError.writerFailed }
        writer.add(video)
        guard writer.canAdd(audio) else { throw VideoRecorderError.writerFailed }
        writer.add(audio)
        guard writer.startWriting() else { throw writer.error ?? VideoRecorderError.writerFailed }
        self.video = video
        self.audio = audio
        started = false
    }

    public func appendVideo(_ sample: CMSampleBuffer) -> Bool {
        guard let writer, let video else { return false }
        if !started {
            writer.startSession(atSourceTime: sample.presentationTimeStamp)
            started = true
        }
        guard append(sample, to: video, writer: writer) else { return false }
        return true
    }

    public func appendAudio(_ sample: CMSampleBuffer) -> Bool {
        guard started, let writer, let audio else { return false }
        return append(sample, to: audio, writer: writer)
    }

    private func append(_ sample: CMSampleBuffer, to input: AVAssetWriterInput, writer: AVAssetWriter) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing, ProcessInfo.processInfo.systemUptime < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.001)
        }
        return writer.status == .writing && input.append(sample)
    }

    public func finish(at end: CMTime) async throws {
        guard let writer, started else { cancel(); throw VideoRecorderError.empty }
        writer.endSession(atSourceTime: end)
        video?.markAsFinished()
        audio?.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? VideoRecorderError.writerFailed }
    }

    public func cancel() {
        writer?.cancelWriting()
    }
}
