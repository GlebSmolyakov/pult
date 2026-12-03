import Foundation
import BrathCore
import BrathProtocol

func brathCoreChecks() {
    var life = BrathLife()
    life.awake(for: 89 * 60); expectEqual(life.needs.fullness, 8)
    life.awake(for: 60); expectEqual(life.needs.fullness, 7)
    var tired = BrathLife(); tired.awake(for: 3 * 3600); expectEqual(tired.needs.energy, 5)
    tired.asleep(for: 20 * 60); expectEqual(tired.needs.energy, 7)
    var frozen = BrathLife(); frozen.asleep(for: 12 * 3600); expectEqual(frozen.needs.fullness, 8); expectEqual(frozen.needs.mood, 8)
    var lonely = BrathLife(); lonely.awake(for: 6 * 3600); check(lonely.isSad, "6 ч без внимания — грустит")
    lonely.attention(.snap, at: 0); expectEqual(lonely.needs.mood, 3)
    var hungry = BrathLife(needs: BrathNeeds(fullness: 1, energy: 8, mood: 8)); check(hungry.isSad, "сытость 1 — грустит")
    hungry.feed(at: 0); expectEqual(hungry.needs.fullness, 2)
    var starving = BrathLife(needs: BrathNeeds(fullness: 2, energy: 8, mood: 2)); starving.feed(at: 0); expectEqual(starving.needs.mood, 4)
    var petted = BrathLife(needs: BrathNeeds(fullness: 8, energy: 8, mood: 4)); petted.attention(.hover, at: 0); petted.attention(.hover, at: 300); expectEqual(petted.needs.mood, 5)
    petted.attention(.hover, at: 601); expectEqual(petted.needs.mood, 6)
    var gate = BrathReactionGate()
    expectEqual(gate.react(to: .copied, at: 0), .eat(glow: true))
    expectEqual(gate.react(to: .copied, at: 60), .chew)
    expectEqual(gate.react(to: .copied, at: 121), .eat(glow: true))
    expectEqual(gate.react(to: .snapped, at: 200), .squint)
    expectEqual(gate.react(to: .copied, at: 201), .none)
    expectEqual(gate.react(to: .layoutFixed, at: 300), .hop)
    let store = BrathStore(defaults: UserDefaults(suiteName: "brath-checks-\(UUID())")!)
    store.save(lonely); expectEqual(store.load(), lonely)
}

func brathCoreBoundaryChecks() throws {
    var bounded = BrathNeeds(fullness: -1, energy: 9, mood: Int.max)
    expectEqual(bounded, BrathNeeds(fullness: 0, energy: 8, mood: 8))
    bounded.fullness = Int.max; bounded.energy = Int.min; bounded.mood = -1
    expectEqual(bounded, BrathNeeds(fullness: 8, energy: 0, mood: 0))
    let decoded = try JSONDecoder().decode(BrathNeeds.self, from: Data(#"{"fullness":-100,"energy":100,"mood":9}"#.utf8))
    expectEqual(decoded, BrathNeeds(fullness: 0, energy: 8, mood: 8))

    var fractional = BrathLife()
    fractional.awake(for: 3599.5)
    expectEqual(fractional.needs.energy, 8)
    fractional.awake(for: 0.5)
    expectEqual(fractional.needs, BrathNeeds(fullness: 8, energy: 7, mood: 7))
    fractional.asleep(for: 599.5)
    expectEqual(fractional.needs.energy, 7)
    fractional.asleep(for: 0.5)
    expectEqual(fractional.needs, BrathNeeds(fullness: 8, energy: 8, mood: 7))
    fractional.awake(for: 1800)
    expectEqual(fractional.needs.fullness, 7)
    let unchanged = fractional
    for invalid in [-1.0, 0, .nan, .infinity, -.infinity] {
        fractional.awake(for: invalid); fractional.asleep(for: invalid)
    }
    expectEqual(fractional, unchanged)

    var reset = BrathLife(needs: BrathNeeds(fullness: 8, energy: 8, mood: 4))
    reset.awake(for: 3599); reset.attention(.snap, at: 3599); reset.awake(for: 3599)
    expectEqual(reset.needs.mood, 5)
    reset.awake(for: 1); expectEqual(reset.needs.mood, 4)
    var wellFed = BrathLife(needs: BrathNeeds(fullness: 3, energy: 8, mood: 4))
    wellFed.awake(for: 3599); wellFed.feed(at: 3599); wellFed.awake(for: 1)
    expectEqual(wellFed.needs.mood, 3)
    var hungry = BrathLife(needs: BrathNeeds(fullness: 2, energy: 8, mood: 2))
    hungry.awake(for: 3599); hungry.feed(at: 3599); hungry.awake(for: 1)
    expectEqual(hungry.needs.mood, 4)
    check(!hungry.isSad, "еда снимает голодную грусть")
    var hover = BrathLife(needs: BrathNeeds(fullness: 8, energy: 8, mood: 4))
    hover.attention(.hover, at: 0); hover.attention(.hover, at: 599.999)
    expectEqual(hover.needs.mood, 5)
    hover.attention(.hover, at: 600); expectEqual(hover.needs.mood, 6)
    hover.attention(.snap, at: 601); expectEqual(hover.needs.mood, 7)
    hover.attention(.hover, at: 602); expectEqual(hover.needs.mood, 7)

    var depleted = BrathLife()
    depleted.awake(for: 100 * 3600)
    expectEqual(depleted.needs, BrathNeeds(fullness: 0, energy: 0, mood: 0))
    depleted.asleep(for: 100 * 3600)
    expectEqual(depleted.needs, BrathNeeds(fullness: 0, energy: 8, mood: 0))
    for index in 0..<20 { depleted.feed(at: Double(index)); depleted.attention(.snap, at: Double(index)) }
    expectEqual(depleted.needs, BrathNeeds())

    var gate = BrathReactionGate()
    expectEqual(gate.react(to: .copied, at: 0), .eat(glow: true))
    expectEqual(gate.react(to: .copied, at: 119.999), .chew)
    expectEqual(gate.react(to: .copied, at: 120), .eat(glow: true))
    expectEqual(gate.react(to: .quit, at: 121), .none)
    expectEqual(gate.react(to: .snapped, at: 300), .squint)
    expectEqual(gate.react(to: .copied, at: 300), .none)
    expectEqual(gate.react(to: .copied, at: 302), .none)
    expectEqual(gate.react(to: .copied, at: 302.001), .eat(glow: true))
    var restoredGate = try JSONDecoder().decode(BrathReactionGate.self, from: JSONEncoder().encode(gate))
    expectEqual(restoredGate.react(to: .copied, at: 303), .chew)

    let suite = "brath-boundaries-\(UUID())"
    let defaults = try require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = BrathStore(defaults: defaults)
    expectEqual(store.load(), BrathLife())
    var partial = BrathLife(needs: BrathNeeds(fullness: 8, energy: 7, mood: 4))
    partial.awake(for: 3599.5); partial.asleep(for: 599.5); partial.attention(.hover, at: 100)
    store.save(partial)
    var restored = store.load()
    expectEqual(restored, partial)
    restored.awake(for: 0.5); partial.awake(for: 0.5)
    restored.asleep(for: 0.5); partial.asleep(for: 0.5)
    restored.attention(.hover, at: 400); partial.attention(.hover, at: 400)
    expectEqual(restored, partial)
    expectEqual(restored.needs.energy, 7)
    expectEqual(restored.needs.mood, 5)
    for key in defaults.persistentDomain(forName: suite)?.keys ?? Dictionary<String, Any>().keys {
        defaults.set(Data("повреждено".utf8), forKey: key)
    }
    expectEqual(store.load(), BrathLife())
}
