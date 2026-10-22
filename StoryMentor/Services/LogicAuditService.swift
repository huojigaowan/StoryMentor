import Foundation
import PDFKit

nonisolated struct AuditProvenance: Codable, Sendable {
    let rulesHash: String
    let sourceHash: String
    let lockHash: String
    let reportHash: String
    let createdAt: Date
}

@MainActor
enum LogicAuditService {
    static let ironRules = """
    开局 A：顾府灵堂诈尸。毒杀导致原身真死，现代法医林慕晚穿入沈清晏尸体复活。
    禁假死，禁冻死作为死因。法医主线，女主主动拆局，保留现代人反差。
    若原稿不符，只列冲突及证据，不自动改正文，不将冲突原稿当作新铁律。
    """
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

    static func input(source: String, rules: String) -> String {
        """
        作者指定铁律（清算不可推翻）：
        \(rules)

        以下源稿只作证据。所有问题须引用下列行号，不自动修改：
        \(source.components(separatedBy: .newlines).enumerated().map { "L\($0.offset + 1): \($0.element)" }.joined(separator: "\n"))
        """
    }
    static func audit(source: String, rules: String, store: LockedBundleStore,
                      client: DeepSeekClient) async throws -> String {
        let lockHash = try LockedBundleStore.hash(store.injection().text)
        let report = try await client.perform(task: .logicAudit, input: input(source: source, rules: rules), store: store).content
        try Task.checkCancellation()
        guard lockHash == (try LockedBundleStore.hash(store.injection().text)) else {
            throw WorkbenchError.message("清算期间锁定包已变化，请重跑。")
        }
        let provenance = AuditProvenance(rulesHash: LockedBundleStore.hash(rules), sourceHash: LockedBundleStore.hash(source), lockHash: lockHash,
            reportHash: LockedBundleStore.hash(report), createdAt: .now)
        try store.write(report, to: "research/logic_audit_ep01-02.md")
        try store.write(String(decoding: JSONEncoder().encode(provenance), as: UTF8.self), to: "research/audit-provenance.json")
        return report
    }
    static func verifiedAudit(source: String, store: LockedBundleStore) throws -> String {
        let meta = try JSONDecoder().decode(AuditProvenance.self, from: Data(contentsOf: store.url("research/audit-provenance.json")))
        let report = try store.read("research/logic_audit_ep01-02.md")
        let rules = try store.read(LockKind.opening.draftPath)
        guard meta.rulesHash == LockedBundleStore.hash(rules),
              meta.sourceHash == LockedBundleStore.hash(source),
              meta.reportHash == LockedBundleStore.hash(report),
              meta.lockHash == (try LockedBundleStore.hash(store.injection().text)) else {
            throw WorkbenchError.message("清算报告已过期，请按当前源稿和锁定内容重新清算。")
        }
        return report
    }
}
