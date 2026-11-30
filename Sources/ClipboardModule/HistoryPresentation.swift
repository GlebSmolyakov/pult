import AppKit

private func countedWord(_ count: Int, one: String, few: String, many: String) -> String {
    let last = count % 10
    let pair = count % 100
    if (11...14).contains(pair) { return many }
    return last == 1 ? one : ((2...4).contains(last) ? few : many)
}

public func historyTimeText(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ru_RU")
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "HH:mm"
    if calendar.isDate(date, inSameDayAs: now) {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "только что" }
        if seconds < 3600 { return "\(Int(seconds / 60)) мин назад" }
        return "сегодня, " + formatter.string(from: date)
    }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
        return "вчера, " + formatter.string(from: date)
    }
    formatter.dateFormat = "d MMM, HH:mm"
    return formatter.string(from: date)
}

public func historySizeText(_ bytes: Int) -> String {
    let count = max(0, bytes)
    if count < 1000 { return "\(count) " + countedWord(count, one: "байт", few: "байта", many: "байт") }
    let units = ["КБ", "МБ", "ГБ", "ТБ"]
    var value = Double(count) / 1000
    var unit = 0
    while value >= 1000 && unit < units.count - 1 { value /= 1000; unit += 1 }
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: "ru_RU")
    formatter.numberStyle = .decimal
    formatter.usesGroupingSeparator = false
    formatter.maximumFractionDigits = 1
    return (formatter.string(from: NSNumber(value: value)) ?? String(value)) + " " + units[unit]
}

@MainActor public func historyApplicationName(bundleID: String?) -> String {
    guard let bundleID = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundleID.isEmpty else { return "Источник неизвестен" }
    if let url = historyApplicationURL(bundleID: bundleID) { return historyApplicationName(at: url) }
    let last = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    return last.prefix(1).uppercased() + last.dropFirst()
}

@MainActor func historyApplicationURL(bundleID: String?) -> URL? {
    guard let bundleID else { return nil }
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) { return url }
    let systemPaths = ["com.apple.finder": "/System/Library/CoreServices/Finder.app", "com.apple.Safari": "/Applications/Safari.app", "com.apple.Terminal": "/System/Applications/Utilities/Terminal.app", "com.apple.mail": "/System/Applications/Mail.app"]
    guard let path = systemPaths[bundleID], let bundle = Bundle(path: path), bundle.bundleIdentifier == bundleID else { return nil }
    return bundle.bundleURL
}

func historyApplicationName(at url: URL) -> String {
    if let bundle = Bundle(url: url) {
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let name = bundle.object(forInfoDictionaryKey: key) as? String, !name.isEmpty { return name }
        }
    }
    return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "", options: [.anchored, .backwards])
}

public func historyJoinTitle(count: Int, canJoin: Bool) -> String {
    let noun = countedWord(count, one: "запись", few: "записи", many: "записей")
    let result = canJoin ? (count % 10 == 1 && count % 100 != 11 ? "вставится одним текстом" : "вставятся одним текстом") : "картинки и файлы нельзя склеить"
    return "\(count) \(noun) — \(result)"
}
