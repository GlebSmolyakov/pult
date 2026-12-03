import Foundation

public struct BrathStore {
    private let defaults: UserDefaults
    private let key = "brathLife"

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func load() -> BrathLife {
        guard let data = defaults.data(forKey: key), let life = try? JSONDecoder().decode(BrathLife.self, from: data) else { return BrathLife() }
        return life
    }

    public func save(_ life: BrathLife) {
        guard let data = try? JSONEncoder().encode(life) else { return }
        defaults.set(data, forKey: key)
    }
}
