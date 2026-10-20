import AppKit
import Foundation

/// Robust reader for Word (.docx) files on macOS.
public enum DocxReader {
    /// Extracts plain text from a `.docx` file URL.
    public static func readText(from url: URL) throws -> String {
        // Attempt 1: Native NSAttributedString officeOpenXML importer
        if let attributed = try? NSAttributedString(
            url: url,
            options: [.documentType: NSAttributedString.DocumentType.officeOpenXML],
            documentAttributes: nil
        ) {
            let string = attributed.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if !string.isEmpty {
                return string
            }
        }

        // Attempt 2: Native NSAttributedString wordML fallback
        if let attributed = try? NSAttributedString(
            url: url,
            options: [:],
            documentAttributes: nil
        ) {
            let string = attributed.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if !string.isEmpty {
                return string
            }
        }

        // Attempt 3: Direct extraction from word/document.xml in DOCX zip container
        if let directText = extractDocumentXML(from: url), !directText.isEmpty {
            return directText
        }

        throw NSError(
            domain: "DocxReader",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "无法从 Word 文档中提取文本内容，请尝试转存为 .txt 或 .md 后导入。"]
        )
    }

    private static func extractDocumentXML(from url: URL) -> String? {
        // DOCX is a zip archive. We can inspect word/document.xml using /usr/bin/unzip if accessible
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", url.path, "word/document.xml"]
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            guard let xmlString = String(data: data, encoding: .utf8) else { return nil }
            return parseDocumentXML(xmlString)
        } catch {
            return nil
        }
    }

    private static func parseDocumentXML(_ xml: String) -> String {
        // Replace paragraph tags with newlines and extract all <w:t> contents
        var result = ""
        let paragraphs = xml.components(separatedBy: "</w:p>")
        for p in paragraphs {
            var paragraphText = ""
            let scanner = Scanner(string: p)
            while !scanner.isAtEnd {
                _ = scanner.scanUpToString("<w:t")
                if scanner.scanString("<w:t") != nil {
                    _ = scanner.scanUpToString(">")
                    _ = scanner.scanString(">")
                    if let text = scanner.scanUpToString("</w:t>") {
                        paragraphText += text
                    }
                }
            }
            let trimmed = paragraphText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                result += trimmed + "\n\n"
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
