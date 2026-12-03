import AppKit
import BrathArt

func brathArtChecks() throws {
    check(BrathGlow(device: nil) == nil, "Без Metal свечение недоступно без падения")
    let notch = CGRect(x: 771.5, y: 0, width: 185, height: 32)
    expectEqual(BrathGeometry.wingWidth, 41.5)
    expectEqual(BrathGeometry.compact(notch: notch), CGRect(x: 730, y: 0, width: 268, height: 32))
    let camera = BrathGeometry.notchPath(notch: notch)
    let form = BrathGeometry.compactPath(notch: notch)
    expectEqual(pathFingerprint(BrathGeometry.compactPath(notch: notch)), 6947578966133121309)
    expectEqual(pathFingerprint(camera), 13681473297011574487)
    let shifted = notch.offsetBy(dx: 100, dy: 20)
    expectEqual(BrathGeometry.compact(notch: shifted), BrathGeometry.compact(notch: notch).offsetBy(dx: 100, dy: 20))
    expectEqual(BrathGeometry.compact(notch: CGRect(x: 0, y: 0, width: 200, height: 32)).width, 283)
    let cycles: [(String, [BrathPose])] = [
        ("Бег", (0..<4).map { .run(frame: $0) }),
        ("Моргание", (0..<2).map { .idle(frame: $0) }),
        ("Засыпание", (0..<3).map { .fallAsleep(frame: $0) }),
        ("Дыхание во сне", (0..<2).map { .sleep(frame: $0) }),
        ("Потягивание", (0..<3).map { .wake(frame: $0) }),
        ("Жевание", (0..<3).map { .eat(frame: $0) }),
        ("Подскок", (0..<3).map { .hop(frame: $0) }),
        ("Кувырок", (0..<3).map { .play(kind: .tumble, frame: $0) }),
        ("Умывание", (0..<3).map { .play(kind: .groom, frame: $0) })
    ]
    for (name, poses) in cycles {
        expectEqual(poses[0].frameCount, poses.count)
        for frame in [Int.min, -1, 0, 1, 42, Int.max] {
            let index = (frame % poses.count + poses.count) % poses.count
            expectEqual(poses[0].atFrame(frame), poses[index])
            let raw: BrathPose
            switch poses[0] {
            case .run: raw = .run(frame: frame)
            case .eat: raw = .eat(frame: frame)
            case .hop: raw = .hop(frame: frame)
            case .idle: raw = .idle(frame: frame)
            case .fallAsleep: raw = .fallAsleep(frame: frame)
            case .sleep: raw = .sleep(frame: frame)
            case .wake: raw = .wake(frame: frame)
            case .play(let kind, _): raw = .play(kind: kind, frame: frame)
            default: raw = poses[0]
            }
            check(brathSprite(raw).pixels == brathSprite(poses[index]).pixels, "\(name): циклический индекс")
        }
        for first in poses.indices {
            for second in poses.indices where second > first {
                check(brathSprite(poses[first]).pixels != brathSprite(poses[second]).pixels, "\(name): кадры \(first) и \(second) различаются")
            }
        }
    }
    let fixtures: [(BrathPose, String, UInt64?)] = [
        (.lie, "Лёжа", nil),
        (.run(frame: 0), "Бег", 10304288979644236136),
        (.eat(frame: 0), "Еда", 4429192577812542651),
        (.squint, "Снимок", 1577515813965398307),
        (.hop(frame: 0), "Подскок", 10304288979644236136)
    ] + cycles.flatMap { name, poses in poses.enumerated().map { ($0.element, "\(name), кадр \($0.offset)", nil) } }
    let palette: [UInt32] = [0x87583E, 0xB87543, 0xE2A260, 0xF5C788, 0xFFE6B8, 0x302325, 0xFFF5DD, 0xE79F86, 0xCC884F, 0xF4F6F8]
    for (pose, name, fingerprint) in fixtures {
        let sprite = brathSprite(pose)
        var hash: UInt64 = 14695981039346656037
        for row in sprite.pixels { for ink in row { hash = (hash ^ UInt64(ink + 1)) &* 1099511628211 } }
        if let fingerprint { expectEqual(hash, fingerprint) }
        check(sprite.pixels.joined().allSatisfy { (-1..<palette.count).contains($0) }, "\(name): только палитра прототипа")
        expectEqual(sprite.pixels[0].count, 16)
        expectEqual(sprite.pixels.count, 12)
        let local = sprite.pixels.enumerated().reduce(CGRect.null) { bounds, row in
            row.element.enumerated().reduce(bounds) { result, cell in
                cell.element < 0 ? result : result.union(CGRect(x: cell.offset * 2, y: row.offset * 2, width: 2, height: 2))
            }
        }
        check(!local.isNull && !local.isEmpty, "\(name): спрайт не пуст")
        let origin = CGPoint(x: notch.minX - BrathGeometry.wingWidth / 2 + BrathGeometry.spriteOffsetTowardNotch - local.midX, y: 16 - local.midY)
        let bounds = local.offsetBy(dx: origin.x, dy: origin.y)
        check(bounds.height <= 24 && bounds.minY >= 3 && bounds.maxY <= 29 && abs(bounds.midY - 16) < 0.001, "\(name): высота ≤24, центр 16, отступы ≥3")
        var clearance = true
        for iy in 0...Int(bounds.height * 2) {
            for ix in 0...Int(bounds.width * 2) {
                let point = CGPoint(x: bounds.minX + CGFloat(ix) / 2, y: bounds.minY + CGFloat(iy) / 2)
                for step in 0..<32 {
                    let angle = CGFloat(step) * .pi / 16
                    let probe = CGPoint(x: point.x + cos(angle) * 3, y: point.y + sin(angle) * 3)
                    if !form.contains(probe) || camera.contains(probe) { clearance = false }
                }
            }
        }
        let right = bounds.offsetBy(dx: notch.maxX + BrathGeometry.wingWidth / 2 - BrathGeometry.spriteOffsetTowardNotch - bounds.midX, dy: 0)
        for iy in 0...Int(right.height * 2) {
            for ix in 0...Int(right.width * 2) {
                let point = CGPoint(x: right.minX + CGFloat(ix) / 2, y: right.minY + CGFloat(iy) / 2)
                for step in 0..<32 {
                    let angle = CGFloat(step) * .pi / 16
                    let probe = CGPoint(x: point.x + cos(angle) * 3, y: point.y + sin(angle) * 3)
                    if !form.contains(probe) || camera.contains(probe) { clearance = false }
                }
            }
        }
        check(clearance, "\(name): отступ от формы и камеры ≥3 точки")
        for scale: CGFloat in [1, 2] {
            let image = render(sprite, scale: scale)
            expectEqual(image.width, Int(CGFloat(sprite.pixels[0].count * 2) * scale))
            expectEqual(image.height, Int(CGFloat(sprite.pixels.count * 2) * scale))
            let data = try require(image.dataProvider?.data) as Data
            let bytes = [UInt8](data)
            var observed = CGRect.null
            var exact = true
            for y in 0..<image.height {
                for x in 0..<image.width {
                    let ink = sprite.pixels[Int(CGFloat(y) / (2 * scale))][Int(CGFloat(x) / (2 * scale))]
                    let offset = y * image.bytesPerRow + x * 4
                    if ink < 0 {
                        if bytes[offset + 3] != 0 { exact = false }
                    } else {
                        let hex = palette[ink]
                        if bytes[offset] != UInt8((hex >> 16) & 255) || bytes[offset + 1] != UInt8((hex >> 8) & 255) || bytes[offset + 2] != UInt8(hex & 255) || bytes[offset + 3] != 255 { exact = false }
                        observed = observed.union(CGRect(x: CGFloat(x) / scale + origin.x, y: CGFloat(y) / scale + origin.y, width: 1 / scale, height: 1 / scale))
                    }
                }
            }
            check(exact, "\(name): пиксели и палитра совпадают при масштабе \(scale)")
            expectEqual(observed, bounds)
        }
    }

}

private func pathFingerprint(_ path: CGPath) -> UInt64 {
    var hash: UInt64 = 14695981039346656037
    func append(_ value: UInt64) {
        for shift in stride(from: 0, to: 64, by: 8) { hash = (hash ^ ((value >> shift) & 255)) &* 1099511628211 }
    }
    path.applyWithBlock { pointer in
        let element = pointer.pointee
        append(UInt64(element.type.rawValue))
        let count: Int
        switch element.type {
        case .moveToPoint, .addLineToPoint: count = 1
        case .addQuadCurveToPoint: count = 2
        case .addCurveToPoint: count = 3
        case .closeSubpath: count = 0
        @unknown default: count = 0
        }
        for index in 0..<count {
            append(Double(element.points[index].x).bitPattern)
            append(Double(element.points[index].y).bitPattern)
        }
    }
    return hash
}
