import Foundation
import PDFKit

@MainActor
/// Reads an imported file (PDF, docx, fdx, plain text) as text.
enum PlainTextImport {
    static func importText(_ url: URL, characterLimit: Int = 180_000) throws -> String {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let text: String
        switch url.pathExtension.lowercased() {
        case "pdf":
            guard let pdf = PDFDocument(url: url), !pdf.isLocked else {
                throw WorkbenchError.message("PDF 无法读取或已加密。")
            }
            text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n\n")
                .precomposedStringWithCompatibilityMapping
        case "docx": text = try DocxReader.readText(from: url)
        case "fdx": text = try FinalDraftXMLImporter.parse(data: Data(contentsOf: url)).fountainText
        default: text = try decodePlainText(Data(contentsOf: url))
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkbenchError.message("未提取到文字。扫描 PDF 需先 OCR 后导入。")
        }
        guard text.count <= characterLimit else { throw WorkbenchError.message("文稿超过 \(characterLimit) 字，请先拆开再导入。") }
        return text
    }
    /// 纯文本：UTF-8（可带 BOM）、UTF-16，或国内常见的 GB18030（旧的中文 TXT 多是这种编码）。
    static func decodePlainText(_ data: Data) throws -> String {
        let decoded: String?
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            decoded = String(data: data, encoding: .utf16)
        } else if let utf8 = String(data: data, encoding: .utf8) {
            decoded = utf8
        } else {
            let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            decoded = String(data: data, encoding: String.Encoding(rawValue: gb))
        }
        guard let text = decoded else { throw WorkbenchError.message("无法识别文件编码，请另存为 UTF-8 后再导入。") }
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }

}
