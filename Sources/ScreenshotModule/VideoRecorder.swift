import Foundation
import AVFoundation
import ScreenCaptureKit
import os

public enum VideoRecorderError: Error, Equatable { case empty, writerFailed, audioDisabled }

public final class VideoRecorder: @unchecked Sendable {
    private let source: VideoStreamSource
    private let writer: VideoSampleWriter
    private let now: () -> CMTime
    private let queue = DispatchQueue(label: "local.pult.video.recorder", qos: .userInitiated)
    private let callbackLock = NSLock()
    private var levelCallback: ((Float) -> Void)?
    private var failureCallback: ((Error) -> Void)?
    private var audioDisabledCallback: (() -> Void)?
    private var audioCallbackRevision = 0
    private var captureCallbacksActive = false
    private var captureLimit: CMTime?
    private var callbackLive = false
    private var callbackRevision = 0
    private var captureFailureReported = false
    private enum State { case idle, starting, recording, stopping, stopped }
    private var state = State.idle
    private var firstTime: CMTime?
    private var lastTime: CMTime?
    private var startedAt: CMTime?
    private var stoppedAt: CMTime?
    private var audioDisabled = false
    private let logger = Logger(subsystem: "local.pult", category: "video")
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
    private let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)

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

    public var onAudioDisabled: (() -> Void)? {
        get { callbackLock.withLock { audioDisabledCallback } }
        set { callbackLock.withLock { audioDisabledCallback = newValue; audioCallbackRevision += 1 } }
    }

    public func limitCapture(at time: CMTime) {
        callbackLock.withLock {
            if time.isNumeric { captureLimit = captureLimit.map { CMTimeMinimum($0, time) } ?? time }
            callbackLive = false
            callbackRevision += 1
            captureCallbacksActive = false
            audioCallbackRevision += 1
        }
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
            self.callbackLock.withLock { self.captureCallbacksActive = self.captureLimit == nil }
            self.startedAt = self.now()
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
            if live && self.audioDisabled { throw VideoRecorderError.audioDisabled }
            self.micRevision += 1
            self.micLive = live && self.micOpened && !self.audioDisabled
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
                guard !self.audioDisabled else { throw VideoRecorderError.audioDisabled }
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

    public func stop() async throws -> TimeInterval { try await stop(at: now()) }

    public func stop(at time: CMTime) async throws -> TimeInterval {
        limitCapture(at: time)
        let stoppedAt = callbackLock.withLock { captureLimit } ?? time
        let tasks = try await perform {
            guard self.state == .recording else { throw VideoRecorderError.writerFailed }
            self.state = .stopping
            self.stoppedAt = stoppedAt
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
            guard let first = self.firstTime, stoppedAt.isNumeric, CMTimeCompare(first, stoppedAt) <= 0 else {
                self.writer.cancel()
                throw VideoRecorderError.empty
            }
            let end = stoppedAt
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
        if let end = callbackLock.withLock({ captureLimit }), CMTimeCompare(time, end) > 0 { return }
        guard writer.appendVideo(sample) else { fail(VideoRecorderError.writerFailed); return }
        if firstTime == nil { firstTime = time }
        lastTime = time
        if !micOpened || audioDisabled { silence(until: time) }
    }

    private func receiveAudio(_ sample: CMSampleBuffer) {
        guard state == .recording || state == .stopping, failure == nil, !audioDisabled, let firstTime, micOpened, sample.isValid, sample.presentationTimeStamp.isNumeric else { return }
        if let end = callbackLock.withLock({ captureLimit }), CMTimeCompare(sample.presentationTimeStamp, end) >= 0 { return }
        let hostTime = now()
        let tolerance = CMTime(seconds: 0.25, preferredTimescale: 48000)
        guard hostTime.isNumeric,
              CMTimeCompare(sample.presentationTimeStamp, CMTimeSubtract(firstTime, tolerance)) >= 0,
              CMTimeCompare(sample.presentationTimeStamp, CMTimeAdd(hostTime, tolerance)) <= 0 else {
            disableAudio()
            return
        }
        let limit = audioFrameLimit(at: hostTime)
        do {
            guard let description = sample.formatDescription,
                  let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(description),
                  let outputFormat, sample.numSamples > 0, sample.numSamples <= Int32.max else { throw VideoRecorderError.writerFailed }
            var asbd = streamDescription.pointee
            let floatingPoint = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
            let signedInteger = asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0
            let nonInterleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
            guard asbd.mFormatID == kAudioFormatLinearPCM,
                  asbd.mSampleRate.isFinite, asbd.mSampleRate > 0,
                  (1...2).contains(asbd.mChannelsPerFrame),
                  floatingPoint ? [32, 64].contains(asbd.mBitsPerChannel) : signedInteger && [16, 32].contains(asbd.mBitsPerChannel),
                  asbd.mFormatFlags & kAudioFormatFlagIsPacked != 0,
                  asbd.mFormatFlags & (kAudioFormatFlagIsBigEndian | kAudioFormatFlagIsAlignedHigh) == 0,
                  asbd.mBytesPerFrame == asbd.mBitsPerChannel / 8 * (nonInterleaved ? 1 : asbd.mChannelsPerFrame),
                  asbd.mFramesPerPacket == 1, asbd.mBytesPerPacket == asbd.mBytesPerFrame,
                  let inputFormat = AVAudioFormat(streamDescription: &asbd), inputFormat.commonFormat != .otherFormat,
                  let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(sample.numSamples)) else { throw VideoRecorderError.writerFailed }
            input.frameLength = input.frameCapacity
            guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(sample.numSamples), into: input.mutableAudioBufferList) == noErr else { throw VideoRecorderError.writerFailed }
            if converter?.inputFormat != inputFormat {
                converter = AVAudioConverter(from: inputFormat, to: outputFormat)
                converter?.primeMethod = .none
            }
            guard let converter else { throw VideoRecorderError.writerFailed }
            let capacity = ceil(Double(input.frameLength) * 48000 / inputFormat.sampleRate) + 32
            guard capacity.isFinite, capacity > 0, capacity <= Double(AVAudioFrameCount.max),
                  let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(capacity)) else { throw VideoRecorderError.writerFailed }
            var supplied = false
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, flag in
                if supplied { flag.pointee = .noDataNow; return nil }
                supplied = true
                flag.pointee = .haveData
                return input
            }
            if let error { throw error }
            guard status != .error, let samples = output.floatChannelData else { throw VideoRecorderError.writerFailed }
            guard output.frameLength > 0 else { return }
            let start = CMTimeConvertScale(CMTimeSubtract(sample.presentationTimeStamp, firstTime), timescale: 48000, method: .default).value
            silence(untilFrame: max(0, start))
            let skip = max(0, audioFrames - start)
            let count = min(Int64(output.frameLength) - skip, limit - audioFrames)
            guard count > 0, failure == nil else { return }
            let values = UnsafeBufferPointer(start: samples[0] + Int(skip), count: Int(count))
            if micLive {
                publishLevel(VoiceAuraLevel.level(samples: values), time: sample.presentationTimeStamp.seconds)
                writeAudio(Array(values))
            } else {
                writeAudio([Float](repeating: 0, count: Int(count)))
            }
        } catch { disableAudio() }
    }

    private func disableAudio() {
        guard !audioDisabled else { return }
        audioDisabled = true
        micLive = false
        micRevision += 1
        converter = nil
        logger.error("video_audio_disabled")
        let revision = callbackLock.withLock { audioCallbackRevision }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let callback = self.callbackLock.withLock {
                self.captureCallbacksActive && self.audioCallbackRevision == revision ? self.audioDisabledCallback : nil
            }
            callback?()
        }
    }

    private func silence(until time: CMTime) {
        guard let firstTime, time.isNumeric else { return }
        silence(untilFrame: max(0, CMTimeConvertScale(CMTimeSubtract(time, firstTime), timescale: 48000, method: .default).value))
    }

    private func audioFrameLimit(at hostTime: CMTime) -> Int64 {
        guard let firstTime, let startedAt, hostTime.isNumeric, startedAt.isNumeric else { return 0 }
        let limit = callbackLock.withLock { captureLimit } ?? stoppedAt
        let end = limit.map { CMTimeMinimum($0, hostTime) } ?? hostTime
        let elapsed = CMTimeSubtract(end, CMTimeMaximum(firstTime, startedAt))
        guard elapsed.isNumeric else { return 0 }
        return max(0, CMTimeConvertScale(elapsed, timescale: 48000, method: .roundTowardZero).value)
    }

    private func silence(untilFrame target: Int64) {
        let target = min(target, audioFrameLimit(at: now()))
        while audioFrames < target && failure == nil {
            guard writeAudio([Float](repeating: 0, count: Int(min(1024, target - audioFrames)))) else { return }
        }
    }

    @discardableResult private func writeAudio(_ samples: [Float]) -> Bool {
        guard !samples.isEmpty, let firstTime else { return false }
        guard let outputFormat,
              let pcm = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let channels = pcm.floatChannelData else { disableAudio(); return false }
        var description: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: outputFormat.streamDescription, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &description) == noErr, let description else { disableAudio(); return false }
        pcm.frameLength = pcm.frameCapacity
        let copied = samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return false }
            channels[0].update(from: base, count: samples.count)
            return true
        }
        guard copied else { disableAudio(); return false }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000), presentationTimeStamp: CMTimeAdd(firstTime, CMTime(value: audioFrames, timescale: 48000)), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: description, sampleCount: samples.count, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample) == noErr, let sample,
              CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0, bufferList: pcm.audioBufferList) == noErr,
              CMSampleBufferSetDataReady(sample) == noErr else { disableAudio(); return false }
        guard writer.appendAudio(sample) else { fail(VideoRecorderError.writerFailed); return false }
        audioFrames += Int64(samples.count)
        return true
    }

    private func publishLevel(_ level: Float, time: Double) {
        guard lastLevelTime.map({ time - $0 >= 1.0 / 60 }) ?? true else { return }
        lastLevelTime = time
        let revision = callbackLock.withLock { callbackRevision }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let callback = self.callbackLock.withLock { self.captureCallbacksActive && self.callbackLive && self.callbackRevision == revision ? self.levelCallback : nil }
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
