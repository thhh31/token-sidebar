import Foundation

struct Usage: Equatable {
    var available = true
    var priced = true
    var usd = false
    var tokens = 0
    var budget = 0
    var spent: Decimal = 0
    var left: Decimal = 0

    init() {}
    init(tokens: Int, budget: Int, rate: Decimal) {
        self.tokens = tokens
        self.budget = budget
        spent = Decimal(tokens) * rate / 1_000_000
        left = Decimal(budget - tokens) * rate / 1_000_000
    }

    var fraction: Double { budget > 0 ? Double(tokens) / Double(budget) : 0 }
    func money(_ value: Decimal) -> String {
        guard available && priced else { return "—" }
        return usd ? value.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US"))) : value.euros
    }
    var percent: String { available && budget > 0 ? "\(Int((fraction * 100).rounded()))%" : "—" }
    var compact: String {
        guard available else { return "—" }
        for (limit, unit) in [(1_000_000_000, "B"), (1_000_000, "M"), (1_000, "K")] where tokens >= limit {
            return (Double(tokens) / Double(limit)).formatted(.number.precision(.fractionLength(0...1))) + unit
        }
        return String(tokens)
    }
    static func + (a: Usage, b: Usage) -> Usage {
        var sum = a
        sum.usd = a.usd || b.usd
        sum.available = a.available && b.available
        sum.priced = a.priced && b.priced
        sum.tokens += b.tokens
        sum.budget += b.budget
        sum.spent += b.spent
        sum.left += b.left
        return sum
    }
}

extension Decimal {
    var euros: String { formatted(.currency(code: "EUR").locale(Locale(identifier: "en_IE")).precision(.fractionLength(2))) }
}

struct Snapshot {
    let rows: [Usage]
    subscript(_ model: Provider) -> Usage {
        guard let index = Provider.defaultVisible.firstIndex(of: model), rows.indices.contains(index) else { return Usage() }
        return rows[index]
    }
    var total: Usage { rows.reduce(Usage(), +) }
}
