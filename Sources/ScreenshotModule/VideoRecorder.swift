import Foundation
import AVFoundation
import ScreenCaptureKit

public enum VideoRecorderError: Error, Equatable { case empty, writerFailed }

public final class VideoRecorder: @unchecked Sendable {
    private let source: VideoStreamSource
    private let writer: VideoSampleWriter
    private let now: () -> CMTime
    private let queue = DispatchQueue(label: "local.pult.video.recorder", qos: .userInitiated)
    private let callbackLock = NSLock()
    private var levelCallback: ((Float) -> Void)?
    private var failureCallback: ((Error) -> Void)?
    private var callbackLive = false
    private var callbackRevision = 0
    private var captureFailureReported = false
    private enum State { case idle, starting, recording, stopping, stopped }
    private var state = State.idle
    private var firstTime: CMTime?
    private var lastTime: CMTime?
    private var audioFrames: Int64 = 0
    private var micLive = false {
        didSet { callbackLock.withLock { callbackLive = micLive; callbackRevision += 1 } }
    }
    private var micOpened = false
    private var micTask: Task<Void, Error>?
    private var startTask: Task<Void, Error>?
    private var micRevision = 0
    private var failure: Error?
    private var lastLevelTime: Double?
    private var converter: AVAudioConverter?
    private let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)!

    public init(source: VideoStreamSource, writer: VideoSampleWriter, now: @escaping () -> CMTime = { CMClockGetTime(CMClockGetHostTimeClock()) }) {
        self.source = source
        self.writer = writer
        self.now = now
    }

    public var onLevel: ((Float) -> Void)? {
        get { callbackLock.withLock { levelCallback } }
        set { callbackLock.withLock { levelCallback = newValue } }
    }

    public var onFailure: ((Error) -> Void)? {
        get { callbackLock.withLock { failureCallback } }
        set { callbackLock.withLock { failureCallback = newValue } }
    }

    private func perform<T>(_ body: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try body()) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    public func start(_ request: VideoCaptureRequest, temporaryURL: URL) async throws {
        let task: Task<Void, Error> = try await perform {
            guard self.state == .idle else { throw VideoRecorderError.writerFailed }
            self.state = .starting
            do { try self.writer.start(url: temporaryURL, width: request.width, height: request.height) }
            catch { self.state = .stopped; self.writer.cancel(); throw error }
            let source = self.source
            let task = Task { [weak self] in
                try await source.start(request, video: { [weak self] sample in
                    guard let self else { return }
                    self.queue.sync { self.receiveVideo(sample) }
                }, audio: { [weak self] sample in
                    guard let self else { return }
                    self.queue.sync { self.receiveAudio(sample) }
                }, failed: { [weak self] error in
                    guard let self else { return }
                    self.queue.async { self.captureFailed(error) }
                })
            }
            self.startTask = task
            self.state = .recording
            return task
        }
        do { try await task.value }
        catch {
            let cleanup = try await perform {
                guard self.state == .recording else { return false }
                self.state = .stopping
                return true
            }
            if cleanup {
                await source.stop()
                try await perform { self.state = .stopped; self.writer.cancel() }
            }
            throw error
        }
    }

    public func setMicrophone(_ live: Bool) async throws {
        let change: (Task<Void, Error>?, Int) = try await perform {
            guard self.state == .recording else { throw VideoRecorderError.writerFailed }
            self.micRevision += 1
            self.micLive = live && self.micOpened
            if !live { return (nil, self.micRevision) }
            if self.micOpened { self.micLive = true; return (nil, self.micRevision) }
            if self.micTask == nil {
                let source = self.source
                let startTask = self.startTask
                self.micTask = Task {
                    try await startTask?.value
                    try await source.enableMicrophone()
                }
            }
            return (self.micTask, self.micRevision)
        }
        guard let task = change.0 else { return }
        do {
            try await task.value
            try await perform {
                self.micOpened = true
                if self.state == .recording && self.micRevision == change.1 { self.micLive = true }
            }
        } catch {
            try await perform {
                self.micTask = nil
                self.micLive = false
            }
            throw error
        }
    }

    public func stop() async throws -> TimeInterval {
        let stoppedAt = now()
        let tasks = try await perform {
            guard self.state == .recording else { throw VideoRecorderError.writerFailed }
            self.state = .stopping
            self.callbackLock.withLock { self.callbackLive = false; self.callbackRevision += 1 }
            self.micRevision += 1
            return (self.startTask, self.micTask)
        }
        _ = try? await tasks.0?.value
        _ = try? await tasks.1?.value
        await source.stop()
        let result: (TimeInterval, CMTime) = try await perform {
            self.micLive = false
            self.state = .stopped
            if let error = self.failure { self.writer.cancel(); throw error }
            guard let first = self.firstTime, let last = self.lastTime else {
                self.writer.cancel()
                throw VideoRecorderError.empty
            }
            let audioEnd = CMTimeAdd(first, CMTime(value: self.audioFrames, timescale: 48000))
            var end = CMTimeMaximum(last, audioEnd)
            if stoppedAt.isNumeric { end = CMTimeMaximum(end, stoppedAt) }
            self.silence(until: end)
            if let error = self.failure { self.writer.cancel(); throw error }
            return (max(0, CMTimeSubtract(end, first).seconds), end)
        }
        do { try await writer.finish(at: result.1) }
        catch { writer.cancel(); throw error }
        return result.0
    }

    private func receiveVideo(_ sample: CMSampleBuffer) {
        guard state == .recording || state == .stopping, failure == nil, sample.isValid, sample.imageBuffer != nil else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let status = attachments.first?[.status] as? Int, status != SCFrameStatus.complete.rawValue { return }
        let time = sample.presentationTimeStamp
        guard time.isNumeric, lastTime.map({ CMTimeCompare(time, $0) > 0 }) ?? true else { return }
        guard writer.appendVideo(sample) else { fail(VideoRecorderError.writerFailed); return }
        if firstTime == nil { firstTime = time }
        lastTime = time
        if !micOpened { silence(until: time) }
    }

    private func receiveAudio(_ sample: CMSampleBuffer) {
        guard state == .recording || state == .stopping, failure == nil, let firstTime, micOpened, sample.isValid, sample.presentationTimeStamp.isNumeric else { return }
        do {
            let description = sample.formatDescription
            guard let description, sample.numSamples > 0 else { throw VideoRecorderError.writerFailed }
            let inputFormat = AVAudioFormat(cmAudioFormatDescription: description)
            let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(sample.numSamples))!
            input.frameLength = input.frameCapacity
            guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(sample.numSamples), into: input.mutableAudioBufferList) == noErr else { throw VideoRecorderError.writerFailed }
            if converter?.inputFormat != inputFormat {
                converter = AVAudioConverter(from: inputFormat, to: outputFormat)
                converter?.primeMethod = .none
            }
            guard let converter else { throw VideoRecorderError.writerFailed }
            let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * 48000 / inputFormat.sampleRate) + 32)
            let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity)!
            var supplied = false
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, flag in
                if supplied { flag.pointee = .noDataNow; return nil }
                supplied = true
                flag.pointee = .haveData
                return input
            }
            if let error { throw error }
            guard status != .error, let samples = output.floatChannelData, output.frameLength > 0 else { return }
            let start = Int64((CMTimeSubtract(sample.presentationTimeStamp, firstTime).seconds * 48000).rounded())
            silence(untilFrame: max(0, start))
            let skip = max(0, audioFrames - start)
            let count = Int64(output.frameLength) - skip
            guard count > 0, failure == nil else { return }
            let values = UnsafeBufferPointer(start: samples[0] + Int(skip), count: Int(count))
            if micLive {
                publishLevel(VoiceAuraLevel.level(samples: values), time: sample.presentationTimeStamp.seconds)
                writeAudio(Array(values))
            } else {
                writeAudio([Float](repeating: 0, count: Int(count)))
            }
        } catch { fail(error) }
    }

    private func silence(until time: CMTime) {
        guard let firstTime else { return }
        silence(untilFrame: max(0, Int64((CMTimeSubtract(time, firstTime).seconds * 48000).rounded())))
    }

    private func silence(untilFrame target: Int64) {
        while audioFrames < target && failure == nil {
            writeAudio([Float](repeating: 0, count: Int(min(1024, target - audioFrames))))
        }
    }

    private func writeAudio(_ samples: [Float]) {
        guard !samples.isEmpty, let firstTime else { return }
        var description: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: outputFormat.streamDescription, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &description) == noErr, let description else { fail(VideoRecorderError.writerFailed); return }
        let pcm = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(samples.count))!
        pcm.frameLength = pcm.frameCapacity
        samples.withUnsafeBufferPointer { pcm.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000), presentationTimeStamp: CMTimeAdd(firstTime, CMTime(value: audioFrames, timescale: 48000)), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: description, sampleCount: samples.count, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample) == noErr, let sample,
              CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0, bufferList: pcm.audioBufferList) == noErr,
              CMSampleBufferSetDataReady(sample) == noErr,
              writer.appendAudio(sample) else { fail(VideoRecorderError.writerFailed); return }
        audioFrames += Int64(samples.count)
    }

    private func publishLevel(_ level: Float, time: Double) {
        guard lastLevelTime.map({ time - $0 >= 1.0 / 60 }) ?? true else { return }
        lastLevelTime = time
        let revision = callbackLock.withLock { callbackRevision }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let callback = self.callbackLock.withLock { self.callbackLive && self.callbackRevision == revision ? self.levelCallback : nil }
            callback?(level)
        }
    }

    private func captureFailed(_ error: Error) {
        guard !captureFailureReported, state == .recording || state == .stopping else { return }
        captureFailureReported = true
        DispatchQueue.main.async { [weak self] in self?.onFailure?(error) }
    }

    private func fail(_ error: Error) {
        guard failure == nil, state == .recording || state == .stopping || state == .stopped else { return }
        failure = error
        DispatchQueue.main.async { [weak self] in self?.onFailure?(error) }
    }
}
