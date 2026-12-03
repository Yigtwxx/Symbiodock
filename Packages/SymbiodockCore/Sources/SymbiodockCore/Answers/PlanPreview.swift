import Foundation

/// What the plan card shows of a plan: a title and its first lines, without markdown marks.
public struct PlanPreview: Sendable, Equatable {
    public let title: String?
    public let lines: [String]

    public init(plan: String, maxLines: Int = 8) {
        var rows: [(text: String, isHeading: Bool)] = []
        for raw in plan.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) { continue }
            var isHeading = false
            if line.hasPrefix("#") {
                line = String(line.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                isHeading = true
            } else if line.hasPrefix(">") {
                line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                line = "• " + line.dropFirst(2)
            }
            for mark in ["**", "__", "`"] { line = line.replacingOccurrences(of: mark, with: "") }
            if !line.isEmpty { rows.append((line, isHeading)) }
        }
        let titleIndex = rows.firstIndex { $0.isHeading } ?? (rows.isEmpty ? nil : 0)
        title = titleIndex.map { rows[$0].text }
        lines = Array(rows.enumerated().filter { $0.offset != titleIndex }.map(\.element.text).prefix(maxLines))
    }
}
