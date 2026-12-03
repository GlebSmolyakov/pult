import LayoutModule

func layoutMacRussianChecks() throws {
    let mac = "com.apple.keylayout.Russian"
    let win = "com.apple.keylayout.RussianWin"
    let abc = "com.apple.keylayout.ABC"

    expectEqual(LayoutLanguage(sourceID: mac), .russian)
    expectEqual(LayoutLanguage(sourceID: win), .russian)
    expectEqual(LayoutLanguage(sourceID: abc), .english)
    for unsupported in ["com.apple.keylayout.US", "com.apple.keylayout.Russian-Phonetic", "com.apple.keylayout.Ukrainian", ""] {
        check(LayoutLanguage(sourceID: unsupported) == nil, unsupported)
    }

    expectEqual(LayoutLanguage.russianSourceID(enabled: []), win)
    expectEqual(LayoutLanguage.russianSourceID(enabled: [abc, mac]), mac)
    expectEqual(LayoutLanguage.russianSourceID(enabled: [mac]), mac)
    expectEqual(LayoutLanguage.russianSourceID(enabled: [abc, win]), win)
    expectEqual(LayoutLanguage.russianSourceID(enabled: [mac, win]), win)
    expectEqual(LayoutLanguage.russianSourceID(enabled: [abc, "com.apple.keylayout.Russian-Phonetic"]), win)

    let table = try LayoutTable(russianSourceID: mac)
    expectEqual(table.sourceID(for: .russian), mac)
    expectEqual(table.sourceID(for: .english), abc)
    expectEqual(table.convert("ghbdtn", from: .english), "привет")
    expectEqual(table.convert("руддщ", from: .russian), "hello")
    expectEqual(try LayoutTable(russianSourceID: win).sourceID(for: .russian), win)
}
