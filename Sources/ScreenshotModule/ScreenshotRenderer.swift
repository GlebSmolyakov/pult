import AppKit

public enum ShotRenderer {
    public static func bitmap(_ image: CGImage) throws -> NSBitmapImageRep {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: image.width, pixelsHigh: image.height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: image.width * 4, bitsPerPixel: 32),
              let bytes = rep.bitmapData,
              let c = CGContext(data: bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: rep.bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw ShotError.image }
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return rep
    }
    public static func pixelated(_ image: CGImage, regions: [CGRect], blockSize: Int) throws -> CGImage {
        let rep = try bitmap(image)
        guard let bytes = rep.bitmapData else { throw ShotError.image }
        let original = Array(UnsafeBufferPointer(start: bytes, count: rep.bytesPerRow * rep.pixelsHigh))
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let block = max(8, blockSize)
        for region in regions {
            let r = region.integral.intersection(bounds)
            guard !r.isNull, !r.isEmpty else { continue }
            for y in stride(from: Int(r.minY), to: Int(r.maxY), by: block) {
                for x in stride(from: Int(r.minX), to: Int(r.maxX), by: block) {
                    let xEnd = min(x + block, Int(r.maxX)), yEnd = min(y + block, Int(r.maxY))
                    var red = 0, green = 0, blue = 0, count = 0
                    var originals = Set<UInt32>()
                    for row in y..<yEnd {
                        for col in x..<xEnd {
                            let i = row * rep.bytesPerRow + col * 4
                            red += Int(original[i]); green += Int(original[i + 1]); blue += Int(original[i + 2]); count += 1
                            originals.insert(UInt32(original[i]) << 16 | UInt32(original[i + 1]) << 8 | UInt32(original[i + 2]))
                        }
                    }
                    var rgb = UInt32((red / count / 32) * 32) << 16 | UInt32((green / count / 32) * 32) << 8 | UInt32((blue / count / 32) * 32)
                    while originals.contains(rgb) { rgb = (rgb + 1) & 0xffffff }
                    for row in y..<yEnd {
                        for col in x..<xEnd {
                            let i = row * rep.bytesPerRow + col * 4
                            bytes[i] = UInt8((rgb >> 16) & 255); bytes[i + 1] = UInt8((rgb >> 8) & 255); bytes[i + 2] = UInt8(rgb & 255); bytes[i + 3] = 255
                        }
                    }
                }
            }
        }
        guard let result = rep.cgImage else { throw ShotError.image }
        return result
    }
    public static func sanitized(_ image: CGImage, state: ShotState, size: CGSize, scale: CGFloat) throws -> CGImage {
        let bounds = CGRect(origin: .zero, size: size)
        let crop = ShotGeometry.pixels(state.selection, bounds: bounds, scale: scale)
        guard crop.width >= 1, crop.height >= 1, let image = image.cropping(to: crop) else { throw ShotError.image }
        let regions = state.annotations.filter { $0.tool == .blur }.map {
            ShotGeometry.pixels($0.rect, bounds: bounds, scale: scale).offsetBy(dx: -crop.minX, dy: -crop.minY)
        }
        return regions.isEmpty ? image : try pixelated(image, regions: regions, blockSize: Int(18 * scale))
    }
    public static func result(_ image: CGImage, state: ShotState, size: CGSize, scale: CGFloat) throws -> CGImage {
        let rect = ShotGeometry.pixels(state.selection, bounds: CGRect(origin: .zero, size: size), scale: scale)
        guard rect.width >= 1, rect.height >= 1,
              let context = CGContext(data: nil, width: Int(rect.width), height: Int(rect.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw ShotError.image }
        let cropped = try sanitized(image, state: state, size: size, scale: scale)
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -state.selection.minX, y: -state.selection.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        drawAnnotations(state.annotations)
        NSGraphicsContext.restoreGraphicsState()
        guard let result = context.makeImage() else { throw ShotError.image }
        return result
    }
    public static func png(_ image: CGImage) throws -> Data {
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw ShotError.image }
        return data
    }
    @MainActor public static func pasteboardItem(png: Data, transient: Bool = false) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if transient { item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType")) }
        return item
    }
    public static func drawAnnotations(_ annotations: [ShotAnnotation]) {
        for a in annotations {
            guard let start = a.points.first else { continue }
            NSGraphicsContext.saveGraphicsState()
            a.color.setStroke(); a.color.setFill()
            let path = NSBezierPath()
            path.lineWidth = a.width
            path.lineCapStyle = .round; path.lineJoinStyle = .round
            switch a.tool {
            case .crop, .blur: break
            case .rectangle:
                let r = NSBezierPath(rect: a.rect)
                r.lineWidth = a.width; r.stroke()
            case .arrow:
                if let end = a.points.last {
                    path.move(to: start); path.line(to: end); path.stroke()
                    let points = ShotGeometry.arrowHead(from: start, to: end, width: a.width)
                    path.removeAllPoints(); path.move(to: points[0]); path.line(to: points[1]); path.line(to: points[2]); path.stroke()
                }
            case .pencil, .marker:
                if a.tool == .marker { a.color.withAlphaComponent(0.32).setStroke(); path.lineWidth = a.width * 6 }
                path.move(to: start)
                if a.points.count == 1 { path.line(to: CGPoint(x: start.x + 0.1, y: start.y)) }
                else { a.points.dropFirst().forEach { path.line(to: $0) } }
                path.stroke()
            case .text:
                let shadow = NSShadow()
                let rgb = a.color.usingColorSpace(.sRGB) ?? .black
                let luminance = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
                let ink: NSColor = luminance[0] * 0.2126 + luminance[1] * 0.7152 + luminance[2] * 0.0722 < 0.1 ? .white : .black
                shadow.shadowBlurRadius = 3; shadow.shadowOffset = CGSize(width: 0, height: -1); shadow.shadowColor = ink.withAlphaComponent(0.45)
                let font = NSFont.systemFont(ofSize: 17 + a.width * 2, weight: .medium)
                (a.text as NSString).draw(at: start, withAttributes: [.font: font, .foregroundColor: a.color, .shadow: shadow])
            case .number:
                let radius = 13 + a.width
                let circle = NSBezierPath(ovalIn: CGRect(x: start.x - radius, y: start.y - radius, width: radius * 2, height: radius * 2))
                circle.fill(); NSColor.white.setStroke(); circle.lineWidth = 2; circle.stroke()
                let rgb = a.color.usingColorSpace(.deviceRGB) ?? .red
                let ink: NSColor = rgb.redComponent * 0.299 + rgb.greenComponent * 0.587 + rgb.blueComponent * 0.114 > 0.6 ? .black : .white
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: radius, weight: .bold), .foregroundColor: ink]
                let value = String(a.number) as NSString, s = value.size(withAttributes: attrs)
                value.draw(at: CGPoint(x: start.x - s.width / 2, y: start.y - s.height / 2), withAttributes: attrs)
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
