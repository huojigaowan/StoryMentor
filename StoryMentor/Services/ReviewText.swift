import Foundation

/// Reading form of locked notes: no bold markers, no table rules, no hash marks.
nonisolated enum ReviewText {
    static func plain(_ source: String) -> String {
        var blanks = 0
        var lines: [String] = []
        for raw in source.components(separatedBy: .newlines) {
            guard let line = cleanedLine(raw) else { continue }
            if line.isEmpty {
                blanks += 1
                if blanks == 1, !lines.isEmpty { lines.append("") }
                continue
            }
            blanks = 0
            lines.append(line)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func characterRows(in profile: String) -> (main: [(label: String, value: String)], sources: [(label: String, value: String)]) {
        var main: [(String, String)] = []
        var sources: [(String, String)] = []
        for raw in profile.components(separatedBy: .newlines) {
            guard raw.contains("|"), let row = tableRow(raw) else { continue }
            if row.label == "姓名" || row.label == "项目" { continue }
            if row.label.contains("原文") || row.label.contains("出处") { sources.append(row) }
            else { main.append(row) }
        }
        return (main, sources)
    }

    private static func cleanedLine(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.contains("|"), let row = tableRow(trimmed) { return row.label + "：" + row.value }
        if trimmed.contains("|") { return nil }
        var line = trimmed
        while line.hasPrefix(">") { line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces) }
        if line.range(of: #"^#{1,6}\s+"#, options: .regularExpression) != nil {
            line = line.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
        }
        line = stripMarkers(line).trimmingCharacters(in: .whitespaces)
        if line.isEmpty || line.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) { return line.isEmpty ? "" : nil }
        return line
    }

    private static func tableRow(_ line: String) -> (label: String, value: String)? {
        let cells = line.split(separator: "|", omittingEmptySubsequences: false).map {
            stripMarkers(String($0)).trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        guard cells.count >= 2 else { return nil }
        if cells.allSatisfy({ $0.allSatisfy { $0 == "-" || $0 == ":" || $0 == " " } }) { return nil }
        if cells[0] == "项目", cells[1] == "内容" { return nil }
        return (cells[0], cells.dropFirst().joined(separator: " "))
    }

    private static func stripMarkers(_ text: String) -> String {
        text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
    }
}
