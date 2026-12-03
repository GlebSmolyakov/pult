import AppKit

public enum BrathPose: Equatable {
    case run(frame: Int), eat(frame: Int), squint, sleep(frame: Int), sad, hop(frame: Int), portrait
}

private enum Mood: String, CaseIterable {
    case idleLight = "idle-light", idleDark = "idle-dark", eat, snap, sleep, sad, hover, screen
}

private func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

public struct PixelSprite {
    public private(set) var pixels: [[Int]]

    init(width: Int, height: Int) {
        pixels = Array(repeating: Array(repeating: -1, count: width), count: height)
    }

    mutating func box(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ ink: Int) {
        guard width > 0, height > 0, x < pixels[0].count, y < pixels.count, x + width > 0, y + height > 0 else { return }
        for row in max(0, y)..<min(pixels.count, y + height) {
            for col in max(0, x)..<min(pixels[0].count, x + width) { pixels[row][col] = ink }
        }
    }

    mutating func stamp(_ pattern: [String], x: Int, y: Int, ink: Int, border: Int? = nil) {
        let cells = pattern.enumerated().flatMap { row, line in
            line.enumerated().compactMap { col, value in value == "." ? nil : (x + col, y + row) }
        }
        if let border {
            for (col, row) in cells {
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] { box(col + dx, row + dy, 1, 1, border) }
            }
        }
        for (col, row) in cells { box(col, row, 1, 1, ink) }
    }

    mutating func oval(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ ink: Int) {
        for row in y..<(y + height) {
            for col in x..<(x + width) {
                let dx = (Double(col - x) + 0.5) / Double(width) * 2 - 1
                let dy = (Double(row - y) + 0.5) / Double(height) * 2 - 1
                if dx * dx + dy * dy <= 1 { box(col, row, 1, 1, ink) }
            }
        }
    }
}

private struct SpriteArt {
    func hamster(_ state: Mood) -> PixelSprite {
        var sprite = PixelSprite(width: 16, height: state == .sad ? 13 : 12)
        if state == .sleep {
            sprite.oval(1, 6, 13, 6, 0)
            sprite.oval(2, 6, 11, 5, 2)
            sprite.oval(4, 9, 8, 2, 4)
            sprite.oval(6, 6, 3, 3, 0)
            sprite.oval(11, 6, 3, 3, 0)
            sprite.box(7, 7, 1, 1, 7)
            sprite.box(12, 7, 1, 1, 7)
            sprite.oval(6, 8, 8, 4, 0)
            sprite.oval(7, 8, 6, 3, 4)
            sprite.stamp(["#.#", ".#."], x: 7, y: 8, ink: 5)
            sprite.stamp(["#.#", ".#."], x: 10, y: 8, ink: 5)
            sprite.oval(9, 10, 4, 2, 0)
            sprite.box(9, 11, 3, 1, 3)
            sprite.box(4, 11, 3, 1, 8)
            return sprite
        }
        if state == .sad {
            sprite.oval(1, 3, 4, 2, 0)
            sprite.oval(11, 3, 4, 2, 0)
            sprite.box(2, 4, 2, 1, 7)
            sprite.box(12, 4, 2, 1, 7)
            sprite.oval(1, 5, 14, 7, 0)
            sprite.oval(2, 5, 12, 6, 2)
            sprite.oval(3, 6, 10, 5, 3)
            sprite.oval(2, 9, 5, 3, 4)
            sprite.oval(8, 9, 6, 3, 4)
            sprite.oval(5, 9, 6, 3, 4)
            sprite.box(5, 8, 1, 2, 5)
            sprite.box(10, 8, 1, 2, 5)
            sprite.box(4, 8, 2, 1, 0)
            sprite.box(9, 8, 2, 1, 0)
            sprite.box(7, 10, 1, 1, 7)
            sprite.box(7, 11, 2, 1, 1)
            sprite.oval(3, 11, 4, 2, 0)
            sprite.oval(9, 11, 4, 2, 0)
            sprite.box(4, 12, 2, 1, 3)
            sprite.box(10, 12, 2, 1, 3)
            return sprite
        }
        let running = state == .idleLight || state == .idleDark || state == .screen
        if running {
            sprite.oval(3, 0, 3, 3, 0)
            sprite.oval(9, 0, 3, 3, 0)
            sprite.box(4, 1, 1, 1, 7)
            sprite.box(10, 1, 1, 1, 7)
            sprite.oval(2, 2, 11, 9, 0)
            sprite.oval(3, 2, 9, 8, 2)
            sprite.oval(4, 3, 7, 3, 3)
            sprite.oval(2, 5, 5, 4, 4)
            sprite.oval(8, 5, 5, 4, 4)
            sprite.oval(5, 8, 5, 3, 4)
            sprite.box(4, 2, 3, 4, 4)
            sprite.box(8, 2, 3, 4, 4)
            sprite.box(5, 3, 1, 2, 5)
            sprite.box(9, 3, 1, 2, 5)
            sprite.box(5, 3, 1, 1, 6)
            sprite.box(9, 3, 1, 1, 6)
            sprite.box(7, 6, 1, 1, 7)
            sprite.oval(2, 7, 3, 2, 0)
            sprite.oval(10, 7, 3, 2, 0)
            sprite.box(3, 8, 1, 1, 3)
            sprite.box(11, 8, 1, 1, 3)
            sprite.box(4, 11, 3, 1, 8)
            sprite.box(8, 10, 3, 1, 8)
            return sprite
        }
        let squeezed = state == .snap
        let earY = squeezed ? 1 : 0
        let headY = squeezed ? 3 : 2
        sprite.oval(3, earY, 3, 3, 0)
        sprite.oval(10, earY, 3, 3, 0)
        sprite.box(4, earY + 1, 1, 1, 7)
        sprite.box(11, earY + 1, 1, 1, 7)
        sprite.oval(2, headY, 12, squeezed ? 8 : 9, 0)
        sprite.oval(3, headY, 10, squeezed ? 7 : 8, 2)
        sprite.oval(4, headY + 1, 8, 3, 3)
        sprite.oval(2, headY + 3, 5, 4, 4)
        sprite.oval(8, headY + 3, state == .eat ? 7 : 6, 4, 4)
        sprite.oval(5, 8, 6, 3, 4)
        if state == .snap {
            sprite.oval(3, 4, 10, 5, 4)
            sprite.box(7, 7, 1, 1, 7)
            sprite.stamp(["#.", ".#"], x: 7, y: 8, ink: 5)
            sprite.oval(3, 7, 2, 2, 0)
            sprite.oval(11, 7, 2, 2, 0)
            sprite.stamp(["#..", ".#.", "#.."], x: 4, y: 4, ink: 5)
            sprite.stamp(["..#", ".#.", "..#"], x: 9, y: 4, ink: 5)
            sprite.box(4, 10, 3, 1, 8)
            sprite.box(10, 10, 3, 1, 8)
        } else {
            sprite.stamp([".#.", "#.#"], x: 4, y: 3, ink: 5)
            sprite.stamp([".#.", "#.#"], x: 9, y: 3, ink: 5)
            sprite.box(7, 4, 1, 1, 7)
            sprite.box(5, 5, 6, 6, -1)
            sprite.box(7, 5, 1, 1, 5)
            sprite.stamp(["..##", ".###", ".###", "###.", "###."], x: 6, y: 5, ink: 9)
            sprite.box(7, 7, 2, 1, 5)
            sprite.box(5, 5, 1, 1, 9)
            sprite.oval(3, 7, 3, 3, 0)
            sprite.oval(10, 6, 3, 3, 0)
            sprite.box(4, 8, 1, 1, 3)
            sprite.box(11, 7, 1, 1, 3)
            sprite.box(3, 11, 3, 1, 8)
            sprite.box(10, 11, 3, 1, 8)
        }
        return sprite
    }

    func portrait() -> PixelSprite {
        var sprite = PixelSprite(width: 40, height: 44)
        sprite.oval(7, 1, 10, 10, 0)
        sprite.oval(25, 2, 10, 9, 0)
        sprite.oval(9, 2, 6, 7, 3)
        sprite.oval(27, 3, 6, 6, 3)
        sprite.box(11, 3, 3, 3, 7)
        sprite.box(28, 4, 3, 2, 7)
        sprite.oval(1, 6, 38, 34, 0)
        sprite.oval(2, 6, 36, 32, 2)
        sprite.oval(8, 7, 26, 18, 3)
        sprite.oval(2, 20, 17, 15, 4)
        sprite.oval(22, 19, 18, 16, 4)
        sprite.oval(10, 29, 21, 11, 4)
        sprite.box(16, 35, 10, 4, 6)
        sprite.box(14, 19, 3, 4, 5)
        sprite.box(28, 19, 3, 4, 5)
        sprite.box(15, 19, 1, 1, 6)
        sprite.box(29, 19, 1, 1, 6)
        sprite.box(20, 24, 5, 2, 5)
        sprite.box(22, 26, 1, 2, 5)
        sprite.stamp(["#...#", ".###."], x: 19, y: 27, ink: 1)
        sprite.box(6, 25, 3, 2, 7)
        sprite.box(35, 24, 2, 2, 7)
        sprite.oval(3, 27, 8, 7, 0)
        sprite.oval(4, 27, 6, 5, 3)
        sprite.stamp(["######..", "#######.", "########", "########", "..######", "...#####", "..######", ".#######"], x: 26, y: 29, ink: 9, border: 5)
        sprite.box(32, 30, 2, 1, 6)
        sprite.box(31, 29, 1, 1, 0)
        sprite.box(27, 31, 4, 1, 1)
        sprite.box(29, 35, 3, 1, 1)
        sprite.oval(34, 32, 5, 6, 0)
        sprite.oval(35, 32, 3, 4, 3)
        sprite.box(10, 40, 7, 3, 0)
        sprite.box(11, 40, 6, 2, 8)
        sprite.box(25, 40, 7, 3, 0)
        sprite.box(25, 40, 6, 2, 8)
        return sprite
    }

}

public func brathSprite(_ pose: BrathPose) -> PixelSprite {
    let art = SpriteArt()
    switch pose {
    case .run, .hop: return art.hamster(.idleLight)
    case .eat: return art.hamster(.eat)
    case .squint: return art.hamster(.snap)
    case .sleep: return art.hamster(.sleep)
    case .sad: return art.hamster(.sad)
    case .portrait: return art.portrait()
    }
}

public func render(_ sprite: PixelSprite, scale: CGFloat) -> CGImage {
    precondition(scale.isFinite && scale > 0, "Масштаб должен быть положительным")
    let width = Int(ceil(CGFloat(sprite.pixels[0].count * 2) * scale))
    let height = Int(ceil(CGFloat(sprite.pixels.count * 2) * scale))
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setShouldAntialias(false)
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: scale, y: -scale)
    let palette: [NSColor] = [color(0x87583E), color(0xB87543), color(0xE2A260), color(0xF5C788), color(0xFFE6B8), color(0x302325), color(0xFFF5DD), color(0xE79F86), color(0xCC884F), color(0xF4F6F8)]
    for (row, line) in sprite.pixels.enumerated() {
        for (col, ink) in line.enumerated() where ink >= 0 {
            context.setFillColor(palette[ink].cgColor)
            context.fill(CGRect(x: col * 2, y: row * 2, width: 2, height: 2))
        }
    }
    return context.makeImage()!
}
