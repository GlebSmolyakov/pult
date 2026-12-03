import AppKit
import BrathArt
import BrathCore

@MainActor
enum BrathCard {
    static let size = CGSize(width: 380, height: 188)

    static func image(needs: BrathNeeds, asleep: Bool) -> CGImage? {
        let image = NSImage(size: size, flipped: true) { _ in
            let amber = NSColor(srgbRed: 0.96, green: 0.78, blue: 0.53, alpha: 1)
            let pale = NSColor(srgbRed: 0.93, green: 0.89, blue: 0.84, alpha: 1)
            let muted = NSColor(srgbRed: 0.75, green: 0.71, blue: 0.65, alpha: 1)
            func text(_ value: String, x: CGFloat, y: CGFloat, size: CGFloat, color: NSColor, weight: NSFont.Weight = .regular) {
                (value as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
            }
            let portrait = NSImage(cgImage: render(brathSprite(.portrait), scale: 2), size: CGSize(width: 80, height: 88))
            portrait.draw(in: CGRect(x: 26, y: 58, width: 80, height: 88), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none])
            text("Brath", x: 134, y: 40, size: 17, color: pale, weight: .semibold)
            let status = asleep ? "Спит · набирается сил" : (needs.fullness <= 1 || needs.mood <= 2 ? "Тихо сидит рядом" : "Всё хорошо · просто рядом")
            text(status, x: 134, y: 65, size: 12, color: muted)
            let rows: [([String], String, Int, CGFloat)] = [
                (["...##...", "..####..", ".###.##.", ".###.##.", ".##.###.", ".##.###.", "..####..", "...##..."], "Сытость", needs.fullness, 92),
                (["....##", "...##.", "..##..", ".#####", "...##.", "..##..", ".##...", ".#...."], "Бодрость", needs.energy, 118),
                ([".##.##.", "#######", "#######", ".#####.", "..###..", "...#..."], "Настроение", needs.mood, 144)
            ]
            for (icon, label, value, y) in rows {
                amber.setFill()
                for (row, line) in icon.enumerated() {
                    for (col, mark) in line.enumerated() where mark == "#" {
                        CGRect(x: 134 + CGFloat(16 - line.count * 2) / 2 + CGFloat(col * 2), y: y - 1 + CGFloat(16 - icon.count * 2) / 2 + CGFloat(row * 2), width: 2, height: 2).fill()
                    }
                }
                text(label, x: 158, y: y - 2, size: 13, color: pale, weight: .medium)
                let number = "\(value)/8" as NSString
                let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular), .foregroundColor: muted]
                number.draw(at: CGPoint(x: 334 - number.size(withAttributes: attributes).width, y: y - 1), withAttributes: attributes)
                for segment in 0..<8 {
                    (segment < value ? amber : NSColor(white: 0.4, alpha: 1)).setFill()
                    NSBezierPath(roundedRect: CGRect(x: 158 + CGFloat(segment) * 22.5, y: y + 16, width: 18.5, height: 4), xRadius: 2, yRadius: 2).fill()
                }
            }
            return true
        }
        var rect = CGRect(origin: .zero, size: size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
