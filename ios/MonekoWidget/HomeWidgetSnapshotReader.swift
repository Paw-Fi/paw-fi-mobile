import Foundation

struct PocketData: Codable, Identifiable {
    var pocketId: String? = nil
    var id: String { pocketId ?? "\(currency ?? ""):\(name)" }
    let name: String
    let spent: Double
    let budget: Double
    let color: String
    let currency: String?
    let icon: String?

    enum CodingKeys: String, CodingKey {
        case pocketId = "id"
        case name, spent, budget, color, currency, icon
    }
}

struct StoredHomeWidgetSnapshot: Decodable {
    let version: Int
    let userId: String
    let currency: String
    let periodMonth: String?
    let periodEndsAt: Double?
    let totalSpent: String
    let remainingBudget: String
    let progress: Double
    let pockets: [PocketData]
    let topCategories: [PocketData]?

    /// When the month of these numbers ends. Versions up to 6.0.3 saved only
    /// its first day. Nil when even that is missing.
    var periodEnd: Date? {
        if let periodEndsAt { return Date(timeIntervalSince1970: periodEndsAt) }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return periodMonth.flatMap(formatter.date).flatMap {
            formatter.calendar.date(byAdding: .month, value: 1, to: $0)
        }
    }
}

struct HomeWidgetSnapshotReader {
    struct Values {
        let totalSpent: String
        let remainingBudget: String
        let progress: Double
        let pockets: [PocketData]
        let periodEnd: Date?
        static let unavailable = Values(totalSpent: "—", remainingBudget: "—", progress: 0, pockets: [], periodEnd: nil)
    }

    /// The saved numbers while their month lasts, else "—": they are renewed only
    /// by the app, and last month's must not stand under "This Month".
    static func read(value: (String) -> Any?, scopeId: String, currency: String,
                     categories: Bool, at now: Date) -> Values {
        guard let owner = value("widget_user_id") as? String, !owner.isEmpty,
              let raw = value("widget_snapshot_\(scopeId)_\(currency)") as? String,
              let data = raw.data(using: .utf8),
              let snapshot = try? JSONDecoder().decode(StoredHomeWidgetSnapshot.self, from: data),
              snapshot.version == 1, snapshot.userId == owner, snapshot.currency == currency,
              let periodEnd = snapshot.periodEnd, now < periodEnd,
              snapshot.progress.isFinite else { return .unavailable }
        let pockets = (categories ? snapshot.topCategories : snapshot.pockets) ?? []
        guard pockets.allSatisfy({ $0.spent.isFinite && $0.budget.isFinite }) else { return .unavailable }
        return Values(totalSpent: snapshot.totalSpent, remainingBudget: snapshot.remainingBudget,
                      progress: min(1, max(0, snapshot.progress)), pockets: pockets, periodEnd: periodEnd)
    }
}
