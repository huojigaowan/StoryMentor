import AppKit
import SwiftUI

/// 分屏的第二栏：同一集正文的只读参考，排版与打印用的元素样式一致。
struct ScreenplayReferencePane: View {
    let session: ScreenplayStudioSession

    var body: some View {
        GeometryReader { _ in
            VStack(spacing: 0) {
                HStack {
                    Text("参考（只读）").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                Divider()
                ScreenplayReadOnlyText(attributed: ScreenplayPrintRenderer.previewText(
                    text: session.text,
                    assignments: session.paragraphAssignments,
                    styles: session.workspace.elementStyles,
                    width: 612
                ))
            }
        }
    }
}

/// 只读的富文本视图：用来放参考正文，不接受输入。
struct ScreenplayReadOnlyText: NSViewRepresentable {
    let attributed: NSAttributedString

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        let text = NSTextView()
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = true
        text.backgroundColor = .textBackgroundColor
        text.textContainerInset = NSSize(width: 24, height: 24)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textStorage?.setAttributedString(attributed)
        scroll.documentView = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView,
              text.textStorage?.isEqual(to: attributed) != true else { return }
        text.textStorage?.setAttributedString(attributed)
    }
}

/// 场景视图与索引卡视图：每场一行或一张卡，显示场景标题、地点、人物和梗概。
/// 只读，点一场就回到正文，光标落在那一场的开头。
struct ScreenplayOverviewView: View {
    let session: ScreenplayStudioSession
    let kind: ScreenplayOverview
    let onOpen: () -> Void

    var body: some View {
        let paragraphs = ScreenplayElementResolver.paragraphs(
            in: session.text,
            assignments: session.paragraphAssignments,
            styles: session.workspace.elementStyles
        )
        let scenes = ScreenplayScenes.split(paragraphs)
        ScrollView {
            if scenes.isEmpty {
                Text("正文还没有场景。").foregroundStyle(.secondary).padding(40)
            } else if kind == .cards {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                    ForEach(scenes) { scene in
                        card(scene)
                    }
                }
                .padding(20)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(scenes) { scene in
                        row(scene)
                        Divider()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func row(_ scene: ScreenplaySceneSlice) -> some View {
        Button {
            open(scene)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("第\(scene.number)场　\(scene.hasHeading ? scene.heading : "（未建立场景标题）")")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(detail(scene))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func card(_ scene: ScreenplaySceneSlice) -> some View {
        Button {
            open(scene)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text("第\(scene.number)场").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(scene.hasHeading ? scene.heading : "（未建立场景标题）").font(.headline).lineLimit(2)
                Text(summary(scene)).font(.callout).foregroundStyle(.secondary).lineLimit(4)
                Spacer(minLength: 0)
                Text(ScreenplayReports.speakers(in: scene.paragraphs).joined(separator: "、"))
                    .font(.caption).foregroundStyle(.tertiary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func detail(_ scene: ScreenplaySceneSlice) -> String {
        let speakers = ScreenplayReports.speakers(in: scene.paragraphs).joined(separator: "、")
        let location = scene.location.map { "地点：\($0)" } ?? ""
        return [location, speakers.isEmpty ? "" : "人物：\(speakers)", summary(scene)]
            .filter { !$0.isEmpty }
            .joined(separator: "　")
    }

    /// 这一场的梗概（梗概元素）；没有梗概时取第一句动作。
    private func summary(_ scene: ScreenplaySceneSlice) -> String {
        let synopsis = scene.paragraphs.filter { $0.type == .synopsis && !$0.text.isEmpty }.map(\.text)
        if !synopsis.isEmpty { return synopsis.joined(separator: " ") }
        let action = scene.paragraphs.first { $0.type == .action && !$0.text.isEmpty }?.text ?? ""
        return String(action.prefix(160))
    }

    private func open(_ scene: ScreenplaySceneSlice) {
        guard let first = scene.paragraphs.first else { return }
        session.editor.selectRange(NSRange(location: first.range.location, length: 0))
        onOpen()
    }
}

/// 打字机标记，与 Final Draft 的 Typewriter 菜单一致：光标所在行画方框（框）、
/// 压一条横线（线），或不画（无）。打字机未启用时不画任何标记。
enum ScreenplayTypewriterMark: String, CaseIterable, Identifiable {
    case frame
    case line
    case none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .frame: "框"
        case .line: "线"
        case .none: "无"
        }
    }
}

/// 打字机的打字位置：打字时光标所在行保持在可见区域约三分之一高度处，文字随打字向上走。
enum ScreenplayTypewriter {
    /// 让光标所在行的中线落在可见区域三分之一处所需的滚动位置。
    static func scrollOriginY(caretMidY: CGFloat, visibleHeight: CGFloat) -> CGFloat {
        caretMidY - visibleHeight / 3
    }
}

extension ScreenplayPaperTextView {
    /// 打字机标记：横跨纸面宽度，框住或压在光标所在行下面，随光标移动。
    func drawTypewriterMark(_ dirtyRect: NSRect) {
        guard typewriterMarkStyle != .none,
              let caret = ScreenplayTextLayoutGeometry.caretRect(atUTF16: selectedRange().location, in: self)
        else { return }
        let origin = textContainerOrigin
        let width = geometry.width * zoomScale
        let left = (bounds.width - width) / 2
        let top = caret.minY + origin.y
        let bottom = caret.maxY + origin.y
        guard NSRect(x: left, y: top, width: width, height: bottom - top + 4).intersects(dirtyRect) else { return }
        let path = NSBezierPath()
        if typewriterMarkStyle == .frame {
            path.appendRect(NSRect(x: left + 0.5, y: top, width: width - 1, height: bottom - top))
        } else {
            path.move(to: NSPoint(x: left, y: bottom + 2))
            path.line(to: NSPoint(x: left + width, y: bottom + 2))
        }
        NSColor.secondaryLabelColor.withAlphaComponent(0.6).setStroke()
        path.lineWidth = 0.8
        path.stroke()
    }
}

extension ScreenplayPaperTextView {
    /// 结构线：每个段落标题在页边画一根竖线，一直延伸到下一个段落标题或可见区域底部。
    func drawStructureLines(_ dirtyRect: NSRect) {
        guard let storage = textStorage, storage.length > 0 else { return }
        let origin = textContainerOrigin
        let containerRect = dirtyRect.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -8, dy: -24)
        let visible = ScreenplayTextLayoutGeometry.visibleCharacterRange(in: self, containerRect: containerRect)
        guard visible.length > 0 else { return }
        var starts: [Int] = []
        storage.enumerateAttribute(.screenplayElementStyleID, in: visible) { value, range, _ in
            guard (value as? String) == ScreenplayElementStyleID.section else { return }
            starts.append(range.location)
        }
        let rects = starts.compactMap { ScreenplayTextLayoutGeometry.caretRect(atUTF16: $0, in: self) }
        guard !rects.isEmpty else { return }
        let x = origin.x - 14
        NSColor.secondaryLabelColor.withAlphaComponent(0.6).setStroke()
        for (index, rect) in rects.enumerated() {
            let end = index + 1 < rects.count ? rects[index + 1].minY : containerRect.maxY
            let line = NSBezierPath()
            line.move(to: NSPoint(x: x, y: rect.minY + origin.y))
            line.line(to: NSPoint(x: x, y: end + origin.y))
            line.lineWidth = 0.8
            line.stroke()
        }
    }
}
