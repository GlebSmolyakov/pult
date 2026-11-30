import Foundation
import ClipboardModule

@MainActor func filteringAndSorting() throws {
    let store = try makeStore()
    let a = try insert(store, "Hello WORLD", now: 1)
    let b = try insert(store, "world hello again", now: 2)
    _ = try insert(store, "world only", now: 3)
    try store.setPinned(id: a, true)
    let model = HistoryModel(store: store)
    model.records = try store.list()
    model.query = "  WORLD hELLo  "
    check(model.filtered.map(\.id) == [a, b])
    model.query = "absent"
    check(model.filtered.isEmpty)
    _ = try insert(store, String(repeating: "x", count: 4000) + " hidden", now: 4)
    model.records = try store.list()
    model.query = "hidden"
    check(model.filtered.isEmpty)
}
