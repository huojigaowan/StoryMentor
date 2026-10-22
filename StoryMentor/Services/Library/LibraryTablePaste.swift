import Foundation

/// Text copied from an AI chat page (Gemini) breaks its Markdown tables: a
/// cell ending in a paragraph pushes the row's closing `|` onto a line of its
/// own, and the 文库 reads a row only as one line from `|` to `|`. On paste,
/// such a row is put back on one line; nothing outside a table changes.
nonisolated enum LibraryTablePaste {
    static func repairingTables(_ string: String) -> String {
        guard string.contains("|") else { return string }
        let lines = string.components(separatedBy: "\n")
        var result: [String] = []
        // A table has begun: a row, then its |---| line, with rows since.
        var inTable = false
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = trim(line)
            if isRow(trimmed) {
                if !inTable, let previous = result.last, isRow(trim(previous)), isSeparator(trimmed) {
                    inTable = true
                }
                result.append(line)
                index += 1
                continue
            }
            // Anything else ends the table, as an empty line does in Markdown.
            guard inTable, trimmed.hasPrefix("|") else {
                inTable = false
                result.append(line)
                index += 1
                continue
            }
            // A row left open: its cell runs on, past empty lines, to the closing `|`.
            var row = trimmed
            var next = index + 1
            var closed = false
            while next < lines.count {
                let part = trim(lines[next])
                if part.isEmpty { next += 1; continue }
                // The next row began first: this one was never a broken row.
                if part.hasPrefix("|"), part != "|" { break }
                row += " " + part
                next += 1
                if part.hasSuffix("|") { closed = true; break }
            }
            // Not closed: the lines are left as they were.
            guard closed else {
                inTable = false
                result.append(line)
                index += 1
                continue
            }
            result.append(row)
            index = next
        }
        return result.joined(separator: "\n")
    }

    private static func trim(_ line: String) -> String {
        line.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\r")))
    }

    private static func isRow(_ trimmed: String) -> Bool {
        trimmed.count >= 2 && trimmed.hasPrefix("|") && trimmed.hasSuffix("|")
    }

    private static func isSeparator(_ trimmed: String) -> Bool {
        let cells = trimmed.dropFirst().dropLast().split(separator: "|", omittingEmptySubsequences: false)
        return !cells.isEmpty && cells.allSatisfy { cell in
            let value = cell.trimmingCharacters(in: .whitespaces)
            let dashes = value.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return dashes.count >= 3 && dashes.allSatisfy { $0 == "-" }
        }
    }
}
