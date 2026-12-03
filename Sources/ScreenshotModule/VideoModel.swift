import Foundation
import CoreGraphics
import AVFoundation
import AudioToolbox

public enum VideoFiles {
    public static let minimumFreeBytes: Int64 = 1_000_000_000

    public static func filename(date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd-HH-mm-ss"
        return "Video-" + formatter.string(from: date) + ".mp4"
    }

    public static func destination(directory: URL, date: Date, timeZone: TimeZone = .current, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL {
        let name = filename(date: date, timeZone: timeZone)
        let stem = String(name.dropLast(4))
        var candidate = directory.appendingPathComponent(name), suffix = 2
        while exists(candidate.path) {
            candidate = directory.appendingPathComponent("\(stem)-\(suffix).mp4")
            suffix += 1
        }
        return candidate
    }

    public static func temporaryURL(for destination: URL) -> URL {
        destination.deletingLastPathComponent().appendingPathComponent("." + destination.lastPathComponent + ".part")
    }

    public static func freeBytes(at directory: URL) -> Int64? {
        try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    }

    public static func hasRoom(freeBytes: Int64?) -> Bool {
        guard let freeBytes else { return true }
        return freeBytes >= minimumFreeBytes
    }
}

public enum VideoGeometry {
    public static let minimumSide: CGFloat = 16

    public static func isClick(_ selection: CGRect) -> Bool {
        selection.width < minimumSide || selection.height < minimumSide
    }

    public static func sourceRect(selection: CGRect, displayFrame: CGRect) -> CGRect {
        CGRect(x: selection.minX - displayFrame.minX, y: displayFrame.maxY - selection.maxY, width: selection.width, height: selection.height)
    }

    public static func outputSize(points: CGSize, maxLongSide: Int = 1920) -> (width: Int, height: Int) {
        guard points.width.isFinite, points.height.isFinite, points.width > 0, points.height > 0 else { return (2, 2) }
        let limit = CGFloat(max(2, maxLongSide))
        let longSide = max(points.width, points.height)
        let scaled = longSide > limit ? CGSize(width: points.width / longSide * limit, height: points.height / longSide * limit) : points
        return (max(2, Int((scaled.width / 2).rounded(.down)) * 2), max(2, Int((scaled.height / 2).rounded(.down)) * 2))
    }
}

public enum VideoEncoding {
    public static let framesPerSecond: Int32 = 30

    public static func averageBitRate(width: Int, height: Int) -> Int {
        max(300_000, Int(1_200_000 * Double(width) * Double(height) / (1920 * 1080)))
    }

    public static func videoSettings(width: Int, height: Int) -> [String: Any] {
        [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: averageBitRate(width: width, height: height),
                AVVideoExpectedSourceFrameRateKey: Int(framesPerSecond),
                AVVideoMaxKeyFrameIntervalDurationKey: 2.0,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
    }

    public static let audioSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 48_000.0,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 64_000
    ]
}

public enum VideoStopReason: Equatable, Sendable {
    case user, screenLocked, sleep, displayRemoved, diskFull, appQuit, captureFailed
}

public enum VideoText {
    public static let microphoneDenied = "Нет доступа к микрофону"
    public static let diskFull = "На диске меньше 1 ГБ"
    public static let saveFailed = "Не удалось сохранить видео"
    public static let openSettings = "Открыть настройки"
    public static let revealInFinder = "Показать в Finder"
    public static let recordVideo = "Записать видео"
    public static let saving = "Сохраняю…"
    public static let audioDisabled = "Звук отключён, видео пишется"
    public static let hotkeyOccupied = "Запись видео: сочетание занято"
    public static let microphone = "Микрофон"
    public static let record = "Записать"
    public static let holdSpace = "Или держите пробел во время записи"

    public static func elapsed(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(min(seconds, Double(Int.max / 2)))
        if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    public static func size(_ bytes: Int64) -> String {
        if bytes >= 1_000_000_000 {
            return String(format: "%.1f ГБ", locale: Locale(identifier: "ru_RU"), Double(bytes) / 1_000_000_000)
        }
        return "\(max(1, Int((Double(bytes) / 1_000_000).rounded()))) МБ"
    }

    public static func saved(duration: TimeInterval, bytes: Int64) -> String {
        "Видео в буфере · \(elapsed(duration)) · \(size(bytes))"
    }

    public static func reason(_ reason: VideoStopReason) -> String? {
        switch reason {
        case .user, .appQuit: return nil
        case .screenLocked: return "Остановлено: экран заблокирован"
        case .sleep: return "Остановлено: мак уснул"
        case .displayRemoved: return "Остановлено: монитор отключён"
        case .diskFull: return "Остановлено: на диске меньше 1 ГБ"
        case .captureFailed: return "Остановлено: macOS прервала запись"
        }
    }
}
