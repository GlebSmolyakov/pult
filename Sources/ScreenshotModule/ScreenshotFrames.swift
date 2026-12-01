import AppKit

@MainActor private final class ShotMailCanvas: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedRed: 0.24, green: 0.38, blue: 0.46, alpha: 1).setFill(); bounds.fill()
        let r = CGRect(x: 250, y: 150, width: 1228, height: 820)
        NSColor.textBackgroundColor.setFill(); NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14).fill()
        NSColor.windowBackgroundColor.setFill(); CGRect(x: 250, y: 915, width: 1228, height: 55).fill()
        func label(_ text: String, _ p: CGPoint, _ size: CGFloat = 19, _ weight: NSFont.Weight = .regular) {
            (text as NSString).draw(at: p, withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor.labelColor])
        }
        label("Новое письмо", CGPoint(x: 290, y: 930), 18, .semibold)
        for (i, c) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            c.setFill(); NSBezierPath(ovalIn: CGRect(x: 1370 + i * 24, y: 938, width: 12, height: 12)).fill()
        }
        label("Кому: team@example.org", CGPoint(x: 300, y: 864))
        label("Тема: Согласование макета Пульта", CGPoint(x: 300, y: 820))
        NSColor.separatorColor.setFill(); CGRect(x: 290, y: 805, width: 1148, height: 1).fill()
        label("Добрый день!", CGPoint(x: 420, y: 750), 24, .semibold)
        label("Посмотрите новый макет и отметьте важные детали.", CGPoint(x: 420, y: 680), 22)
        label("Личные данные: договор № 4281 / 2026", CGPoint(x: 490, y: 555), 20)
        label("Все комментарии остаются прямо на изображении.", CGPoint(x: 420, y: 480), 21)
        label("Спасибо! До встречи в четверг.", CGPoint(x: 420, y: 350), 21)
        label("Отправить", CGPoint(x: 300, y: 190), 16, .semibold)
    }
}

@MainActor public enum ScreenshotFrames {
    public static func renderToolbar(to folder: URL, appearance: NSAppearance) throws {
        let size = CGSize(width: 720, height: 300)
        let canvas = ShotMailCanvas(frame: CGRect(origin: .zero, size: size))
        canvas.appearance = appearance
        guard let sourceRep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) else { throw ShotError.image }
        appearance.performAsCurrentDrawingAppearance { canvas.cacheDisplay(in: canvas.bounds, to: sourceRep) }
        guard let source = sourceRep.cgImage else { throw ShotError.image }
        let editor = ShotEditorView(image: source, size: size, scale: 1, state: ShotState(selection: CGRect(x: 50, y: 150, width: 620, height: 100)))
        editor.appearance = appearance
        editor.tool = .blur
        guard let toolbar = editor.subviews.first,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ShotToolbarStyle.size.width * 2), pixelsHigh: Int(ShotToolbarStyle.size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { throw ShotError.image }
        rep.size = toolbar.bounds.size
        editor.layoutSubtreeIfNeeded()
        appearance.performAsCurrentDrawingAppearance { editor.cacheDisplay(in: toolbar.frame, to: rep) }
        guard let image = rep.cgImage else { throw ShotError.image }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try ShotRenderer.png(image).write(to: folder.appendingPathComponent("s8-toolbar.png"), options: .atomic)
    }
    public static func run(arguments: [String]) throws {
        guard arguments.count >= 2, arguments[0] == "--render-screenshot-frames" else { throw ShotError.arguments }
        let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)
        var name: NSAppearance.Name = .aqua
        if arguments.count > 2 {
            guard arguments.count == 4, arguments[2] == "--appearance", ["light", "dark"].contains(arguments[3]) else { throw ShotError.arguments }
            name = arguments[3] == "dark" ? .darkAqua : .aqua
        }
        guard let appearance = NSAppearance(named: name) else { throw ShotError.image }
        NSApp.appearance = appearance
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let size = CGSize(width: 1728, height: 1117)
        func capture(_ view: NSView) throws -> CGImage {
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3456, pixelsHigh: 2234, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { throw ShotError.image }
            rep.size = size
            view.appearance = appearance; view.layoutSubtreeIfNeeded()
            appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
            guard let image = rep.cgImage else { throw ShotError.image }
            return image
        }
        let canvas = ShotMailCanvas(frame: CGRect(origin: .zero, size: size))
        let source = try capture(canvas)
        let r = CGRect(x: 360, y: 290, width: 990, height: 500)
        let annotations: [ShotAnnotation] = [
            ShotAnnotation(tool: .rectangle, points: [CGPoint(x: 410, y: 666), CGPoint(x: 1030, y: 716)]),
            ShotAnnotation(tool: .arrow, points: [CGPoint(x: 1210, y: 640), CGPoint(x: 1070, y: 684)], color: .systemBlue, width: 4),
            ShotAnnotation(tool: .text, points: [CGPoint(x: 790, y: 741)], text: "Согласовать сегодня"),
            ShotAnnotation(tool: .blur, points: [CGPoint(x: 480, y: 546), CGPoint(x: 900, y: 587)]),
            ShotAnnotation(tool: .pencil, points: [CGPoint(x: 440, y: 445), CGPoint(x: 460, y: 424), CGPoint(x: 480, y: 450), CGPoint(x: 500, y: 427), CGPoint(x: 530, y: 448)], color: .systemGreen),
            ShotAnnotation(tool: .marker, points: [CGPoint(x: 422, y: 487), CGPoint(x: 965, y: 487)], color: .systemYellow),
            ShotAnnotation(tool: .number, points: [CGPoint(x: 1120, y: 746)], number: 1),
            ShotAnnotation(tool: .number, points: [CGPoint(x: 1120, y: 565)], number: 2),
            ShotAnnotation(tool: .number, points: [CGPoint(x: 1120, y: 360)], number: 3)
        ]
        let editor = ShotEditorView(image: source, size: size, scale: 2, state: ShotState(selection: r))
        func save(_ name: String) throws { try ShotRenderer.png(capture(editor)).write(to: folder.appendingPathComponent(name + ".png"), options: .atomic) }
        editor.selectingPreview = true; editor.replaceState(ShotState(selection: r))
        try save("s1-selecting")
        editor.selectingPreview = false; editor.tool = .blur; editor.replaceState(ShotState(selection: r, annotations: annotations))
        try save("s2-editor")
        editor.tool = .text
        editor.beginText(at: CGPoint(x: 640, y: 605), value: "Здесь уточнить срок")
        try save("s3-text")
        editor.commitText(); editor.tool = .crop
        try save("s4-handles")
        let result = try ShotRenderer.result(source, state: editor.state, size: size, scale: 2)
        try ShotRenderer.png(result).write(to: folder.appendingPathComponent("result.png"), options: .atomic)
        let edited = editor.state
        editor.replaceState(ShotState())
        let file = URL(fileURLWithPath: "/tmp/Screenshot-2026-11-30-19-22-43.png")
        editor.savedMessage = ShotExportAttempt(data: Data(), copied: true).message(file: .success(file))
        try save("s5-saved")
        editor.savedMessage = nil; editor.replaceState(edited)
        editor.errorMessage = ShotExportAttempt.copyError
        try save("s6-copy-error")
        editor.errorMessage = ShotExportAttempt(data: Data(), copied: false).message(file: .success(file))
        try save("s7-file-copy-error")
        try renderToolbar(to: folder, appearance: appearance)
    }
}
