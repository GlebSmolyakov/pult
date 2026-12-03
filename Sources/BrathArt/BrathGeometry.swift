import AppKit

public struct BrathGeometry {
    public static let wingWidth: CGFloat = 41.5
    public static let spriteOffsetTowardNotch: CGFloat = 2.25

    public static func compact(notch: CGRect) -> CGRect {
        CGRect(x: notch.minX - wingWidth, y: notch.minY, width: notch.width + wingWidth * 2, height: 32)
    }

    public static func expanded(notch: CGRect) -> CGRect {
        CGRect(x: notch.midX - 190, y: notch.minY, width: 380, height: 188)
    }

    public static func expandedPath(notch: CGRect) -> CGPath {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 664, y: 0))
        path.curve(to: NSPoint(x: 674, y: 10), controlPoint1: NSPoint(x: 669.523, y: 0), controlPoint2: NSPoint(x: 674, y: 4.477))
        path.line(to: NSPoint(x: 674, y: 164))
        path.curve(to: NSPoint(x: 698, y: 188), controlPoint1: NSPoint(x: 674, y: 177.255), controlPoint2: NSPoint(x: 684.745, y: 188))
        path.line(to: NSPoint(x: 1030, y: 188))
        path.curve(to: NSPoint(x: 1054, y: 164), controlPoint1: NSPoint(x: 1043.255, y: 188), controlPoint2: NSPoint(x: 1054, y: 177.255))
        path.line(to: NSPoint(x: 1054, y: 10))
        path.curve(to: NSPoint(x: 1064, y: 0), controlPoint1: NSPoint(x: 1054, y: 4.477), controlPoint2: NSPoint(x: 1058.477, y: 0))
        path.close()
        var transform = CGAffineTransform(translationX: notch.midX - 864, y: notch.minY)
        return path.cgPath.copy(using: &transform)!
    }

    public static func compactPath(notch: CGRect) -> CGPath {
        let body = compact(notch: notch)
        let path = NSBezierPath()
        let x = body.minX, right = body.maxX, top = body.minY, bottom = body.maxY
        let radius: CGFloat = 12
        path.move(to: CGPoint(x: x - 6, y: top))
        path.curve(to: CGPoint(x: x, y: top + 6), controlPoint1: CGPoint(x: x, y: top), controlPoint2: CGPoint(x: x, y: top))
        path.line(to: CGPoint(x: x, y: bottom - radius))
        path.curve(to: CGPoint(x: x + radius, y: bottom), controlPoint1: CGPoint(x: x, y: bottom - radius * 0.45), controlPoint2: CGPoint(x: x + radius * 0.45, y: bottom))
        path.line(to: CGPoint(x: right - radius, y: bottom))
        path.curve(to: CGPoint(x: right, y: bottom - radius), controlPoint1: CGPoint(x: right - radius * 0.45, y: bottom), controlPoint2: CGPoint(x: right, y: bottom - radius * 0.45))
        path.line(to: CGPoint(x: right, y: top + 6))
        path.curve(to: CGPoint(x: right + 6, y: top), controlPoint1: CGPoint(x: right, y: top), controlPoint2: CGPoint(x: right, y: top))
        path.close()
        return path.cgPath
    }

    public static func notchPath(notch: CGRect) -> CGPath {
        let path = NSBezierPath()
        let x = notch.minX, right = notch.maxX, top = notch.minY, bottom = notch.maxY
        path.move(to: CGPoint(x: x - 6, y: top))
        path.curve(to: CGPoint(x: x, y: top + 6), controlPoint1: CGPoint(x: x, y: top), controlPoint2: CGPoint(x: x, y: top))
        path.line(to: CGPoint(x: x, y: bottom - 10))
        path.curve(to: CGPoint(x: x + 10, y: bottom), controlPoint1: CGPoint(x: x, y: bottom - 4), controlPoint2: CGPoint(x: x + 4, y: bottom))
        path.line(to: CGPoint(x: right - 10, y: bottom))
        path.curve(to: CGPoint(x: right, y: bottom - 10), controlPoint1: CGPoint(x: right - 4, y: bottom), controlPoint2: CGPoint(x: right, y: bottom - 4))
        path.line(to: CGPoint(x: right, y: top + 6))
        path.curve(to: CGPoint(x: right + 6, y: top), controlPoint1: CGPoint(x: right, y: top), controlPoint2: CGPoint(x: right, y: top))
        path.close()
        return path.cgPath
    }
}
