import AppKit

public struct HistoryRowPalette {
    public let background: NSColor
    public let text: NSColor
    public let secondary: NSColor

    public static func tabColors(dark: Bool, selected: Bool) -> HistoryRowPalette {
        let background = dark ? (selected ? 0x555555 : 0x333333) : (selected ? 0xFFFFFF : 0xE3E3E3)
        func color(_ hex: Int) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        let text = color(dark ? 0xFFFFFF : 0x202020)
        return HistoryRowPalette(background: color(background), text: text, secondary: text)
    }

    public static func colors(dark: Bool, selected: Bool, active: Bool, hovered: Bool = false) -> HistoryRowPalette {
        func color(_ hex: Int) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        let values: (Int, Int, Int)
        if selected && active { values = dark ? (0x274D75, 0xFFFFFF, 0xD5E4F4) : (0x175EA8, 0xFFFFFF, 0xE6EFF8) }
        else if selected { values = dark ? (0x3B4654, 0xFFFFFF, 0xD8E0EA) : (0xDCE4ED, 0x162435, 0x34485E) }
        else if hovered { values = dark ? (0x313131, 0xFFFFFF, 0xA3A3A3) : (0xE3E3E3, 0x202020, 0x656565) }
        else { values = dark ? (0x292929, 0xFFFFFF, 0xB0B0B0) : (0xF5F5F5, 0x162435, 0x45576B) }
        return HistoryRowPalette(background: color(values.0), text: color(values.1), secondary: color(values.2))
    }
}
