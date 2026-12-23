import Foundation

@main
struct HomeWidgetSnapshotTests {
    static func main() throws {
        let raw = ##"{"version":1,"userId":"user-1","currency":"EUR","periodMonth":"2026-12-01","totalSpent":"€180.00","remainingBudget":"€905.00","progress":0.166,"pockets":[{"name":"旅行","spent":200,"budget":125,"currency":"USD","color":"#7458FF"}],"topCategories":[{"name":"食料品","spent":180,"budget":0,"currency":"EUR","color":"#7458FF"}]}"##
        var store: [String: Any] = ["widget_user_id": "user-1", "widget_snapshot_personal_EUR": raw]
        func day(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
            Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }
        func read(_ categories: Bool = false, at now: Date? = nil) -> HomeWidgetSnapshotReader.Values {
            HomeWidgetSnapshotReader.read(value: { store[$0] }, scopeId: "personal", currency: "EUR",
                                          categories: categories, at: now ?? day(2026, 12, 23))
        }
        assert(read().totalSpent == "€180.00")
        assert(read().pockets.first?.currency == "USD")
        assert(read().pockets.first?.spent == 200)
        assert(read().pockets.first?.budget == 125)
        assert(read(true).pockets.first?.currency == "EUR")
        assert(read(true).pockets.first?.spent == 180)
        let usd = PocketData(name: "旅行", spent: 200, budget: 125, color: "#7458FF", currency: "USD", icon: nil)
        let eur = PocketData(name: "旅行", spent: 10, budget: 100, color: "#7458FF", currency: "EUR", icon: nil)
        assert(usd.id != eur.id)
        store["widget_user_id"] = "user-2"
        store["total_spent_personal_EUR"] = "€999.00"
        assert(read().totalSpent == "—")
        store["widget_user_id"] = ""
        assert(read().totalSpent == "—")
        store["widget_user_id"] = "user-1"
        for corrupted in ["{", "{}", raw.replacingOccurrences(of: "EUR", with: "GBP")] {
            store["widget_snapshot_personal_EUR"] = corrupted
            assert(read().totalSpent == "—")
        }

        // Saved by 6.0.3, which knew only the first day of the month.
        store["widget_snapshot_personal_EUR"] = raw
        assert(read(at: day(2026, 12, 31, 23)).totalSpent == "€180.00")
        assert(read().periodEnd == day(2027, 1, 1))
        for ended in [read(at: day(2027, 1, 1)), read(true, at: day(2027, 3, 9))] {
            assert(ended.totalSpent == "—" && ended.remainingBudget == "—")
            assert(ended.pockets.isEmpty && ended.progress == 0 && ended.periodEnd == nil)
        }
        // A month from the 25th, whose end is known to the second: 25 January in Berlin.
        let end = Date(timeIntervalSince1970: 1_800_831_600)
        store["widget_snapshot_personal_EUR"] = raw.replacingOccurrences(
            of: ##""periodMonth":"2026-12-01""##, with: ##""periodMonth":"2026-12-25","periodEndsAt":1800831600"##)
        assert(read(at: end.addingTimeInterval(-1)).totalSpent == "€180.00")
        assert(read(at: end.addingTimeInterval(-1)).periodEnd == end)
        assert(read(at: end).totalSpent == "—")
        // Numbers that do not say which month they are from are never shown as this month's.
        for unknown in ["", ##""periodMonth":"","##] {
            store["widget_snapshot_personal_EUR"] = raw.replacingOccurrences(
                of: ##""periodMonth":"2026-12-01","##, with: unknown)
            assert(read().totalSpent == "—")
        }
        store = ["total_spent_personal_EUR": "€999.00", "remaining_budget_personal_EUR": "€1.00"]
        assert(read().totalSpent == "—")
        store = [:]
        assert(read().totalSpent == "—")
        print("iOS widget reader: ownership, corruption, upgrade, month end, aggregates and native rows passed")
    }
}
