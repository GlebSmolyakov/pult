import Foundation
import Darwin
import CoreFoundation

public struct CopyLessImportOptions: Sendable {
    public var excludedBundleIDs: Set<String>
    public var retentionDays: Int
    public var maxItems: Int
    public var maxClipBytes: Int
    public var maxHistoryBytes: Int

    public init(excludedBundleIDs: Set<String>, retentionDays: Int, maxItems: Int, maxClipBytes: Int, maxHistoryBytes: Int) {
        self.excludedBundleIDs = excludedBundleIDs
        self.retentionDays = retentionDays
        self.maxItems = maxItems
        self.maxClipBytes = maxClipBytes
        self.maxHistoryBytes = maxHistoryBytes
    }
}

public struct CopyLessImportReport: Sendable {
    public var imported = 0
    public var pinned = 0
    public var markers = 0
    public var excludedSources = 0
    public var expiredSecrets = 0
    public var tooLarge = 0
    public var tooOld = 0
    public var damaged = 0

    public var message: String {
        "Перенесено из CopyLess: \(imported) записей, закреплено \(pinned). Пропущено: защитные маркеры — \(markers), программы-исключения — \(excludedSources), ключи старше часа — \(expiredSecrets), большие — \(tooLarge), старше срока хранения — \(tooOld), повреждённые или неподдерживаемые — \(damaged)."
    }
}

public enum CopyLessImportError: LocalizedError {
    case unknownFormat
    case cannotOpen(String)

    public var errorDescription: String? {
        switch self {
        case .unknownFormat: return "Неизвестный формат архива CopyLess"
        case .cannotOpen(let reason): return "Не удалось открыть архив CopyLess: \(reason)"
        }
    }
}

public enum CopyLessImporter {
    private struct Entry {
        let url: URL
        let created: Double
        let order: Double
        let favorite: Bool
        let source: String?
        let damaged: Bool
    }

    private struct Content: Decodable {
        struct Item: Decodable {
            struct Flavor: Decodable {
                let uti: String
                let data: Data
            }
            let flavors: [Flavor]
        }
        let items: [Item]
    }

    private static func dictionary(at url: URL) throws -> [String: Any] {
        guard let value = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else {
            throw CopyLessImportError.unknownFormat
        }
        return value
    }

    private static func snapshot(_ entry: Entry) throws -> Snapshot {
        let content = try JSONDecoder().decode(Content.self, from: Data(contentsOf: entry.url.appendingPathComponent("Content.data")))
        return Snapshot(items: content.items.map { item in
            SnapshotItem(reps: item.flavors.map { Representation(type: $0.uti, data: $0.data) })
        }, sourceBundleID: entry.source)
    }

    public static func run(at archive: URL, store: ClipStore, options: CopyLessImportOptions, now: Double = Date().timeIntervalSince1970) throws -> CopyLessImportReport {
        let manager = FileManager.default
        let children: [URL]
        let info: [String: Any]
        do {
            children = try manager.contentsOfDirectory(at: archive, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
            info = try dictionary(at: archive.appendingPathComponent("Info.json"))
        } catch {
            throw CopyLessImportError.cannotOpen(error.localizedDescription)
        }
        let unknownVersion = info["version"] as? String != "v2"
        var entries: [Entry] = []
        var lists = 0
        for list in children {
            guard try list.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                if unknownVersion && list.lastPathComponent != "Info.json" { throw CopyLessImportError.unknownFormat }
                continue
            }
            let metadata: [String: Any]
            let snapshots: [URL]
            do {
                metadata = try dictionary(at: list.appendingPathComponent("Metadata.json"))
                snapshots = try manager.contentsOfDirectory(at: list.appendingPathComponent("Snapshots"), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            } catch {
                throw CopyLessImportError.unknownFormat
            }
            lists += 1
            if unknownVersion && snapshots.contains(where: { $0.pathExtension != "clsnapshot" }) { throw CopyLessImportError.unknownFormat }
            for url in snapshots.filter({ $0.pathExtension == "clsnapshot" }) {
                let values = try? dictionary(at: url.appendingPathComponent("Metadata.json"))
                let number = values?["creationDate"] as? NSNumber
                let referenceDate = number.flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? nil : $0.doubleValue }
                let created = referenceDate.map { Date(timeIntervalSinceReferenceDate: $0).timeIntervalSince1970 } ?? 0
                let order = values?["allListOrder"] as? Double ?? values?["ownListOrder"] as? Double ?? 0
                entries.append(Entry(url: url, created: created, order: order, favorite: metadata["name"] as? String == "__favorite__", source: values?["sourceAppBundleIdentifier"] as? String, damaged: referenceDate == nil || !created.isFinite || created > now + 300 || !order.isFinite))
            }
        }
        if unknownVersion && lists == 0 { throw CopyLessImportError.unknownFormat }
        entries.sort {
            if $0.created != $1.created { return $0.created < $1.created }
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.url.path < $1.url.path
        }
        if unknownVersion {
            do {
                guard !entries.isEmpty else { throw CopyLessImportError.unknownFormat }
                for entry in entries { try autoreleasepool { _ = try snapshot(entry) } }
            } catch { throw CopyLessImportError.unknownFormat }
        }
        var report = CopyLessImportReport()
        var imported = Set<Int64>()
        for entry in entries {
            try autoreleasepool {
                let value: Snapshot
                do {
                    guard !entry.damaged else { throw CopyLessImportError.unknownFormat }
                    value = try snapshot(entry)
                }
                catch { report.damaged += 1; return }
                if let reason = skipReason(types: Set(value.items.flatMap(\.reps).map(\.type)), sourceBundleID: value.sourceBundleID, excluded: options.excludedBundleIDs) {
                    switch reason {
                    case .marker: report.markers += 1
                    case .excludedSource: report.excludedSources += 1
                    case .tooLarge: report.tooLarge += 1
                    }
                    return
                }
                guard let clip = classify(value) else { report.damaged += 1; return }
                let secret = containsSecret(clip)
                if secret && min(entry.created, now) + 3600 <= now { report.expiredSecrets += 1; return }
                if clip.bytes > options.maxClipBytes { report.tooLarge += 1; return }
                if !entry.favorite && entry.created < now - Double(options.retentionDays) * 86400 { report.tooOld += 1; return }
                let id = try store.mergeArchived(clip, source: value.sourceBundleID, created: entry.created, favorite: entry.favorite, importedAt: now)
                imported.insert(id)
            }
        }
        try store.prune(now: now, retentionDays: options.retentionDays, maxItems: options.maxItems, maxBytes: options.maxHistoryBytes)
        report.imported = imported.count
        report.pinned = try store.list().filter { imported.contains($0.id) && $0.pinned }.count
        return report
    }

    public static func realHomeDirectory() -> URL? {
        guard let directory = getpwuid(getuid())?.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: directory), isDirectory: true)
    }

    @discardableResult public static func removeImportedArchive(at archive: URL, homeDirectory: URL? = realHomeDirectory()) throws -> Bool {
        guard let homeDirectory else { return false }
        let root = homeDirectory.appendingPathComponent("Screenshots/.pult-import", isDirectory: true).standardizedFileURL
        let path = archive.standardizedFileURL
        guard path.pathExtension == "clarchive", path.path.hasPrefix(root.path + "/"),
              root.resolvingSymlinksInPath().path == root.path,
              path.resolvingSymlinksInPath().path == path.path else { return false }
        let manager = FileManager.default
        try manager.removeItem(at: path)
        if try manager.contentsOfDirectory(atPath: root.path).isEmpty { try manager.removeItem(at: root) }
        return true
    }
}
