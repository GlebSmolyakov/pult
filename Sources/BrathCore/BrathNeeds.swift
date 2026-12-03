import Foundation

public struct BrathNeeds: Codable, Equatable {
    public var fullness: Int { didSet { fullness = Self.clamp(fullness) } }
    public var energy: Int { didSet { energy = Self.clamp(energy) } }
    public var mood: Int { didSet { mood = Self.clamp(mood) } }

    public init(fullness: Int = 8, energy: Int = 8, mood: Int = 8) {
        self.fullness = Self.clamp(fullness)
        self.energy = Self.clamp(energy)
        self.mood = Self.clamp(mood)
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(fullness: try values.decode(Int.self, forKey: .fullness), energy: try values.decode(Int.self, forKey: .energy), mood: try values.decode(Int.self, forKey: .mood))
    }

    private static func clamp(_ value: Int) -> Int { min(8, max(0, value)) }
}

public enum BrathAttention {
    case hover, snap
}

public struct BrathLife: Codable, Equatable {
    public private(set) var needs: BrathNeeds
    private var fullnessSeconds: TimeInterval = 0
    private var energySeconds: TimeInterval = 0
    private var lonelySeconds: TimeInterval = 0
    private var sleepSeconds: TimeInterval = 0
    private var lastHover: TimeInterval?

    public init(needs: BrathNeeds = BrathNeeds(fullness: 8, energy: 8, mood: 8)) {
        self.needs = needs
    }

    public mutating func awake(for seconds: TimeInterval) {
        guard seconds.isFinite, seconds > 0 else { return }
        needs.fullness -= Self.steps(for: seconds, accumulated: &fullnessSeconds, interval: 90 * 60)
        needs.energy -= Self.steps(for: seconds, accumulated: &energySeconds, interval: 60 * 60)
        needs.mood -= Self.steps(for: seconds, accumulated: &lonelySeconds, interval: 60 * 60)
    }

    public mutating func asleep(for seconds: TimeInterval) {
        guard seconds.isFinite, seconds > 0 else { return }
        needs.energy += Self.steps(for: seconds, accumulated: &sleepSeconds, interval: 10 * 60)
    }

    public mutating func feed(at: TimeInterval) {
        if needs.fullness <= 2 {
            needs.mood += 2
            lonelySeconds = 0
        }
        needs.fullness += 1
    }

    public mutating func attention(_ kind: BrathAttention, at: TimeInterval) {
        guard at.isFinite else { return }
        switch kind {
        case .hover:
            if let lastHover, at >= lastHover, at - lastHover < 10 * 60 { return }
            lastHover = at
        case .snap: break
        }
        needs.mood += 1
        lonelySeconds = 0
    }

    public var isSad: Bool { needs.mood <= 2 || needs.fullness <= 1 }

    private static func steps(for seconds: TimeInterval, accumulated: inout TimeInterval, interval: TimeInterval) -> Int {
        let total = accumulated + seconds
        accumulated = total.truncatingRemainder(dividingBy: interval)
        return Int(min(8, (total / interval).rounded(.down)))
    }
}
