# Запись видео в снимках — план реализации

> **Для исполнителей:** обязательный навык — superpowers:subagent-driven-development (рекомендуется) или superpowers:executing-plans; шаги отмечаются флажками `- [ ]`. В этом проекте задачи исполняют кодеры codex-orchestra, § «Исполнение».

**Цель:** режим «Записать видео» в снимках Хомяка: область → запись H.264 MP4 → стоп ⇧⌘7 → файл в буфере; микрофон кнопкой или удержанием пробела, кольцо Aura, пока микрофон включён.

**Архитектура:** новое живёт в `ScreenshotModule` (выбор области, захват, запись, кольцо) и `PultCore` (логика удержания пробела). Захват — `SCStream` с фильтром «дисплей минус приложения Хомяка», кодирование на лету через `AVAssetWriter`. Пробел ловит существующий перехват клавиатуры `LayoutModule` через общий `SpaceHoldCenter` из `PultCore`, поэтому модули не зависят друг от друга. Кольцо — шейдер Aura (LiveKit, Apache 2.0) в Metal, собирается из строки исходника, как `Sources/BrathArt/BrathGlow.swift`.

**Стек:** SwiftPM (tools 6.0, language mode 5), macOS 15+, ScreenCaptureKit, AVFoundation, Accelerate (vDSP), Metal/MetalKit, AppKit.

**Спека:** `docs/superpowers/specs/2026-12-03-screen-recording-design.md`. Живой макет кольца — `docs/superpowers/specs/2026-12-03-screen-recording-voice-mock.html`. Исполнитель читает обе.

## Global Constraints

- Минимум macOS 15.0 (`Package.swift`): `showMouseClicks` и `captureMicrophone` у `SCStreamConfiguration` без `#available`.
- Хомяк в песочнице: писать можно только в настоящий `~/Screenshots`, путь — `ShotFiles.directory()`.
- Сочетание по умолчанию ⇧⌘7: `KeyCombo(keyCode: UInt32(kVK_ANSI_7), carbonModifiers: UInt32(shiftKey | cmdKey))`, ключ настроек `videoHotkey`, имя владельца «Запись видео».
- Файл `Video-yyyy-MM-dd-HH-mm-ss.mp4` в `~/Screenshots`, коллизии — суффикс `-2`, `-3` как у `ShotFiles.destination`. Пишется во временный `.Video-yyyy-MM-dd-HH-mm-ss.mp4.part` рядом, после закрытия контейнера переименовывается.
- H.264 в MP4, до 30 кадров/с, 1 пиксель на точку, длинная сторона выхода ≤ 1920, размеры чётные. Звук — AAC моно 48 кГц.
- Цель размера: минута работы с экраном 1080p ≤ ~10 МБ.
- Пробел: порог удержания 0,25 с; перехватывается только голый пробел (keyCode 49, без ⌘⌃⌥⇧) и только во время записи.
- Микрофон в начале каждой записи выключен, выбор не запоминается. До первого включения в записи не открывается; после — открыт до конца записи, в выключенные моменты в ролик идёт тишина.
- Сама останавливается: блокировка экрана, сон, отключён дисплей области, свободно < 1 000 000 000 байт. Записанное сохраняется и идёт в буфер.
- В ролик не попадают окна приложений `local.pult` и `local.pult.brath`.
- Кольцо: цвет `#1FD5F9`, colorShift 0.05, blur 0.2, шейдер без изменений, холст 150 точек (плотность ≤ 2 пикселя на точку), белый значок микрофона 36 точек, центр кольца — в 70 точках под нижним краем области.
- Тексты дословно из спеки: «Записать видео», «Микрофон», «Записать», «Сохраняю…», «Видео в буфере · 0:42 · 8 МБ», «Показать в Finder», подсказка «Или держите пробел во время записи».
- Проверки — таргет `PultChecks` (`check`, `expectEqual`, `require` из `Sources/PultChecks/main.swift`). Каждый новый набор регистрируется парой в списке `main.swift` и в быстром прогоне `swift run -c debug PultChecks --video-checks` (заводит задача 1).
- Уведомление об авторстве Aura с полным текстом Apache 2.0 лежит в `Contents/Resources/ThirdParty/LiveKit-Aura-NOTICE.txt` приложения.

## Review Focus

1. ⌃Пробел (смена раскладки), ⌘Пробел (Spotlight), ⇧Пробел во время записи работают как без записи. Тест — задача 2.
2. Быстрый набор с перекрытием клавиш: «a b», пробел отпущен после нажатия «b». Символы приходят в программу в исходном порядке, переключатель раскладки видит пробел как границу слова. Тест — задача 6.
3. Запись остановлена, пока пробел нажат и ещё не решено «держит или печатает»: пробел не теряется, микрофон гаснет. Тесты — задачи 2 и 9.
4. Рамка меньше 16 точек или с нечётным размером в пикселях: весь экран / чётные размеры, кодировщик не падает. Тест — задача 1.
5. Микрофон за запись ни разу не включали: в файле сплошная тихая звуковая дорожка, ролик играет в браузере и Telegram. Доступ к микрофону запрещён: выключатель гаснет, плашка ведёт в настройки. Тесты — задачи 7 и 9.

## Порядок

| Волна | Задачи | Зависят от |
|---|---|---|
| 1 | 1 Модель · 2 Удержание пробела · 3 Кольцо · 4 Настройки и права · 5 Файл в истории | — |
| 2 | 6 Пробел в перехвате раскладки · 7 Движок записи · 8 Выбор области и панель | 6 ← 2; 7 ← 1, 3; 8 ← 1 |
| 3 | 9 Сессия, индикатор, итог, сбои | все |
| 4 | Живая проверка | 9 |

Задачи одной волны не правят одни и те же файлы, кроме строки регистрации в `Sources/PultChecks/main.swift` (сливается вручную).

---

### Task 1: Модель видео — файлы, геометрия, кодировщик, тексты

**Files:**
- Create: `Sources/ScreenshotModule/VideoModel.swift`
- Create: `Sources/PultChecks/VideoChecks.swift`
- Modify: `Sources/PultChecks/main.swift` — пара `("video", videoChecks)` и флаг `--video-checks`, который гоняет только видео-наборы

**Interfaces:**
- Produces:
```swift
public enum VideoFiles {
    public static let minimumFreeBytes: Int64 = 1_000_000_000
    public static func filename(date: Date, timeZone: TimeZone = .current) -> String
    public static func destination(directory: URL, date: Date, timeZone: TimeZone = .current, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL
    public static func temporaryURL(for destination: URL) -> URL
    public static func freeBytes(at directory: URL) -> Int64?        // volumeAvailableCapacityForImportantUsageKey
    public static func hasRoom(freeBytes: Int64?) -> Bool            // nil → true: не смогли прочитать — не мешаем
}
public enum VideoGeometry {
    public static let minimumSide: CGFloat = 16
    public static func isClick(_ selection: CGRect) -> Bool          // любая сторона < 16 точек
    public static func sourceRect(selection: CGRect, displayFrame: CGRect) -> CGRect  // глобальные точки AppKit → точки дисплея с началом сверху слева (SCStreamConfiguration.sourceRect)
    public static func outputSize(points: CGSize, maxLongSide: Int = 1920) -> (width: Int, height: Int)
}
public enum VideoEncoding {
    public static let framesPerSecond: Int32 = 30
    public static func averageBitRate(width: Int, height: Int) -> Int   // max(300_000, 1_200_000 × w×h / (1920×1080))
    public static func videoSettings(width: Int, height: Int) -> [String: Any]
    public static let audioSettings: [String: Any]
}
public enum VideoStopReason: Equatable, Sendable { case user, screenLocked, sleep, displayRemoved, diskFull, appQuit, captureFailed }
public enum VideoText {
    public static func elapsed(_ seconds: TimeInterval) -> String
    public static func size(_ bytes: Int64) -> String                  // 1 МБ = 1 000 000 байт, как в Finder
    public static func saved(duration: TimeInterval, bytes: Int64) -> String
    public static func reason(_ reason: VideoStopReason) -> String?
}
```

- [ ] **Step 1: Write the failing test** — `videoChecks()` в `VideoChecks.swift`:
```swift
let utc = TimeZone(identifier: "UTC")!
let date = Date(timeIntervalSince1970: 1_796_299_445)            // 2026-12-03 12:04:05 UTC
let dir = URL(fileURLWithPath: "/tmp/shots")
expectEqual(VideoFiles.filename(date: date, timeZone: utc), "Video-2026-12-03-12-04-05.mp4")
expectEqual(VideoFiles.destination(directory: dir, date: date, timeZone: utc, exists: { $0.hasSuffix("05.mp4") }).lastPathComponent, "Video-2026-12-03-12-04-05-2.mp4")
expectEqual(VideoFiles.temporaryURL(for: dir.appendingPathComponent("Video-X.mp4")).lastPathComponent, ".Video-X.mp4.part")
check(VideoFiles.hasRoom(freeBytes: nil)); check(!VideoFiles.hasRoom(freeBytes: 999_999_999)); check(VideoFiles.hasRoom(freeBytes: 1_000_000_000))
check(VideoGeometry.isClick(CGRect(x: 0, y: 0, width: 15, height: 300))); check(!VideoGeometry.isClick(CGRect(x: 0, y: 0, width: 16, height: 16)))
expectEqual(VideoGeometry.sourceRect(selection: CGRect(x: 100, y: 200, width: 300, height: 400), displayFrame: CGRect(x: 0, y: 0, width: 1512, height: 982)), CGRect(x: 100, y: 382, width: 300, height: 400))
expectEqual(VideoGeometry.sourceRect(selection: CGRect(x: -1800, y: 1100, width: 640, height: 360), displayFrame: CGRect(x: -1920, y: 982, width: 1920, height: 1080)), CGRect(x: 120, y: 602, width: 640, height: 360))
let sizes = [(1512, 982), (2560, 1440), (301, 201), (1000, 3000), (3000, 1001)].map { VideoGeometry.outputSize(points: CGSize(width: $0.0, height: $0.1)) }
expectEqual(sizes.map { "\($0.width)x\($0.height)" }, ["1512x982", "1920x1080", "300x200", "640x1920", "1920x640"])
expectEqual(VideoEncoding.averageBitRate(width: 1920, height: 1080), 1_200_000)
expectEqual(VideoEncoding.averageBitRate(width: 960, height: 540), 300_000)
expectEqual(VideoEncoding.averageBitRate(width: 320, height: 200), 300_000)
let video = VideoEncoding.videoSettings(width: 1280, height: 720)
expectEqual(video[AVVideoCodecKey] as? AVVideoCodecType, .h264)
let props = try require(video[AVVideoCompressionPropertiesKey] as? [String: Any])
expectEqual(props[AVVideoAverageBitRateKey] as? Int, VideoEncoding.averageBitRate(width: 1280, height: 720))
expectEqual(props[AVVideoExpectedSourceFrameRateKey] as? Int, 30)
expectEqual(props[AVVideoMaxKeyFrameIntervalDurationKey] as? Double, 2)
expectEqual(props[AVVideoProfileLevelKey] as? String, AVVideoProfileLevelH264HighAutoLevel)
expectEqual(VideoEncoding.audioSettings[AVFormatIDKey] as? UInt32, kAudioFormatMPEG4AAC)
expectEqual(VideoEncoding.audioSettings[AVSampleRateKey] as? Double, 48_000)
expectEqual(VideoEncoding.audioSettings[AVNumberOfChannelsKey] as? Int, 1)
expectEqual(VideoEncoding.audioSettings[AVEncoderBitRateKey] as? Int, 64_000)
expectEqual([0, 12.9, 65, 3723].map(VideoText.elapsed), ["0:00", "0:12", "1:05", "1:02:03"])
expectEqual([8_200_000, 8_600_000, 300_000, 1_240_000_000].map { VideoText.size(Int64($0)) }, ["8 МБ", "9 МБ", "1 МБ", "1,2 ГБ"])
expectEqual(VideoText.saved(duration: 42.4, bytes: 8_200_000), "Видео в буфере · 0:42 · 8 МБ")
expectEqual(VideoText.reason(.user), nil); expectEqual(VideoText.reason(.appQuit), nil)
expectEqual(VideoText.reason(.screenLocked), "Остановлено: экран заблокирован")
expectEqual(VideoText.reason(.sleep), "Остановлено: мак уснул")
expectEqual(VideoText.reason(.displayRemoved), "Остановлено: монитор отключён")
expectEqual(VideoText.reason(.diskFull), "Остановлено: на диске меньше 1 ГБ")
expectEqual(VideoText.reason(.captureFailed), "Остановлено: macOS прервала запись")
```
- [ ] **Step 2: Run to verify it fails** — `swift run -c debug PultChecks --video-checks` → ошибка компиляции «cannot find 'VideoFiles'».
- [ ] **Step 3: Implement** `VideoModel.swift` по интерфейсу. `outputSize`: масштаб `min(1, 1920 / длинная сторона)`, каждую сторону округлить вниз до чётного. Видео: `AVVideoCodecType.h264`, ширина, высота, свойства сжатия из теста.
- [ ] **Step 4: Run to verify it passes** — тот же прогон, `0 failures`; затем полный `swift run -c debug PultChecks` — без новых падений.
- [ ] **Step 5: Commit** — `git add Sources/ScreenshotModule/VideoModel.swift Sources/PultChecks/VideoChecks.swift Sources/PultChecks/main.swift`, затем отдельной командой `git commit -m "Видео: модель файлов, геометрии и кодировщика"`.

### Task 2: Удержание пробела — логика и общий центр

**Files:**
- Create: `Sources/PultCore/SpaceHold.swift`
- Create: `Sources/PultChecks/SpaceHoldChecks.swift`
- Modify: `Sources/PultChecks/main.swift` — `("space hold", spaceHoldChecks)`, тоже в `--video-checks`

**Interfaces:**
- Produces:
```swift
public enum SpaceHoldInput: Equatable, Sendable {
    case keyDown(code: UInt16, flags: CGEventFlags, autorepeat: Bool)
    case keyUp(code: UInt16)
    case flagsChanged
    case mouseDown
}
public struct SpaceHoldDecision: Equatable, Sendable {
    public enum Disposition: Equatable, Sendable { case pass, swallow }
    public var current: Disposition           // что делать с обрабатываемым событием
    public var replayHeldSpaceFirst: Bool     // сначала вернуть в поток удержанный keyDown пробела
    public var microphone: Bool?              // true — включить, false — выключить, nil — без изменений
}
public enum SpaceHoldTimerOutcome: Equatable, Sendable { case none, holdBegan, replayHeldSpace }
public struct SpaceHoldGate: Sendable {
    public static let threshold: TimeInterval = 0.25
    public static let spaceKeyCode: UInt16 = 49
    public enum Phase: Equatable, Sendable { case idle, pending(since: TimeInterval), held }
    public init()
    public var armed: Bool
    public private(set) var phase: Phase
    public var deadline: TimeInterval? { get }                 // since + threshold, только в .pending
    public mutating func handle(_ input: SpaceHoldInput, at time: TimeInterval) -> SpaceHoldDecision
    public mutating func timerFired(at time: TimeInterval) -> SpaceHoldTimerOutcome
    public mutating func reset() -> SpaceHoldDecision
}
public final class SpaceHoldCenter: @unchecked Sendable {
    public static let shared: SpaceHoldCenter
    public init(deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) })
    public var isArmed: Bool { get }                           // дешёвое чтение под замком для горячего пути перехвата
    public var isAvailable: Bool { get }
    public func arm(onMicrophone: @escaping (Bool) -> Void)    // сторона записи
    public func disarm()
    public func setAvailable(_ available: Bool)                // сторона перехвата
    public func handle(_ input: SpaceHoldInput, at time: TimeInterval) -> SpaceHoldDecision
    public func timerFired(at time: TimeInterval) -> SpaceHoldTimerOutcome
    public func reset() -> SpaceHoldDecision
    public var deadline: TimeInterval? { get }
}
```

Таблица переходов — её и закрепляют тесты. «Голый пробел» — keyCode 49, во флагах нет `.maskCommand`, `.maskControl`, `.maskAlternate`, `.maskShift`.

| Фаза | Вход | Новая фаза | Решение |
|---|---|---|---|
| pending, `armed == false` | любой | idle | pass + replayHeldSpaceFirst |
| прочая, `armed == false` | любой | idle | pass |
| idle | голый пробел вниз, не автоповтор | pending(t) | swallow |
| idle | прочее | idle | pass |
| pending | пробел вниз, автоповтор | pending | swallow |
| pending | пробел вверх, t < deadline | idle | pass + replayHeldSpaceFirst |
| pending | пробел вверх, t ≥ deadline (таймер опоздал) | idle | swallow, микрофон не трогаем |
| pending | другая клавиша вниз / flagsChanged / mouseDown | idle | pass + replayHeldSpaceFirst |
| held | пробел вниз (автоповтор) | held | swallow |
| held | пробел вверх | idle | swallow, microphone false |
| held | прочее | held | pass |

`timerFired`: pending, armed, t ≥ deadline → held, `.holdBegan`; pending, не armed → idle, `.replayHeldSpace`; иначе `.none`. `reset()`: pending → idle и replayHeldSpaceFirst; held → idle и microphone false. Центр: `disarm()` снимает `armed`; из held сразу доставляет `false`; из pending ничего не делает — ближайший `timerFired` вернёт `.replayHeldSpace`. Смены микрофона центр доставляет только через `deliver`, никогда синхронно из вызова перехвата.

- [ ] **Step 1: Write the failing test** — `spaceHoldChecks()`; вспомогательная `gate()` — `SpaceHoldGate` с `armed = true`:
```swift
let bare: CGEventFlags = []
var g = gate()                                                     // короткое нажатие
expectEqual(g.handle(.keyDown(code: 49, flags: bare, autorepeat: false), at: 0).current, .swallow)
expectEqual(g.handle(.keyUp(code: 49), at: 0.1), SpaceHoldDecision(current: .pass, replayHeldSpaceFirst: true, microphone: nil))
g = gate()                                                         // удержание
_ = g.handle(.keyDown(code: 49, flags: bare, autorepeat: false), at: 0)
expectEqual(g.timerFired(at: 0.2), .none); expectEqual(g.timerFired(at: 0.25), .holdBegan); expectEqual(g.phase, .held)
expectEqual(g.handle(.keyDown(code: 49, flags: bare, autorepeat: true), at: 0.5).current, .swallow)
expectEqual(g.handle(.keyDown(code: 0, flags: bare, autorepeat: false), at: 0.6).current, .pass)
expectEqual(g.handle(.keyUp(code: 49), at: 1.0), SpaceHoldDecision(current: .swallow, replayHeldSpaceFirst: false, microphone: false))
g = gate()                                                         // набор с перекрытием
_ = g.handle(.keyDown(code: 49, flags: bare, autorepeat: false), at: 0)
expectEqual(g.handle(.keyDown(code: 11, flags: bare, autorepeat: false), at: 0.05), SpaceHoldDecision(current: .pass, replayHeldSpaceFirst: true, microphone: nil))
expectEqual(g.handle(.keyUp(code: 49), at: 0.07).current, .pass); expectEqual(g.phase, .idle)
for flags in [CGEventFlags.maskControl, .maskCommand, .maskShift, .maskAlternate] {   // ⌃⌘⇧⌥ + пробел
    g = gate(); expectEqual(g.handle(.keyDown(code: 49, flags: flags, autorepeat: false), at: 0), SpaceHoldDecision(current: .pass, replayHeldSpaceFirst: false, microphone: nil)); expectEqual(g.phase, .idle)
}
g = SpaceHoldGate(); expectEqual(g.handle(.keyDown(code: 49, flags: bare, autorepeat: false), at: 0).current, .pass)   // не armed
for input in [SpaceHoldInput.mouseDown, .flagsChanged] {
    g = gate(); _ = g.handle(.keyDown(code: 49, flags: bare, autorepeat: false), at: 0)
    expectEqual(g.handle(input, at: 0.1).replayHeldSpaceFirst, true); expectEqual(g.phase, .idle)
}
g = gate(); _ = g.handle(.keyDown(code: 49, flags: bare, autorepeat: false), at: 0)
expectEqual(g.handle(.keyUp(code: 49), at: 0.3), SpaceHoldDecision(current: .swallow, replayHeldSpaceFirst: false, microphone: nil))
g = gate(); _ = g.handle(.keyDown(code: 49, flags: bare, autorepeat: false), at: 0); g.armed = false
expectEqual(g.timerFired(at: 0.25), .replayHeldSpace)
g = gate(); _ = g.handle(.keyDown(code: 49, flags: bare, autorepeat: false), at: 0); expectEqual(g.reset().replayHeldSpaceFirst, true)
g = gate(); _ = g.handle(.keyDown(code: 49, flags: bare, autorepeat: false), at: 0); _ = g.timerFired(at: 0.3); expectEqual(g.reset().microphone, false)
var queued: [() -> Void] = []; var mic: [Bool] = []                // центр: доставка только через deliver
let center = SpaceHoldCenter(deliver: { queued.append($0) })
center.arm { mic.append($0) }
_ = center.handle(.keyDown(code: 49, flags: bare, autorepeat: false), at: 0)
expectEqual(center.timerFired(at: 0.25), .holdBegan); expectEqual(mic, []); queued.forEach { $0() }; expectEqual(mic, [true])
queued = []; center.disarm(); queued.forEach { $0() }; expectEqual(mic, [true, false]); check(!center.isArmed)
```
- [ ] **Step 2: Run to verify it fails** — `swift run -c debug PultChecks --video-checks` → «cannot find 'SpaceHoldGate'».
- [ ] **Step 3: Implement** `SpaceHold.swift` по таблице. Центр держит `SpaceHoldGate` и колбэк под `NSLock`.
- [ ] **Step 4: Run to verify it passes** — `0 failures`.
- [ ] **Step 5: Commit** — `git commit -m "Пробел: логика удержания для микрофона"`.

### Task 3: Кольцо Aura — динамика, размещение, шейдер, окно

**Files:**
- Create: `Sources/ScreenshotModule/VoiceAuraDynamics.swift` — динамика, громкость, размещение (без AppKit)
- Create: `Sources/ScreenshotModule/VoiceAuraShader.swift` — исходник Metal строкой
- Create: `Sources/ScreenshotModule/VoiceAuraWindow.swift` — `MTKView` в прозрачной панели
- Create: `Sources/PultChecks/VoiceAuraChecks.swift`
- Modify: `Sources/PultChecks/main.swift` — `("voice aura", voiceAuraChecks)`, тоже в `--video-checks`
- Modify при необходимости: `Package.swift` — `linkerSettings` таргета `ScreenshotModule` (Metal, MetalKit, Accelerate), если автолинковка не сработает

**Interfaces:**
- Produces:
```swift
public struct VoiceAuraUniforms: Equatable { public var time, scale, amplitude, frequency, brightness, opacity, zoom: Float }
public struct VoiceAuraDynamics {
    public init(reduceMotion: Bool)
    public private(set) var level: Float, activity: Float, presence: Float, phase: Float
    public var isVisible: Bool { get }                         // opacity > 0.002
    public mutating func step(dt: TimeInterval, time: TimeInterval, live: Bool, targetLevel: Float) -> VoiceAuraUniforms
}
public enum VoiceAuraLevel { public static func level(samples: UnsafeBufferPointer<Float>) -> Float }
public enum VoiceAuraPlacement {
    public static let canvas: CGFloat = 150, gap: CGFloat = 70
    public static func frame(selection: CGRect, screen: CGRect) -> CGRect    // глобальные точки AppKit
}
@MainActor public final class VoiceAuraWindow {
    public init?()                                             // nil без устройства Metal
    public func show(selection: CGRect, screen: CGRect)
    public func update(live: Bool, level: Float)
    public func close()
}
public enum VoiceAuraRender {                                  // для проверки и сверки кадров
    public static func image(uniforms: VoiceAuraUniforms, dark: Bool, pixels: Int) -> CGImage?
}
```

Динамика — построчно из макета (`voice-mock.html`, функция `frame`), константы не менять:
```
dt = min(0.05, dt)
level += (target − level) × min(1, dt × 20)
speaking = level > 0.08 ? 1 : 0
activity += (speaking − activity) × min(1, dt × (speaking > activity ? 7 : 2))
presence += ((live ? 1 : 0) − presence) × min(1, dt × (live ? 9 : 6))
opacity = 1 − (1 − min(1, presence))³ ;  zoom = 0.7 + 0.3 × opacity
phase += dt × (reduceMotion ? 4 : mix(20, 70, activity))        → time
pulse = 1.75 + 0.25 × sin(time × π / 0.35)
scale = mix(0.3, 0.28 + 0.12 × level, activity)
brightness = mix(reduceMotion ? 1.75 : pulse, 1.5, activity)
amplitude = mix(1.0, 0.75, activity) ;  frequency = mix(0.7, 1.25, activity)
```
Громкость: RMS через `vDSP_rmsqv`, дБ = 20·log10(rms), `level = clamp((dB + 50) / 40, 0, 1)`.
Размещение: центр холста — `(selection.midX, selection.minY − 70)`. Если холст вылезает за низ `screen`, центр — `(selection.midX, selection.minY + 75)` (внутри области у нижнего края). По X холст сдвигается внутрь `screen`.

Шейдер: GLSL-блок макета переносится в MSL с той же математикой и константами. Фиксированные uniforms как в макете: uSpeed 1, uBlur 0.2, uShape 1, uBloom 0, uSpacing 0.5, uColorShift 0.05, uVariance 0.1, uSmoothing 1, uColor `#1FD5F9`. uMode 0 — тёмное оформление macOS, 1 — светлое (`NSApp.effectiveAppearance`). GLSL `mod` для отрицательных чисел — через свою функцию `x − y·floor(x/y)`; ось Y развернуть, чтобы кадр совпал с макетом. Сборка — `device.makeLibrary(source:options:)`, как в `BrathGlow`. «Уменьшение движения» — `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` при `show`. Окно: `NSPanel` без рамки, не активирующее, `ignoresMouseEvents = true`, прозрачное, без тени, уровень `.statusBar`, на всех столах. `MTKView` 150×150 точек, `drawableSize` — не больше 2 пикселей на точку, до 60 кадров, на паузе, пока `isVisible == false`. Значок — SF Symbol `mic.fill` белым, 36 точек по центру. Прозрачность и масштаб — у слоя-контейнера.

- [ ] **Step 1: Write the failing test** — `voiceAuraChecks()`; вспомогательная `run(_ d: inout VoiceAuraDynamics, seconds:live:level:) -> VoiceAuraUniforms` шагает по 1/60 с:
```swift
var d = VoiceAuraDynamics(reduceMotion: false)
var u = run(&d, seconds: 2, live: true, level: 0)
check(d.activity < 0.01); check(abs(u.scale - 0.3) < 0.005); check(abs(u.amplitude - 1) < 0.01); check(abs(u.frequency - 0.7) < 0.01)
check(u.brightness >= 1.5 && u.brightness <= 2.0); check(u.opacity > 0.99)
u = run(&d, seconds: 0.5, live: true, level: 1)
check(d.activity > 0.95); check(abs(u.scale - 0.40) < 0.01); check(abs(u.amplitude - 0.75) < 0.02); check(abs(u.frequency - 1.25) < 0.02); check(abs(u.brightness - 1.5) < 0.03)
var last = d.phase                                                // фаза растёт без скачков при смене состояния
for _ in 0..<60 { _ = d.step(dt: 1.0 / 60, time: 0, live: true, targetLevel: 0); check(d.phase - last >= 0 && d.phase - last <= 70.0 / 60 + 0.001); last = d.phase }
_ = run(&d, seconds: 1.5, live: false, level: 0); check(!d.isVisible)
var r = VoiceAuraDynamics(reduceMotion: true); let p0 = r.phase
u = run(&r, seconds: 1, live: true, level: 0); check(abs((r.phase - p0) - 4) < 0.05); check(abs(u.brightness - 1.75) < 0.001)
expectEqual([Float](repeating: 0, count: 480).withUnsafeBufferPointer { VoiceAuraLevel.level(samples: $0) }, 0)
check(abs((0..<480).map { sin(Float($0) * 0.13) }.withUnsafeBufferPointer { VoiceAuraLevel.level(samples: $0) } - 1) < 0.001)
check(abs([Float](repeating: 0.01, count: 480).withUnsafeBufferPointer { VoiceAuraLevel.level(samples: $0) } - 0.25) < 0.01)
let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
expectEqual(VoiceAuraPlacement.frame(selection: CGRect(x: 400, y: 300, width: 600, height: 400), screen: screen), CGRect(x: 625, y: 155, width: 150, height: 150))
expectEqual(VoiceAuraPlacement.frame(selection: screen, screen: screen), CGRect(x: 681, y: 0, width: 150, height: 150))
expectEqual(VoiceAuraPlacement.frame(selection: CGRect(x: 0, y: 500, width: 100, height: 100), screen: screen), CGRect(x: 0, y: 355, width: 150, height: 150))
if MTLCreateSystemDefaultDevice() != nil {                        // перенос шейдера
    let listening = VoiceAuraUniforms(time: 3, scale: 0.3, amplitude: 1, frequency: 0.7, brightness: 1.75, opacity: 1, zoom: 1)
    let image = try require(VoiceAuraRender.image(uniforms: listening, dark: true, pixels: 300))
    check(alpha(image, x: 150, y: 150) < 0.02)                                                    // центр кольца пустой
    check((0..<72).map { a in alpha(image, x: 150 + Int(90 * cos(Double(a) * .pi / 36)), y: 150 + Int(90 * sin(Double(a) * .pi / 36))) }.max()! > 0.2)
    check([(2, 2), (297, 2), (2, 297), (297, 297)].allSatisfy { alpha(image, x: $0.0, y: $0.1) < 0.02 })
    if let path = ProcessInfo.processInfo.environment["PULT_AURA_SNAPSHOT"] { savePNG(image, to: path) }
}
```
(`alpha` и `savePNG` — вспомогательные функции в том же файле: альфа пикселя 0…1 и запись PNG.)
- [ ] **Step 2: Run to verify it fails** — `swift run -c debug PultChecks --video-checks` → «cannot find 'VoiceAuraDynamics'».
- [ ] **Step 3: Implement** три файла по интерфейсу и правилам выше.
- [ ] **Step 4: Run to verify it passes** — `0 failures`; затем `PULT_AURA_SNAPSHOT=/tmp/aura-listening.png swift run -c debug PultChecks --video-checks` и приложить путь к кадру в отчёт: прораб сверит его с макетом в браузере.
- [ ] **Step 5: Commit** — `git commit -m "Видео: кольцо голоса Aura в Metal"`.

### Task 4: Настройка сочетания, права на микрофон, упаковка лицензии

**Files:**
- Modify: `Sources/PultCore/Settings.swift` — `videoHotkey`, список владельцев в `hotkeyOwner`
- Modify: `Sources/Pult/SettingsView.swift` — строка «Запись видео» в `ScreenshotSettingsView` через `settingsRecorder(_:apply:)`
- Modify: `Resources/Pult.entitlements`, `Resources/Info.plist`, `Resources/ru.lproj/InfoPlist.strings`, `Resources/en.lproj/InfoPlist.strings`
- Create: `Resources/ThirdParty/LiveKit-Aura-NOTICE.txt`
- Modify: `scripts/build.sh` (копия NOTICE в `Contents/Resources/ThirdParty/`), `scripts/release_support.py` (`check_files`, `check_security`)
- Create: `Sources/PultChecks/VideoSettingsChecks.swift`; Modify: `Sources/PultChecks/main.swift` — `("video settings", videoSettingsChecks)`, тоже в `--video-checks`

**Interfaces:**
- Produces: `PultSettings.videoHotkey: KeyCombo` (get/set; сеттер отвергает занятое и совпадающее, как `screenshotHotkey`). `hotkeyOwner(of:excluding:)` знает владельца `("videoHotkey", "Запись видео", videoHotkey)`.

Права: в `Pult.entitlements` добавить `com.apple.security.device.microphone` = true (песочница) и `com.apple.security.device.audio-input` = true (Hardened Runtime). `NSMicrophoneUsageDescription`: в `Info.plist` и `ru.lproj` — «Хомяк записывает голос в видео, только когда вы включили микрофон», в `en.lproj` — «Records your voice into a video only when you turn the microphone on». `check_security`: после сверки прав с исходником явно требовать оба ключа `True` (иначе `ValueError("Нет права на микрофон: " + key)`) и непустой `NSMicrophoneUsageDescription` в `Contents/Info.plist` (иначе `ValueError("Нет описания доступа к микрофону")`); права Brath и помощника не трогать. `check_files`: ожидать каталог `Contents/Resources/ThirdParty` и файл `Contents/Resources/ThirdParty/LiveKit-Aura-NOTICE.txt`. NOTICE: строка об основе (Aura из LiveKit Agents UI, `livekit/components-js`, путь `packages/shadcn/components/agents-ui/agent-audio-visualizer-aura.tsx`), строка авторских прав дословно из LICENSE/NOTICE этого репозитория (не выдумывать), строка об изменениях («перенесено из GLSL в Metal»), полный текст Apache License 2.0.

- [ ] **Step 1: Write the failing test** — `videoSettingsChecks()` на отдельном наборе `UserDefaults`, как в `SettingsReviewChecks.swift`:
```swift
let s = isolatedSettings()
let cmdShift7 = KeyCombo(keyCode: UInt32(kVK_ANSI_7), carbonModifiers: UInt32(shiftKey | cmdKey))
expectEqual(s.videoHotkey, cmdShift7)
s.videoHotkey = s.screenshotHotkey; expectEqual(s.videoHotkey, cmdShift7)           // занято снимком — отказ
expectEqual(s.hotkeyOwner(of: cmdShift7, excluding: "screenshotHotkey"), "Запись видео")
let before = s.screenshotHotkey; s.screenshotHotkey = cmdShift7; expectEqual(s.screenshotHotkey, before)
let free = KeyCombo(keyCode: UInt32(kVK_ANSI_8), carbonModifiers: UInt32(shiftKey | cmdKey)); s.videoHotkey = free; expectEqual(s.videoHotkey, free)
```
- [ ] **Step 2: Run to verify it fails** — `swift run -c debug PultChecks --video-checks` → «value of type 'PultSettings' has no member 'videoHotkey'».
- [ ] **Step 3: Implement** настройку, строку в настройках, права, строки, NOTICE, правки `build.sh` и `release_support.py`.
- [ ] **Step 4: Run to verify it passes** — `0 failures`; затем `scripts/build.sh` и на собранном приложении `python3 scripts/release_support.py check-files <app>` и `check-security <app>` (путь к приложению — из `build.sh`): оба без ошибок, `codesign -d --entitlements :- <app>/Contents/MacOS/Pult` показывает оба ключа микрофона. Если подпись в песочнице кодера невозможна — сказать в отчёте, прораб проверит сам.
- [ ] **Step 5: Commit** — `git commit -m "Видео: сочетание, права на микрофон, лицензия Aura"`.

### Task 5: Ролик в истории буфера как свой файл

**Files:**
- Modify: `Sources/PultCore/ClipboardHistoryHook.swift`
- Modify: `Sources/ClipboardModule/ClipboardWatcher.swift` (и то, что нужно ему для записи `.files`)
- Create: `Sources/PultChecks/VideoHistoryChecks.swift`; Modify: `Sources/PultChecks/main.swift` — `("video history", videoHistoryChecks)`, тоже в `--video-checks`

**Interfaces:**
- Produces:
```swift
extension ClipboardHistoryHook {
    public func registerOwnedFile(_ handler: @escaping (String?, Int, URL, UUID?) -> Bool) -> UUID
    public func captureFile(sourceBundleID: String?, changeCount: Int, url: URL, operation: UUID? = nil) -> Bool
}
```
Поведение — по образцу `registerOwnedScreenshot` / `captureScreenshot(owned: true)`: наблюдатель записывает ровно одну запись `.files` с этим URL для этого `changeCount`, не шлёт Brath `.copied`, соблюдает паузу, исключённые источники, `QuietPasteboard` и `HistoryShutdown` (с `operation` — продолжение резерва). Обычный опрос того же `changeCount` вторую запись не создаёт. Возвращает `false`, если запись не сделана.

- [ ] **Step 1: Write the failing test** — `videoHistoryChecks()` на подменах из `ScreenshotWorkflowChecks.swift` (`ClipboardWatchPasteboard`, отдельные defaults и хранилище, синхронная доставка), подменный отправитель Brath:
```swift
let url = URL(fileURLWithPath: "/tmp/shots/Video-2026-12-03-12-04-05.mp4")
pasteboard.setFileURL(url)                                        // changeCount → N
check(hook.captureFile(sourceBundleID: nil, changeCount: pasteboard.changeCount, url: url))
expectEqual(store.entries.filter { $0.kind == .files }.map(\.fileURLs), [[url]])
expectEqual(brath.sent.filter { $0 == .copied }.count, 0)
watcher.poll(forced: true); expectEqual(store.entries.count, 1)
settings.historyPaused = true; pasteboard.setFileURL(url2)
check(!hook.captureFile(sourceBundleID: nil, changeCount: pasteboard.changeCount, url: url2)); expectEqual(store.entries.count, 1)
settings.historyPaused = false; pasteboard.setFileURL(url3)
let id = try require(shutdown.reserve()); _ = shutdown.begin()
check(hook.captureFile(sourceBundleID: nil, changeCount: pasteboard.changeCount, url: url3, operation: id)); expectEqual(store.entries.count, 2)
pasteboard.setFileURL(url4); check(!hook.captureFile(sourceBundleID: nil, changeCount: pasteboard.changeCount, url: url4))
```
(`url2`…`url4` — соседние имена роликов. Имена полей хранилища, паузы и подмен взять из существующих проверок; утверждения те же.)
- [ ] **Step 2: Run to verify it fails** — «value of type 'ClipboardHistoryHook' has no member 'captureFile'».
- [ ] **Step 3: Implement** хук и обработчик в наблюдателе.
- [ ] **Step 4: Run to verify it passes** — `--video-checks` и полный прогон: `0 failures`, старые проверки истории и снимков зелёные.
- [ ] **Step 5: Commit** — `git commit -m "История буфера: ролик как свой файл"`.

### Task 6: Пробел в перехвате раскладки

**Files:**
- Modify: `Sources/LayoutModule/LayoutModule.swift` (и соседние файлы модуля, если нужно)
- Create: `Sources/PultChecks/LayoutSpaceHoldChecks.swift`; Modify: `Sources/PultChecks/main.swift` — `("layout space hold", layoutSpaceHoldChecks)`, тоже в `--video-checks`

**Interfaces:**
- Consumes: `SpaceHoldCenter`, `SpaceHoldInput`, `SpaceHoldDecision`, `SpaceHoldTimerOutcome` (задача 2).
- Produces: `SpaceHoldCenter.shared.isAvailable == true`, пока перехват раскладки включён и работает.

Правила:
- Центр внедряется (`SpaceHoldCenter.shared` по умолчанию, часы `ProcessInfo.processInfo.systemUptime` — подменяемые для проверок). Когда центр не armed, горячий путь — одно чтение `isArmed`, больше ничего.
- Перехват включился → `setAvailable(true)`; остановка, отказ включения, retire → `setAvailable(false)`.
- Место — `receiveLocked` после ветки отключённого перехвата, проверки своего события и ветки Secure Input, до `admitActivation`. Вход: keyDown/keyUp (autorepeat — `keyboardEventAutorepeat`), flagsChanged, левое и правое нажатие мыши.
- `swallow` на пробел вниз: хранить `event.copy()` как удержанный, завести таймер на потоке перехвата (`CFRunLoopTimer` на run loop «Pult layout events») на `deadline`. Срабатывание — под замком `timerFired`: `.holdBegan` — удержанный выбросить; `.replayHeldSpace` — вернуть его в поток.
- «Вернуть в поток» = пропустить удержанный пробел через обычный конвейер раскладки (остаток `receiveLocked` после шага пробела), а следом — текущее событие. Всё, что конвейер пропускает, отправляется в программу через `markOwnEvent` + `postToPid` строго по порядку; текущий вызов перехвата возвращает `nil`. Если конвейер ставит событие в свою очередь (идёт замена слова) — он сам отдаст его позже. Переключатель раскладки видит возвращённый пробел как обычное нажатие: автозамена по пробелу работает и во время записи.
- `swallow` в фазе held — вернуть `nil`.
- Ветка Secure Input, ветка `tapDisabledByTimeout/UserInput` и остановка: `reset()`; если решение просит вернуть пробел — отправить удержанный в программу напрямую (`postToPid`, конвейер в этих ветках обходится).

- [ ] **Step 1: Write the failing test** — `layoutSpaceHoldChecks()` на обвязке существующих проверок «layout queue» / «layout keyboard safety» (синтетические `CGEvent`, подменённая доставка, подменные часы), центр — отдельный экземпляр с синхронным `deliver`:
```swift
// armed; короткое нажатие пробела внутри слова — тот же результат, что без записи
expectEqual(deliveredText(typing: "ghbdtn ", armed: true), deliveredText(typing: "ghbdtn ", armed: false))
// перекрытие: пробел ↓ 0, «b» ↓ 0.05, пробел ↑ 0.07, «b» ↑ 0.09 → порядок доставки
expectEqual(deliveredKeys(events: [.down(49, 0), .down(11, 0.05), .up(49, 0.07), .up(11, 0.09)], armed: true), ["↓49", "↓11", "↑49", "↑11"])
// удержание: таймер на 0.25 → микрофон true, пробел не доставлен, отпускание проглочено, микрофон false
expectEqual(deliveredKeys(events: [.down(49, 0), .timer(0.25), .up(49, 0.8)], armed: true), []); expectEqual(mic, [true, false])
// ⌃Пробел проходит, как без записи
expectEqual(deliveredKeys(events: [.down(49, 0, flags: .maskControl), .up(49, 0.1)], armed: true), deliveredKeys(events: [.down(49, 0, flags: .maskControl), .up(49, 0.1)], armed: false))
// Secure Input, пока решение не принято: пробел доставлен, микрофон не включался
expectEqual(deliveredKeys(events: [.down(49, 0), .secureInputOn(0.1)], armed: true), ["↓49"]); expectEqual(mic, [])
// доступность
check(centerAfterStart.isAvailable); check(!centerAfterStop.isAvailable)
```
(`deliveredText`, `deliveredKeys`, `mic` — вспомогательные функции поверх существующей обвязки; утверждения как здесь.)
- [ ] **Step 2: Run to verify it fails** — `swift run -c debug PultChecks --video-checks`: новые утверждения красные.
- [ ] **Step 3: Implement** по правилам выше.
- [ ] **Step 4: Run to verify it passes** — `--video-checks`, затем полный прогон: все наборы раскладки («layout», «layout queue», «layout keyboard safety», «layout selection») зелёные.
- [ ] **Step 5: Commit** — `git commit -m "Раскладка: удержание пробела для микрофона записи"`.

### Task 7: Движок записи — захват, кодирование, микрофон

**Files:**
- Create: `Sources/ScreenshotModule/VideoRecorder.swift` — состояние, время, микрофон, тишина, громкость
- Create: `Sources/ScreenshotModule/VideoCapture.swift` — адаптер `SCStream`
- Create: `Sources/ScreenshotModule/VideoWriter.swift` — адаптер `AVAssetWriter`
- Create: `Sources/PultChecks/VideoRecorderChecks.swift`; Modify: `Sources/PultChecks/main.swift` — `("video recorder", videoRecorderChecks)`, тоже в `--video-checks`

**Interfaces:**
- Consumes: `VideoEncoding`, `VideoGeometry` (задача 1), `VoiceAuraLevel` (задача 3).
- Produces:
```swift
public struct VideoCaptureRequest: Equatable, Sendable {
    public var displayID: CGDirectDisplayID; public var sourceRect: CGRect
    public var width: Int; public var height: Int; public var excludedBundleIDs: [String]
}
public protocol VideoStreamSource: AnyObject {
    func start(_ request: VideoCaptureRequest, video: @escaping (CMSampleBuffer) -> Void, audio: @escaping (CMSampleBuffer) -> Void, failed: @escaping (Error) -> Void) async throws
    func enableMicrophone() async throws
    func stop() async
}
public protocol VideoSampleWriter: AnyObject {
    func start(url: URL, width: Int, height: Int) throws
    func appendVideo(_ sample: CMSampleBuffer) -> Bool
    func appendAudio(_ sample: CMSampleBuffer) -> Bool
    func finish(at end: CMTime) async throws
    func cancel()
}
public enum VideoRecorderError: Error, Equatable { case empty, writerFailed }
public final class VideoRecorder: @unchecked Sendable {
    public init(source: VideoStreamSource, writer: VideoSampleWriter)
    public var onLevel: ((Float) -> Void)?                     // на главном потоке, ≤ 60 раз/с, только пока микрофон включён
    public var onFailure: ((Error) -> Void)?
    public func start(_ request: VideoCaptureRequest, temporaryURL: URL) async throws
    public func setMicrophone(_ live: Bool) async throws       // первое true → source.enableMicrophone()
    public func stop() async throws -> TimeInterval            // длительность ролика
}
public final class ScreenCaptureVideoSource: VideoStreamSource
public final class AssetVideoWriter: VideoSampleWriter
```
Правила:
- `ScreenCaptureVideoSource`: `SCContentFilter(display:excludingApplications:exceptingWindows:)` — дисплей по `displayID`, исключены запущенные приложения из `excludedBundleIDs`. Конфигурация: `sourceRect`, `width`, `height`, `minimumFrameInterval = CMTime(value: 1, timescale: 30)`, `showsCursor = true`, `showMouseClicks = true`, `pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange`, `queueDepth = 6`. Выборки — на своей последовательной очереди. `enableMicrophone()` — `captureMicrophone = true` через `updateConfiguration` и выход `.microphone`. Ошибка потока (делегат) → `failed`.
- `AssetVideoWriter`: `AVAssetWriter(outputURL:fileType: .mp4)`, `shouldOptimizeForNetworkUse = true`, видеовход с `VideoEncoding.videoSettings`, звуковой вход с `VideoEncoding.audioSettings`, оба `expectsMediaDataInRealTime = true`. Сессия — с PTS первого кадра.
- В ролик идут только кадры со статусом `SCFrameStatus.complete`, пустые и повторы пропускаются: частота кадров переменная, файл маленький.
- Звук до первого кадра отбрасывается. От первого кадра до стопа звуковая дорожка без дыр, в одном формате — 48 кГц, моно, Float32. Пока микрофон не открыт, рекордер на каждом кадре дописывает сгенерированную тишину до текущего времени. Открытый микрофон переводится в этот формат через `AVAudioConverter`; пока он выключен, выборки обнуляются с тем же временем.
- Громкость — `VoiceAuraLevel.level` по переведённым выборкам, только пока микрофон включён.
- `stop()`: остановить источник, дописать тишину до момента стопа, закрыть входы, `finish(at: stoppedAt)`; кадры и звук позже стопа в ролик не идут; длительность = момент стопа − PTS первого кадра. Ни одного кадра → `cancel()` и `VideoRecorderError.empty`.

- [ ] **Step 1: Write the failing test** — `videoRecorderChecks()` с подменами `FakeSource` (отдаёт синтетические `CMSampleBuffer`: кадры 1280×720 со статусом в вложении, звук 48 кГц стерео Int16) и `FakeWriter` (копит выборки):
```swift
try await recorder.start(request, temporaryURL: tmp); expectEqual(source.startedWith, request)
source.feedVideo(seconds: 2, fps: 30)                             // микрофон не включали
let duration = try await recorder.stop()
check(abs(duration - 2.0) < 0.05); check(writer.audioGaps(maxGap: 0.001).isEmpty)
check(abs(writer.audioCoverage - duration) < 0.05); check(writer.audioSamples.allSatisfy { $0 == 0 })
try await second.setMicrophone(true); try await second.setMicrophone(false); try await second.setMicrophone(true)
expectEqual(source2.enableMicrophoneCalls, 1)
source2.feedAudio(sine: 0.5, seconds: 0.2); try await second.setMicrophone(false); source2.feedAudio(sine: 0.5, seconds: 0.2)
check(writer2.audioSamples(after: switchTime).allSatisfy { $0 == 0 }); check(writer2.audioGaps(maxGap: 0.001).isEmpty)
expectEqual(levelsWhileOff.count, 0); check(levelsWhileOn.allSatisfy { abs($0 - expectedLevel(sine: 0.5)) < 0.05 })
source3.feedVideo(statuses: [.complete, .idle, .complete]); expectEqual(writer3.videoCount, 2)
source4.feedAudio(sine: 0.5, seconds: 0.5); source4.feedVideo(seconds: 1, fps: 30); check(writer4.firstAudioTime >= writer4.firstVideoTime)
do { _ = try await empty.stop(); check(false) } catch { expectEqual(error as? VideoRecorderError, .empty) }; check(emptyWriter.cancelled)
// настоящий писатель без разрешения на запись экрана: 10 с синтетического «набора текста» 1280×720 + тишина
let file = try await encodeSynthetic(writer: AssetVideoWriter(), seconds: 10, width: 1280, height: 720)
let asset = AVURLAsset(url: file)
expectEqual(try await asset.loadTracks(withMediaType: .video).count, 1); expectEqual(try await asset.loadTracks(withMediaType: .audio).count, 1)
check(abs(try await asset.load(.duration).seconds - 10) < 0.1)
check(try FileManager.default.attributesOfItem(atPath: file.path)[.size] as! Int <= 1_100_000)
```
(`encodeSynthetic` рисует строки текста по CoreGraphics в `CVPixelBuffer`, добавляя по символу на кадр. Предел 1,1 МБ — бюджет 1,2 Мбит/с, пересчитанный на 1280×720 и 10 с, с запасом 1,5.)
- [ ] **Step 2: Run to verify it fails** — «cannot find 'VideoRecorder'».
- [ ] **Step 3: Implement** три файла по правилам выше.
- [ ] **Step 4: Run to verify it passes** — `--video-checks`: `0 failures`; размер синтетического ролика — в отчёт.
- [ ] **Step 5: Commit** — `git commit -m "Видео: захват и кодирование на лету"`.

### Task 8: Выбор области и панель перед записью

**Files:**
- Create: `Sources/ScreenshotModule/VideoSelection.swift` — модель выбора (без AppKit) и `VideoSelectionController` (окна затемнения, рамка, панель)
- Modify: `Sources/ScreenshotModule/ScreenshotToolbar.swift` — `ShotToolbarButton` доступен внутри модуля для новой панели, вид кнопок снимков не меняется
- Create: `Sources/PultChecks/VideoSelectionChecks.swift`; Modify: `Sources/PultChecks/main.swift` — `("video selection", videoSelectionChecks)`, тоже в `--video-checks`

**Interfaces:**
- Consumes: `VideoGeometry.isClick` (задача 1), `ShotGeometry.selection(from:to:bounds:scale:)`.
- Produces:
```swift
public struct VideoSelectionResult: Equatable, Sendable {
    public var rect: CGRect; public var screenFrame: CGRect; public var displayID: CGDirectDisplayID; public var microphone: Bool
}
public struct VideoSelectionModel {
    public init(screens: [(frame: CGRect, displayID: CGDirectDisplayID)])
    public private(set) var rect: CGRect?; public var microphone: Bool
    public mutating func mouseDown(at point: CGPoint); public mutating func mouseDragged(to point: CGPoint); public mutating func mouseUp(at point: CGPoint)
    public func confirm() -> VideoSelectionResult?            // nil, пока области нет
}
@MainActor public final class VideoSelectionController {
    public init(dimLevel: Double, spaceHoldAvailable: Bool, hotkeys: HotkeyCenter, requestMicrophone: @escaping (@escaping (Bool) -> Void) -> Void)
    public func begin(completion: @escaping (VideoSelectionResult?) -> Void)   // nil — отмена
    public func cancel()
}
```
Правила:
- На каждый `NSScreen` — окно без рамки поверх всего, залитое чёрным с прозрачностью `dimLevel` (настройка затемнения снимков) поверх живого экрана, без застывшего кадра. Выделенная область прозрачная, курсор — перекрестие.
- Протянули → область (`ShotGeometry.selection`); после отпускания область можно двигать и тянуть за края, как в редакторе снимков. Клик (`VideoGeometry.isClick`) → весь экран под курсором.
- Панель у области — по правилам `positionToolbar()` (снизу, нет места — сверху, в пределах экрана), стиль панели снимков. Выключатель «Микрофон» (SF Symbols `mic` / `mic.slash`), кнопка «Записать». Выключатель каждый раз начинается выключенным. Подсказка «Или держите пробел во время записи» — у выключателя и только при `spaceHoldAvailable`.
- Включение выключателя зовёт `requestMicrophone`; ответ `false` — выключатель обратно в «выкл».
- Return — «Записать», Esc — отмена. Клавиши — временные сочетания `video.return` и `video.escape` в `HotkeyCenter`, снимаются при любом завершении.
- «Записать» закрывает окна затемнения и отдаёт `VideoSelectionResult`.

- [ ] **Step 1: Write the failing test** — `videoSelectionChecks()`:
```swift
let main = (frame: CGRect(x: 0, y: 0, width: 1512, height: 982), displayID: CGDirectDisplayID(1))
let side = (frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080), displayID: CGDirectDisplayID(2))
var m = VideoSelectionModel(screens: [main, side])
expectEqual(m.confirm(), nil); expectEqual(m.microphone, false)
m.mouseDown(at: CGPoint(x: 2000, y: 500)); m.mouseUp(at: CGPoint(x: 2003, y: 502))
expectEqual(m.confirm(), VideoSelectionResult(rect: side.frame, screenFrame: side.frame, displayID: 2, microphone: false))
m = VideoSelectionModel(screens: [main, side])
m.mouseDown(at: CGPoint(x: 10, y: 10)); m.mouseDragged(to: CGPoint(x: 410, y: 310)); m.mouseUp(at: CGPoint(x: 410, y: 310)); m.microphone = true
expectEqual(m.confirm(), VideoSelectionResult(rect: CGRect(x: 10, y: 10, width: 400, height: 300), screenFrame: main.frame, displayID: 1, microphone: true))
m = VideoSelectionModel(screens: [main, side])                    // рамка не выходит за экран, где начали
m.mouseDown(at: CGPoint(x: 1400, y: 100)); m.mouseDragged(to: CGPoint(x: 1700, y: 200)); m.mouseUp(at: CGPoint(x: 1700, y: 200))
expectEqual(m.confirm()?.rect.maxX, 1512)
```
- [ ] **Step 2: Run to verify it fails** — «cannot find 'VideoSelectionModel'».
- [ ] **Step 3: Implement** модель и контроллер.
- [ ] **Step 4: Run to verify it passes** — `--video-checks` и полный прогон: проверки панели снимков зелёные.
- [ ] **Step 5: Commit** — `git commit -m "Видео: выбор области и панель"`.

### Task 9: Сессия записи — индикатор, итог в буфер, сбои, меню

**Files:**
- Create: `Sources/ScreenshotModule/VideoSession.swift` — сессия и её зависимости-протоколы
- Create: `Sources/ScreenshotModule/VideoChrome.swift` — рамка вокруг области, плашка у строки меню
- Modify: `Sources/ScreenshotModule/ScreenshotModule.swift` — сочетание `video.toggle`, публичный вход
- Modify: `Sources/Pult/AppDelegate.swift` — пункт меню, индикатор в строке меню, клик-стоп, завершение приложения, защиты обновления и передачи входа
- Create: `Sources/PultChecks/VideoWorkflowChecks.swift`; Modify: `Sources/PultChecks/main.swift` — `("video workflow", videoWorkflowChecks)`, тоже в `--video-checks`

**Interfaces:**
- Consumes: всё из задач 1–8.
- Produces:
```swift
public enum VideoIndicator: Equatable, Sendable { case idle, recording(elapsed: TimeInterval, microphone: Bool), saving }
extension ScreenshotModule {
    public func toggleVideo()
    public var videoIndicator: VideoIndicator { get }
    public var onVideoChange: (() -> Void)? { get set }
    public var isVideoActive: Bool { get }                     // выбор, запись или сохранение
    public func finishVideoForTermination(_ completion: @escaping () -> Void)
}
```
`VideoSession` (внутренний, `@MainActor`) получает зависимости протоколами, чтобы проверки шли без экрана и микрофона: фабрика рекордера, выбор области, буфер обмена (`clearContents`, `writeObjects`, `changeCount`), хук истории (`captureFile`), отправитель Brath, файловые операции (переместить, удалить, размер), свободное место, часы и таймер, центры уведомлений (`NSWorkspace`, распределённый, приложения), список дисплеев, доступ к микрофону (`AVCaptureDevice`), показ плашки, `SpaceHoldCenter`, кольцо.

Поведение:
1. `toggleVideo()`: простой → нет места (`VideoFiles.hasRoom`) — плашка «На диске меньше 1 ГБ» и всё; иначе проверка разрешения записи экрана как в `captureArea()` (`ShotPermission`), затем выбор области. Во время выбора — отмена. Во время записи — стоп `.user`. Во время сохранения — ничего.
2. Выбор готов → `destination` и `temporaryURL` (задача 1, папка `ShotFiles.directory()`), запрос: `displayID`, `VideoGeometry.sourceRect`, `VideoGeometry.outputSize(points: rect.size)`, `excludedBundleIDs = ["local.pult", "local.pult.brath"]`. `recorder.start`. Рамка вокруг области — линия снаружи области, в стиле рамки выделения снимков, пропускает клики. Индикатор `.recording`, таймер раз в секунду.
3. Микрофон: выбор с `microphone == true` → `setMicrophone(true)` сразу, кольцо всю запись, пробел не трогается. Иначе, если `SpaceHoldCenter.isAvailable`, — `arm { live in … setMicrophone(live) }`. Доступ к микрофону: `notDetermined` — запросить; отказ — выключатель гаснет, плашка «Нет доступа к микрофону» с кнопкой «Открыть настройки» (`x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone`); после отказа при удержании пробела центр снимается до конца записи, пробел обычный.
4. Кольцо создаётся при первом включении микрофона в записи; `VoiceAuraWindow()` вернул `nil` (нет Metal) — запись идёт без кольца. Пока микрофон включён — `VoiceAuraWindow.show(selection:screen:)` и `update(live:level:)` по `recorder.onLevel`; выключили — `update(live: false, …)`, кольцо гаснет само.
5. Стоп (`.user` и любая причина): `disarm`, закрыть рамку, индикатор `.saving` («Сохраняю…»), `HistoryShutdown.reserve()`, `recorder.stop()`, переместить временный файл в `destination` (коллизию пересчитать в момент переноса), размер файла; затем `clearContents()`, `writeObjects([destination as NSURL])`, `captureFile(sourceBundleID: nil, changeCount:, url:, operation:)`, `BrathEventSender.shared.send(.snapped)`, `end(operation:)`. Плашка у строки меню на 3 с: `VideoText.saved(...)`, под ней `VideoText.reason(reason)`, если есть, кнопка «Показать в Finder» → `NSWorkspace.shared.activateFileViewerSelecting([destination])`. `VideoRecorderError.empty` — удалить временный файл, буфер не трогать, плашки нет. Другая ошибка — удалить временный файл, плашка «Не удалось сохранить видео».
6. Сбои → стоп с причиной: `NSWorkspace.willSleepNotification` и `screensDidSleepNotification` — `.sleep`; `sessionDidResignActiveNotification` и распределённое `com.apple.screenIsLocked` — `.screenLocked`; `NSApplication.didChangeScreenParametersNotification`, если `displayID` записи больше нет среди дисплеев — `.displayRemoved`; раз в 5 с свободное место в `~/Screenshots` < 1 ГБ — `.diskFull`; `recorder.onFailure` — `.captureFailed`.
7. Строка меню: при `.recording` элемент строки — переменной ширины, заголовок «● 0:12» (точка `systemRed`), при включённом микрофоне рядом SF Symbol `mic.fill`; меню на время записи снято, клик — `toggleVideo()`. `.saving` — «Сохраняю…». `.idle` — прежний квадратный значок и меню. Синхронизировать и `menuForRendering`.
8. Меню: пункт «Записать видео» после пункта снимка, сочетание из `settings.videoHotkey` (`menuKeyEquivalent` / `menuModifierFlags`), виден, только когда включены «Снимки». Выключили «Снимки» во время записи — `ScreenshotModule.stop()` сначала останавливает запись `.user`.
9. Сочетание `video.toggle` с `settings.videoHotkey`: регистрация в `start()` / `refreshHotkey()`, снятие в `stop()`, пауза на `.pultHotkeyRecordingChanged`, повторная регистрация при смене настроек — всё как у `screenshot.area`. Занято — статус «Запись видео: сочетание занято».
10. Завершение приложения во время записи: `applicationShouldTerminate` → `.terminateLater`, `finishVideoForTermination` (стоп `.appQuit`, тот же итог в буфер), затем существующий `HistoryShutdown.drain`. Там, где `AppDelegate` проверяет `isScreenshotOpen` (обновление, передача входа), проверять и `isVideoActive`.

- [ ] **Step 1: Write the failing test** — `videoWorkflowChecks()` на подменах всех зависимостей сессии:
```swift
session.toggle(); selection.finish(VideoSelectionResult(rect: r, screenFrame: f, displayID: 1, microphone: false))
expectEqual(recorder.request?.excludedBundleIDs.sorted(), ["local.pult", "local.pult.brath"]); check(spaceHold.armed)
expectEqual(indicators.last, .recording(elapsed: 0, microphone: false))
clock.advance(2); recorder.duration = 2; files.sizeAfterMove = 1_000_000
session.toggle(); await session.idle()
expectEqual(files.moves, [(temp, destination)]); expectEqual(pasteboard.objects, [destination as NSURL])
expectEqual(history.files, [(pasteboard.changeCount, destination)]); expectEqual(brath.sent, [.snapped])
expectEqual(toasts.last?.text, "Видео в буфере · 0:02 · 1 МБ"); expectEqual(indicators.suffix(2), [.saving, .idle]); check(!spaceHold.armed)
// кнопка микрофона
startRecording(microphone: true); expectEqual(recorder.microphone, [true]); check(!spaceHold.armed)
// удержание пробела
startRecording(microphone: false); spaceHold.deliver(true); expectEqual(recorder.microphone, [true]); check(aura.live)
expectEqual(indicators.last, .recording(elapsed: 0, microphone: true)); spaceHold.deliver(false); expectEqual(recorder.microphone, [true, false])
// стоп, пока пробел держат
startRecording(microphone: false); spaceHold.deliver(true); session.toggle(); await session.idle(); check(!spaceHold.armed); check(!aura.live)
// причины
for (post, reason) in [(postWillSleep, VideoStopReason.sleep), (postScreenLocked, .screenLocked), (postResignActive, .screenLocked)] {
    startRecording(microphone: false); post(); await session.idle(); expectEqual(toasts.last?.reason, VideoText.reason(reason))
}
startRecording(microphone: false); displays.ids = [1, 2]; postScreenParameters(); check(session.isRecording)
displays.ids = [2]; postScreenParameters(); await session.idle(); expectEqual(toasts.last?.reason, VideoText.reason(.displayRemoved))
startRecording(microphone: false); disk.free = 900_000_000; clock.advance(5); await session.idle(); expectEqual(toasts.last?.reason, VideoText.reason(.diskFull))
disk.free = 900_000_000; session.toggle(); check(!selection.began); expectEqual(toasts.last?.text, "На диске меньше 1 ГБ")
disk.free = 5_000_000_000; microphoneAccess.status = .denied; var granted: Bool?; session.requestMicrophone { granted = $0 }
expectEqual(granted, false); expectEqual(toasts.last?.text, "Нет доступа к микрофону")
startRecording(microphone: false); recorder.stopError = .empty; session.toggle(); await session.idle()
expectEqual(files.removed, [temp]); expectEqual(pasteboard.objects, previousObjects)
startRecording(microphone: false); var finished = false; session.finishForTermination { finished = true }; await session.idle()
check(finished); check(history.files.last?.1 == destination); check(shutdown.pending.isEmpty)
startRecording(microphone: false); session.toggle(); session.toggle(); expectEqual(recorder.stopCalls, 1)   // во время сохранения
```
- [ ] **Step 2: Run to verify it fails** — «cannot find 'VideoSession'».
- [ ] **Step 3: Implement** сессию, рамку и плашку, вход в `ScreenshotModule`, правки `AppDelegate`.
- [ ] **Step 4: Run to verify it passes** — `--video-checks`, затем полный `swift run -c debug PultChecks`: `0 failures`.
- [ ] **Step 5: Commit** — `git commit -m "Видео: сессия записи, индикатор и итог в буфер"`.

---

## Живая проверка (прораб, после задачи 9)

1. Собрать и поставить приложение (`scripts/install.sh`), убедиться, что агент автозапуска поднялся.
2. Сверить кадр кольца из Metal с макетом в браузере (тот же `phase`, тёмное и светлое оформление).
3. Замерить размер минуты записи 1080p на трёх сценариях спеки — набор текста, прокрутка, перетаскивание окна; подобрать `averageBitRate`, если > 10 МБ или текст нечитаем.
4. Владелец проходит раздел спеки «Как поймём, что готово»; размер и итог — в отчёт.

## Исполнение

- Волна — параллельные кодеры codex-orchestra, у каждого своё дерево (`cx worktree <slug> <SHA main>`), проверка точечная: `swift run -c debug PultChecks --video-checks`, полный прогон — в шаге 4 своей задачи.
- После волны прораб забирает правки (`cx take`) в main, сводит строки регистрации в `main.swift`, и три ревьюера смотрят волну целиком: корректность и допущения об окружении (macOS, права, песочница) / радиус поражения (клавиатура, раскладка, история буфера, снимки) / правила и тесты. Круги — пока замечаний меньше, максимум 5.
- Коммит на задачу. Пуш на GitHub — только с согласия владельца.
