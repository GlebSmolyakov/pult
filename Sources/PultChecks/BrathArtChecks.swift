import AppKit
import BrathArt

func brathArtChecks() throws {
    check(BrathGlow(device: nil) == nil, "Без Metal свечение недоступно без падения")
    let notch = CGRect(x: 771.5, y: 0, width: 185, height: 32)
    expectEqual(BrathGeometry.wingWidth, 41.5)
    expectEqual(BrathGeometry.compact(notch: notch), CGRect(x: 730, y: 0, width: 268, height: 32))
    expectEqual(BrathGeometry.expanded(notch: notch), CGRect(x: 674, y: 0, width: 380, height: 188))
    let camera = BrathGeometry.notchPath(notch: notch)
    expectEqual(pathFingerprint(BrathGeometry.compactPath(notch: notch)), 6947578966133121309)
    expectEqual(pathFingerprint(BrathGeometry.expandedPath(notch: notch)), 745667477084716618)
    expectEqual(pathFingerprint(camera), 13681473297011574487)
    let shifted = notch.offsetBy(dx: 100, dy: 20)
    expectEqual(BrathGeometry.compact(notch: shifted), BrathGeometry.compact(notch: notch).offsetBy(dx: 100, dy: 20))
    expectEqual(BrathGeometry.expanded(notch: shifted), BrathGeometry.expanded(notch: notch).offsetBy(dx: 100, dy: 20))
    expectEqual(BrathGeometry.compact(notch: CGRect(x: 0, y: 0, width: 200, height: 32)).width, 283)
    let fixtures: [(BrathPose, String, UInt64)] = [
        (.run(frame: 0), "Бег", 10304288979644236136),
        (.eat(frame: 0), "Еда", 4429192577812542651),
        (.squint, "Снимок", 1577515813965398307),
        (.sleep(frame: 0), "Сон", 16845399279713298559),
        (.sad, "Грусть", 5489696989971778636),
        (.hop(frame: 0), "Подскок", 10304288979644236136),
        (.portrait, "Портрет", 15589485991743859974)
    ]
    let palette: [UInt32] = [0x87583E, 0xB87543, 0xE2A260, 0xF5C788, 0xFFE6B8, 0x302325, 0xFFF5DD, 0xE79F86, 0xCC884F, 0xF4F6F8]
    for (pose, name, fingerprint) in fixtures {
        let sprite = brathSprite(pose)
        var hash: UInt64 = 14695981039346656037
        for row in sprite.pixels { for ink in row { hash = (hash ^ UInt64(ink + 1)) &* 1099511628211 } }
        expectEqual(hash, fingerprint)
        let portrait = pose == .portrait
        expectEqual(sprite.pixels[0].count, portrait ? 40 : 16)
        expectEqual(sprite.pixels.count, portrait ? 44 : (pose == .sad ? 13 : 12))
        let running: Bool
        switch pose { case .run, .hop: running = true; default: running = false }
        let local = sprite.pixels.enumerated().reduce(CGRect.null) { bounds, row in
            row.element.enumerated().reduce(bounds) { result, cell in
                cell.element < 0 ? result : result.union(CGRect(x: cell.offset * 2, y: row.offset * 2, width: 2, height: 2))
            }
        }
        check(!local.isNull && !local.isEmpty, "\(name): спрайт не пуст")
        let origin = CGPoint(x: portrait ? 700 : (running ? 738 : 736), y: portrait ? 58 : 16 - local.midY)
        let bounds = local.offsetBy(dx: origin.x, dy: origin.y)
        if !portrait {
            check(bounds.height <= 24 && bounds.minY >= 3 && bounds.maxY <= 29 && abs(bounds.midY - 16) < 0.001, "\(name): высота ≤24, центр 16, отступы ≥3")
        }
        if case .sleep = pose { check((12...14).contains(bounds.height), "Сон: клубок высотой 12–14 точек") }
        let form = portrait ? BrathGeometry.expandedPath(notch: notch) : BrathGeometry.compactPath(notch: notch)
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
    for frame in [-1, 1, 42] {
        expectEqual(brathSprite(.run(frame: frame)).pixels, brathSprite(.run(frame: 0)).pixels)
        expectEqual(brathSprite(.eat(frame: frame)).pixels, brathSprite(.eat(frame: 0)).pixels)
        expectEqual(brathSprite(.sleep(frame: frame)).pixels, brathSprite(.sleep(frame: 0)).pixels)
        expectEqual(brathSprite(.hop(frame: frame)).pixels, brathSprite(.run(frame: 0)).pixels)
    }
    let sign = CGRect(x: 750, y: 2, width: 8, height: 8).insetBy(dx: -2, dy: -2)
    let form = BrathGeometry.compactPath(notch: notch)
    var signClearance = true
    for y in stride(from: sign.minY, through: sign.maxY, by: 0.5) {
        for x in stride(from: sign.minX, through: sign.maxX, by: 0.5) {
            let point = CGPoint(x: x, y: y)
            if !form.contains(point) || camera.contains(point) { signClearance = false }
        }
    }
    check(signClearance, "Знак сна: отступ ≥2 точки")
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
