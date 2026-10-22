import AppKit
import SwiftData
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// StoryMentor's entire visible writing surface: one screenplay document on
/// one sheet of paper. Project switching, import/export and Final Draft
/// elements live in the macOS menu bar. The author can open a persistent
/// collaboration inspector directly from this text, without a planning gate.
struct ScreenplayForceFitWidthKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var screenplayForceFitWidth: Bool {
        get { self[ScreenplayForceFitWidthKey.self] }
        set { self[ScreenplayForceFitWidthKey.self] = newValue }
    }
}

struct MinimalScreenplayDocumentView: View {
    @Bindable var project: StoryProject
    let documents: [StoryProject]
    @Binding private var writingSeed: String
    let onCreateDocument: () -> UUID?
    let onCreateProject: () -> UUID?
    let onSelectDocument: (UUID) -> Void
    let onDeleteDocument: (UUID) -> Void
    let onRenameDocument: (String) -> Void
    let onOpenAssets: () -> Void
    let isVisible: Bool
    let workshopSession: WorkshopSession?
    let requestedBeatID: UUID?

    init(
        project: StoryProject,
        documents: [StoryProject],
        writingSeed: Binding<String>,
        onCreateDocument: @escaping () -> UUID?,
        onCreateProject: @escaping () -> UUID? = { nil },
        onSelectDocument: @escaping (UUID) -> Void,
        onDeleteDocument: @escaping (UUID) -> Void = { _ in },
        onRenameDocument: @escaping (String) -> Void,
        onOpenAssets: @escaping () -> Void = {},
        isVisible: Bool = true,
        workshopSession: WorkshopSession? = nil,
        requestedBeatID: UUID? = nil,
        desk: AuthoringDesk? = nil,
        editorController: FountainEditorController? = nil
    ) {
        if let desk { self._desk = State(initialValue: desk) }
        if let editorController { self._editorController = State(initialValue: editorController) }
        self.project = project
        self.documents = documents
        self._writingSeed = writingSeed
        self.onCreateDocument = onCreateDocument
        self.onCreateProject = onCreateProject
        self.onSelectDocument = onSelectDocument
        self.onDeleteDocument = onDeleteDocument
        self.onRenameDocument = onRenameDocument
        self.onOpenAssets = onOpenAssets
        self.isVisible = isVisible
        self.workshopSession = workshopSession
        self.requestedBeatID = requestedBeatID
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.openWindow) private var openWindow
    @Environment(AISettingsStore.self) private var aiSettings
    @Environment(WritingNavigator.self) private var navigator: WritingNavigator?

    @State private var workspaceState: ScreenplayWorkspaceState?
    @State private var studioSession: ScreenplayStudioSession?
    @State private var editorController = FountainEditorController()
    @State private var historyEditorController = FountainEditorController()
    /// 分屏第二栏的编辑器：和第一栏编辑同一集正文。
    @State private var splitEditorController = FountainEditorController()
    @State private var splitCursorContext = FountainCursorContext.action
    /// 作者正在第二栏里写：元素菜单和命令跟着这一栏。
    @State private var splitHasFocus = false
    @State private var translationModel = ScreenplayTranslationModel()
    @State private var cursorContext = FountainCursorContext.action
    @State private var revision = 0
    @State private var isDocumentEdited = false
    @AppStorage("storymentor.screenplay.inspector") private var showsSidebar = false
    @State private var showingPasteConvertSheet = false
    @State private var showingSubmissionExport = false
    @State private var screenplayCommand: ScreenplayCommand?
    @AppStorage("storymentor.screenplay.typewriter") private var typewriterEnabled = false
    @AppStorage("storymentor.screenplay.typewriter.mark") private var typewriterMark = ScreenplayTypewriterMark.line
    @AppStorage("storymentor.screenplay.structure-lines") private var structureLines = false
    /// 专注模式只属于本次打开的窗口，与 Final Draft 一样不跨启动保存。
    @State private var focusMode = false
    /// 专注模式是否由它自己进入了全屏；关闭时只退出它进入的全屏。
    @State private var focusEnteredFullScreen = false
    @State private var conversionWarnings: [ScriptConversionWarning] = []
    @State private var conversionElements: [ScriptElementItem] = []
    @State private var lastSavedText = ""
    @State private var revisionCheckpointText = ""
    @State private var boundDocumentID: UUID?
    @State private var lastCheckpointAt = Date.now

    @State private var inkText = ""
    @State private var isInkPresented = false
    @State private var saveTask: Task<Void, Never>?
    @State private var inkDismissTask: Task<Void, Never>?
    @State private var formatAuditTask: Task<Void, Never>?
    @State private var sceneCountTask: Task<Void, Never>?

    @State private var showingRenamePrompt = false
    @State private var renameDraft = ""
    @State private var exportingFinalDraft = false
    @State private var exportingPlainText = false
    @State private var plainTextExportSnapshot = ""
    @State private var validatedFinalDraftXML: String?
    @State private var finalDraftExportSnapshot: String?
    @State private var pendingExportKind = ""
    @State private var ledgerIntegrityValid = true
    @State private var errorMessage = ""
    @State private var showingError = false
    @State private var showingElementSettings = false
    @State private var elementStyleRevision = 0
    @State private var stablePaperScale = 1.0
    @State private var historicalRevision: ScreenplayRevision?
    @State private var focusedSceneIndex = 0
    @AppStorage("storymentor.paper.zoom") private var paperZoom = 1.0
    @AppStorage("storymentor.paper.fit-width") private var fitsPaperWidth = true
    @AppStorage("storymentor.paper.shows-ruler") private var showsRuler = true
    @AppStorage("storymentor.paper.shows-invisibles") private var showsInvisibles = false
    @AppStorage(EditorPreferences.themeKey) private var themeID = EditorTheme.fallbackID
    @AppStorage(EditorPreferences.alwaysLightThemeKey) private var alwaysLightTheme = false
    @AppStorage(EditorPreferences.caretKey) private var caretUsesTextColor = false
    @Environment(\.colorScheme) private var colorScheme
    @State private var outlineCache = ScreenplayOutlineCache()
    @State private var sceneCounts = ScreenplaySceneCounts()
    @AppStorage("storymentor.planning.mode") private var planningModeRaw = ScreenplayPlanningMode.script.rawValue
    @Environment(\.screenplayForceFitWidth) private var forceFitWidth
    @State private var creativeSession: CreativeRevisionSession?
    @State private var showsCreativeInspector = false
    @State private var creativeEvidence: CreativeEvidenceReaderRequest?
    @State private var documentNavigation = UnifiedDocumentNavigation.shared
    @State private var dismissedWritingStarts = Set<UUID>()
    @State private var desk = AuthoringDesk()
    @State private var footerHeight: CGFloat = 0

    var body: some View {
        documentLifecycle
        .task(id: documentReferenceNavigationKey) {
            for _ in 0..<5 {
                await Task.yield()
                guard !Task.isCancelled, documentNavigation.pending != nil else { return }
                openPendingDocumentReference()
                if documentNavigation.pending == nil { return }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        .sheet(isPresented: $showingPasteConvertSheet) {
            ScriptPasteConvertSheet { delivery in
                applyConvertedScript(delivery, allowsEpisodeSplit: true)
            }
            .environment(aiSettings)
        }
        .sheet(isPresented: $showingSubmissionExport) {
            ScreenplaySubmissionExportSheet(
                projectTitle: project.title,
                episodes: submissionEpisodes,
                onExported: { presentInk($0, autoDismissAfter: 6) },
                dismiss: { showingSubmissionExport = false })
        }
        .sheet(item: $screenplayCommand) { command in
            if let studioSession {
                ScreenplayToolHost(
                    command: command,
                    context: ScreenplayToolContext(session: studioSession, controller: activeController,
                                                   translation: translationModel),
                    dismiss: { screenplayCommand = nil }
                )
                .environment(aiSettings)
            }
        }
        .onChange(of: showsCreativeInspector) { _, shown in
            if shown { creativeSession?.refreshReferenceState() }
            // Closing the companion only saves hand edits. A stroke in flight
            // keeps going; the author keeps writing. A failed save says so.
            guard !shown, let session = creativeSession else { return }
            do { try session.flushCandidateEdits() }
            catch { session.report(error) }
        }
        .onChange(of: creativeSession?.isSending ?? false) { wasSending, isSending in
            if wasSending && !isSending { strokeDidFinish() }
        }
        .onChange(of: creativeSession?.branch?.id) { _, branchID in
            // Opening another round (依据与讨论 › 往轮) retires the trial on
            // the paper; it belongs to the round that produced it.
            if let projection = desk.projection, projection.branchID != branchID {
                withAnimation(.smooth(duration: 0.22)) { desk.closeProjection() }
                returnFocusToPaper()
            }
        }
        .onChange(of: navigator?.sceneRequest) { _, request in
            if let request, isVisible { jumpToScene(request.index) }
        }
        .task(id: desk.projection?.bufferID) {
            guard let projection = desk.projection else { return }
            // Let AppKit create the trial editor before giving it focus.
            try? await Task.sleep(for: .milliseconds(40))
            guard desk.projection?.bufferID == projection.bufferID else { return }
            desk.projectionController.selectRange(NSRange(location: projection.prefixUTF16, length: 0))
            desk.projectionController.focusEditor()
        }
        .sheet(item: $creativeEvidence) { request in
            CreativeEvidenceReader(request: request,
                canLocateInCurrentDocument: canLocateCreativeEvidence(request.evidence)) {
                locateCreativeEvidence(request.evidence)
            }
        }
        .fileExporter(
            isPresented: $exportingFinalDraft,
            // Built only while the exporter is open: the whole-episode XML
            // on every redraw stalled typing for 100–200 ms per key.
            document: exportingFinalDraft ? finalDraftExportDocument : nil,
            contentType: .finalDraftDocument,
            defaultFilename: safeFilename(project.title),
            onCompletion: handleExport
        )
        .fileExporter(isPresented: $exportingPlainText,
            document: exportingPlainText ? ScreenplayPlainTextDocument(text: plainTextExportSnapshot) : nil,
            contentType: .utf8PlainText, defaultFilename: safeFilename(project.title), onCompletion: handleExport)
        .alert("重新命名剧本", isPresented: $showingRenamePrompt) {
            TextField("剧本名称", text: $renameDraft)
            dismissRenameButton
            Button("好") {
                let title = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return }
                onRenameDocument(title)
            }
            .keyboardShortcut(.defaultAction)
        }
        .alert("无法完成操作", isPresented: $showingError) {
            dismissErrorButton
        } message: {
            generalErrorMessage
        }
        .alert("Production 操作失败", isPresented: Binding(
            get: { studioSession?.showsError ?? false },
            set: { studioSession?.showsError = $0 }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            productionErrorMessage
        }
    }

    private var documentCanvas: some View {
        GeometryReader { proxy in
            let pageWidth = studioSession?.documentOptions.pageWidth ?? ScreenplayDocumentOptions.a4Width
            let fitted = min(clampedPaperZoom, max(0.5, (Double(proxy.size.width) - 30) / pageWidth))
            let requested = (fitsPaperWidth || forceFitWidth) ? fitted : clampedPaperZoom
            let scale = abs(requested - stablePaperScale) < 0.02 ? stablePaperScale : requested
            let paperView = screenplayPaper(zoom: scale)
            VStack(spacing: 0) {
                if showsRuler && !focusMode {
                    ScreenplayInchRuler(zoom: scale,
                                        leftIndent: currentElementStyle.leftIndentInches,
                                        rightBoundary: currentElementStyle.rightBoundaryInches,
                                        pageWidth: pageWidth,
                                        onChangeBoundaries: { left, right in
                                            mutateCurrentElementTypography(field: "indents") {
                                                $0.leftIndentInches = left
                                                $0.rightBoundaryInches = right
                                            }
                                        })
                    Divider()
                }
                paperView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                documentStatus(zoom: scale)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .onChange(of: requested) { _, next in
                if abs(next - stablePaperScale) >= 0.02 { stablePaperScale = next }
            }
        }
        .frame(minWidth: 280, minHeight: 320)
    }

    private var documentWithPanels: some View {
        HStack(spacing: 0) {
            if let studioSession, studioSession.isCurrentDocument, historicalRevision == nil {
                ScreenplayPlanningWorkspace(session: studioSession, workshop: workshopSession,
                    requestedBeatID: requestedBeatID, isVisible: isVisible) {
                    documentCanvas
                } secondPane: {
                    ScreenplaySecondPane(session: studioSession, model: translationModel,
                                         paperColor: paperColor, zoom: clampedPaperZoom) {
                        splitPaneEditor
                    }
                }
                .id(ObjectIdentifier(studioSession))
            } else {
                documentCanvas
            }

        }
        .toolbar {
            if isVisible && !ScreenplayPlanningMode.stored(planningModeRaw).hidesScript {
                ToolbarItem(placement: .principal) {
                    let styles = workspaceState?.elementStyles ?? ScreenplayElementStyleDefinition.defaultStyles
                    let currentStyle = styles.first(where: { $0.id == activeCursor.elementID })
                    let baseType = currentStyle?.baseType ?? .action
                    let elementColor = ScreenplayElementPalette.swiftUIColor(for: baseType, isDark: paperColor.isDark)

                    HStack(spacing: 5) {
                        Circle()
                            .fill(elementColor)
                            .frame(width: 8, height: 8)
                            .shadow(color: elementColor.opacity(0.4), radius: 2)

                        ScreenplayElementMenuButton(
                            title: activeCursor.elementName,
                            styles: styles,
                            currentID: activeCursor.elementID,
                            onSelect: { activeController.applyElement($0) },
                            onCustomize: { showingElementSettings = true }
                        )
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
                    )
                    .help("当前元素：\(activeCursor.elementName)；切换本段元素或自定义元素")
                    .accessibilityLabel("当前元素：\(activeCursor.elementName)")
                }
                manuscriptToolbar
            }
        }
        .onChange(of: focusMode) { _, focused in applyFocusWindow(focused) }
        .sheet(isPresented: $showingElementSettings) {
            ScreenplayElementSettingsView(
                styles: workspaceState?.elementStyles ?? ScreenplayElementStyleDefinition.defaultStyles,
                selectedStyleID: cursorContext.elementID,
                projectFormat: project.projectFormat,
                onSave: { styles in
                    if let state = workspaceState {
                        let ids = Set(styles.map(\.id))
                        let assignments = state.documentElementAssignments.filter { ids.contains($0.elementStyleID) }
                        if assignments.count != state.documentElementAssignments.count {
                            state.documentElementAssignments = assignments
                        }
                        state.elementStyles = styles
                    }
                    elementStyleRevision += 1
                    markEditedAndScheduleSave()
                    saveNow(checkpoint: true)
                    showingElementSettings = false
                },
                onCancel: { showingElementSettings = false }
            )
        }
    }

    private var documentLifecycle: some View {
        documentWithPanels
        .background(
            WindowDocumentStateBridge(
                title: project.title,
                isDocumentEdited: isDocumentEdited
            )
        )
        .focusedSceneValue(\.screenplayActions, historicalRevision == nil ? focusedActions : nil)
        .focusedSceneValue(\.authoringActions, historicalRevision == nil && isVisible ? authoringActions : nil)
        #if DEBUG
        .onAppear { [self] in
            desk.debugActions = { authoringActions }
            desk.debugOpenTrial = { openProjection() }
        }
        .onChange(of: desk.debugStroke) { _, stroke in
            guard let stroke else { return }
            desk.composerScope = stroke.scope
            desk.composerText = stroke.text
            sendStroke()
        }
        #endif
        .focusedValue(\.screenplayEditorActions, historicalRevision == nil && isVisible ? focusedActions : nil)
        .focusedSceneValue(\.screenplayViewActions, historicalRevision == nil && isVisible ? viewActions : nil)
        .task(id: project.currentDocumentID) {
            await configureDocument()
        }
        .task(id: "checkpoint-\(project.currentDocumentID.uuidString)", checkpointHeartbeat)
        .onReceive(NotificationCenter.default.publisher(for: ScreenplayEditorSync.flushRequested), perform: handleFlushNotification)
        .onReceive(NotificationCenter.default.publisher(for: CreativeReferenceChanges.notification)
            .filter { notification in
                guard let session = creativeSession else { return false }
                return notification.object as? String == session.store.root.standardizedFileURL.path
            }
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)) { notification in
            guard let session = creativeSession,
                  notification.object as? String == session.store.root.standardizedFileURL.path else { return }
            session.refreshReferenceState()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            creativeSession?.refreshReferenceState()
        }
        .onReceive(NotificationCenter.default.publisher(for: .screenplayElementCatalogDidChange)) { _ in
            elementStyleRevision += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: ScreenplayEditorSync.episodeSplitApplied), perform: handleEpisodeSplit)
        .onChange(of: project.screenplayText) { oldValue, newValue in
            screenplayDidChange(from: oldValue, to: newValue)
        }
        // Reordering episodes renumbers this one; its timeline follows the number.
        .onChange(of: project.currentEpisode?.ordinal) { _, ordinal in
            creativeSession?.episodeOrdinal = ordinal ?? 1
        }
        .onChange(of: isVisible) { _, visible in
            if !visible { closeCreativeInspector() }
            else { creativeSession?.refreshReferenceState() }
        }
        .onChange(of: historicalRevision?.id) { _, historyID in
            if historyID != nil, !closeCreativeInspector() { presentUnsavedTrialNotice() }
        }
        .onDisappear { closeCreativeInspector(); handleDisappear() }
    }

    private var productionErrorMessage: some View {
        Text(studioSession?.errorMessage ?? "未知错误")
    }

    private var generalErrorMessage: some View {
        Text(errorMessage)
    }

    private var dismissErrorButton: some View {
        Button("好", role: .cancel) {}
    }

    private var dismissRenameButton: some View {
        Button("取消", role: .cancel) {}
    }

    private func paperEditor(zoom: Double) -> FountainTextEditor {
        let _ = elementStyleRevision
        let history = historicalRevision
        let source = Binding<String>(
            get: {
                let text = history?.fountainText ?? project.screenplayText
                return project.currentEpisode?.sourceFormat.preservesLiteralText == true ? text : FountainParser.finalDraftEditorText(text)
            },
            set: { value in
                guard history == nil,
                      boundDocumentID == nil || boundDocumentID == project.currentDocumentID else { return }
                let body = project.currentEpisode?.sourceFormat.preservesLiteralText == true ? value : FountainParser.finalDraftEditorText(value)
                project.screenplayText = body
                project.currentEpisode?.bodyText = body
            })
        let assignments: Binding<[ScreenplayParagraphElementAssignment]> = history == nil
            ? documentAssignmentsBinding : .constant(history?.paragraphAssignments ?? [])
        let styles: [ScreenplayElementStyleDefinition] = history?.elementStyles
            ?? workspaceState?.elementStyles ?? ScreenplayElementStyleDefinition.defaultStyles
        let document: ScreenplayDocumentOptions? = history?.documentOptionsData.flatMap {
            try? JSONDecoder().decode(ScreenplayDocumentOptions.self, from: $0)
        }
        let production: ScreenplayProductionOptions? = history?.productionOptionsData.flatMap {
            try? JSONDecoder().decode(ScreenplayProductionOptions.self, from: $0)
        }
        let records: [ScreenplaySceneRecord]? = history?.sceneRecordsData.flatMap {
            try? JSONDecoder().decode([ScreenplaySceneRecord].self, from: $0)
        }
        let sceneIDs: [String]? = records?.sorted { $0.order < $1.order }.map { $0.id.uuidString }
        return FountainTextEditor(text: source, paragraphAssignments: assignments,
            cursorContext: $cursorContext, elementStyles: styles,
            controller: history == nil ? editorController : historyEditorController,
            focusSceneIndex: history == nil ? focusedSceneIndex : -1,
            zoomScale: zoom, isEditable: history == nil, showsInvisibleCharacters: showsInvisibles,
            studioSession: history == nil ? studioSession : nil,
            documentOptionsOverride: document, productionOptionsOverride: production,
            sceneIDsOverride: sceneIDs, bottomOverlayInset: footerInset, paperColor: paperColor,
            typewriterEnabled: typewriterEnabled, typewriterMark: typewriterMark,
            onExitFocusMode: exitFocusMode, showsStructureLines: structureLines)
    }

    /// One sheet of paper. While a trial is open, a second real editor bound to
    /// the proposal buffer takes its place; the formal editor stays mounted
    /// underneath with its selection, IME state and undo history intact.
    private func screenplayPaper(zoom: Double) -> some View {
        GlassEffectContainer(spacing: 12) {
            ZStack(alignment: .bottom) {
                paperEditor(zoom: zoom)
                    .equatable()
                    .id(historicalRevision?.id)
                    .background(paperColor.swatch)
                    .opacity(desk.isPreviewing ? 0 : 1)
                    .allowsHitTesting(!desk.isPreviewing)
                    .accessibilityHidden(desk.isPreviewing)
                if let projection = desk.projection {
                    projectionEditor(projection, zoom: zoom)
                        .equatable()
                        .id(projection.bufferID)
                        .background(paperColor.swatch)
                        .transition(.opacity)
                }
                // The stack always exists, so an empty footer reports zero.
                VStack(spacing: 0) { authoringFooter }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        // Ignore sub-point jitter so the paper does not reflow.
                        let rounded = (height / 8).rounded() * 8
                        if rounded != footerHeight { footerHeight = rounded }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 14)
            }
            .animation(.smooth(duration: 0.22), value: desk.projection?.bufferID)
            .overlay(alignment: .bottomLeading) {
                if isInkPresented {
                    Text(inkText)
                        .interfaceFont(.caption)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .studioGlassSurface(cornerRadius: 10)
                        .padding(.horizontal, 54)
                        .padding(.bottom, desk.isPreviewing ? 150 : 46)
                }
            }
        }
    }

    private func projectionEditor(_ projection: ProposalProjection, zoom: Double) -> FountainTextEditor {
        let _ = elementStyleRevision
        let session = creativeSession
        let desk = desk
        // Reads text and element choices back together once the paper settles.
        let scheduleCapture = {
            desk.scheduleCapture {
                guard !desk.projectionController.hasMarkedText else { return }
                _ = Self.readTrial(desk: desk, session: session)
            }
        }
        return FountainTextEditor(
            text: Binding(get: { desk.projectionText }, set: { value in
                desk.projectionText = value
                // A trial belongs to one round. If the author opened another
                // round meanwhile, these bytes must not become its candidate.
                if session?.branch?.id == projection.branchID,
                   let candidate = projection.candidate(in: value) { session?.updateCandidate(candidate) }
                scheduleCapture()
            }),
            paragraphAssignments: Binding(get: { desk.projectionAssignments },
                                          set: { desk.projectionAssignments = $0; scheduleCapture() }),
            cursorContext: Binding(get: { desk.projectionCursor }, set: { desk.projectionCursor = $0 }),
            elementStyles: workspaceState?.elementStyles ?? ScreenplayElementStyleDefinition.defaultStyles,
            controller: desk.projectionController,
            focusSceneIndex: -1,
            zoomScale: zoom,
            isEditable: session?.isSending != true && session?.canContinue == true,
            showsInvisibleCharacters: showsInvisibles,
            studioSession: nil,
            documentOptionsOverride: studioSession?.documentOptions,
            productionOptionsOverride: studioSession?.productionOptions,
            documentTitleOverride: project.title,
            proposalFrame: ProposalEditingFrame(prefixUTF16: projection.prefixUTF16,
                suffixUTF16: projection.suffixUTF16, original: projection.original),
            onRefusedEdit: { desk.flash("试稿外的正文保持原样。要改那里，先“暂放”回到正文。") },
            bottomOverlayInset: footerInset,
            paperColor: paperColor,
            typewriterEnabled: typewriterEnabled, typewriterMark: typewriterMark,
            onExitFocusMode: exitFocusMode, showsStructureLines: structureLines)
    }

    /// The paper and ink of the 文库's theme, light or dark as the window is.
    private var paperColor: ScreenplayPaperColor {
        var paper = ScreenplayPaperColor.theme(
            EditorThemeStore.shared.theme(themeID),
            dark: EditorPreferences.usesDarkTheme(colorScheme: colorScheme, alwaysLight: alwaysLightTheme))
        paper.caretUsesInk = caretUsesTextColor
        return paper
    }

    /// Room for the floating controls, so the caret never writes under them.
    private var footerInset: CGFloat {
        footerHeight > 1 ? footerHeight + 28 : 0
    }

    @ViewBuilder private var authoringFooter: some View {
        if historicalRevision == nil, isVisible {
            if desk.projection != nil, let session = creativeSession {
                ProposalActionBar(desk: desk, session: session,
                    changeCount: proposalChangeCount,
                    canKeepOnlyHere: canKeepOnlyHere,
                    onKeep: { keepProposal() },
                    onKeepOnlyHere: { keepProposal(onlyHere: true) },
                    onSetAside: { setAsideProposal() })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if desk.isComposing {
                StrokeComposerBar(desk: desk, scopes: strokeScopes, scopeDetail: strokeScopeDetail,
                    errorMessage: creativeSession?.errorMessage ?? "",
                    needsFrame: !WorkFrameStore.shared.frame(for: project.id).hasGenre,
                    projectID: project.id,
                    onSend: sendStroke,
                    onCancel: { desk.isComposing = false; returnFocusToPaper() },
                    onFrameSaved: { creativeSession?.clearError() })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let session = creativeSession, session.isSending {
                AuthoringStatusPill(systemImage: "sparkles",
                    text: (session.progressMessage.isEmpty ? "正在试这一笔…" : session.progressMessage) + " 可以继续写。",
                    isWorking: true, secondaryTitle: "停止", secondaryAction: session.stop)
            } else if desk.showsStrokeError, let session = creativeSession, !session.errorMessage.isEmpty {
                AuthoringStatusPill(systemImage: "exclamationmark.triangle",
                    text: "这一笔没有写成：" + session.errorMessage, tint: .orange,
                    primaryTitle: "再写一次", primaryAction: { desk.showsStrokeError = false; beginStroke() },
                    secondaryTitle: "知道了", secondaryAction: { desk.showsStrokeError = false })
            } else if desk.hasPendingReply, let session = creativeSession, !session.latestReply.isEmpty {
                AuthoringStatusPill(systemImage: "questionmark.bubble",
                    text: "AI 想先问一句：" + String(session.latestReply.prefix(90)),
                    primaryTitle: "回答", primaryAction: { desk.hasPendingReply = false; showsCreativeInspector = true },
                    secondaryTitle: "算了", secondaryAction: { desk.hasPendingReply = false })
            } else if desk.hasReadyProposal, let session = creativeSession, session.hasCandidate, session.canContinue {
                AuthoringStatusPill(systemImage: "doc.text.image",
                    text: session.sourceHasChanged ? "有一份试稿（基于较早的正文，可参考）"
                        : (session.referenceReviewRequired ? "有一份之前的试稿，生成时的设定需要核对。" : "有一份之前的试稿，正文没动。"),
                    primaryTitle: "在纸面上看", primaryAction: openProjection,
                    secondaryTitle: "稍后", secondaryAction: { desk.hasReadyProposal = false })
            }
        }
    }

    private func openSelectionAssistant() {
        beginStroke(scope: .selection)
    }

    private var isCurrentManuscriptEmpty: Bool {
        project.screenplayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasUnsentCreativeRequirements: Bool {
        creativeSession?.hasUnsentInput == true
    }

    private var showsWritingStart: Bool {
        historicalRevision == nil && isVisible && isCurrentManuscriptEmpty
            && boundDocumentID == project.currentDocumentID
            && !showsCreativeInspector && !hasUnsentCreativeRequirements
            && !desk.isComposing && !desk.isPreviewing && creativeSession?.isSending != true
            && !dismissedWritingStarts.contains(project.currentDocumentID)
    }

    private func startCreativeWriting(_ seed: String) {
        desk.composerScope = .beginning
        desk.composerText = seed
        sendStroke()
        if creativeSession?.isSending == true { writingSeed = "" } else { desk.isComposing = true }
    }

    // MARK: Writing and trying on one sheet of paper

    /// Gives the keyboard back to the formal paper after the current key event,
    /// and any input-method work it started, has finished. Moving the first
    /// responder while Return is still being handled lets an input method
    /// (Pinyin, for one) commit into the paper that just took focus.
    private func returnFocusToPaper() {
        let desk = desk
        let controller = editorController
        DispatchQueue.main.async {
            guard !desk.isPreviewing, !desk.isComposing, !controller.hasMarkedText else { return }
            controller.focusEditor()
        }
    }

    private var activeController: FountainEditorController {
        if desk.isPreviewing { return desk.projectionController }
        return splitHasFocus ? splitEditorController : editorController
    }

    private var activeCursor: FountainCursorContext {
        if desk.isPreviewing { return desk.projectionCursor }
        return splitHasFocus ? splitCursorContext : cursorContext
    }

    /// 分屏第二栏的纸面：同一集正文的第二个编辑器，各自滚动、各自选区。
    /// 试稿摊在纸面上时它只能看，正式稿等作者回到正文再改。
    private var splitPaneEditor: some View {
        GeometryReader { proxy in
            let pageWidth = studioSession?.documentOptions.pageWidth ?? ScreenplayDocumentOptions.a4Width
            let fitted = min(clampedPaperZoom, max(0.5, (Double(proxy.size.width) - 30) / pageWidth))
            splitPaperEditor(zoom: fitted)
                .equatable()
                .background(paperColor.swatch)
        }
        .onAppear {
            editorController.sibling = splitEditorController
            splitEditorController.sibling = editorController
        }
        .onDisappear {
            _ = splitEditorController.flushEditing()
            editorController.sibling = nil
            splitEditorController.sibling = nil
            splitHasFocus = false
        }
        .onReceive(NotificationCenter.default.publisher(for: ScreenplayEditorSync.scriptDidFocus)) { note in
            splitHasFocus = splitEditorController.owns(note.object as AnyObject?)
        }
    }

    private func splitPaperEditor(zoom: Double) -> FountainTextEditor {
        let _ = elementStyleRevision
        let source = Binding<String>(
            get: {
                let text = project.screenplayText
                return project.currentEpisode?.sourceFormat.preservesLiteralText == true ? text : FountainParser.finalDraftEditorText(text)
            },
            set: { value in
                guard boundDocumentID == nil || boundDocumentID == project.currentDocumentID else { return }
                let body = project.currentEpisode?.sourceFormat.preservesLiteralText == true ? value : FountainParser.finalDraftEditorText(value)
                project.screenplayText = body
                project.currentEpisode?.bodyText = body
            })
        return FountainTextEditor(text: source, paragraphAssignments: documentAssignmentsBinding,
            cursorContext: $splitCursorContext,
            elementStyles: workspaceState?.elementStyles ?? ScreenplayElementStyleDefinition.defaultStyles,
            controller: splitEditorController, focusSceneIndex: -1,
            zoomScale: zoom, isEditable: !desk.isPreviewing, showsInvisibleCharacters: showsInvisibles,
            studioSession: studioSession, paperColor: paperColor,
            typewriterEnabled: typewriterEnabled, typewriterMark: typewriterMark,
            onExitFocusMode: exitFocusMode, showsStructureLines: structureLines)
    }

    private var canStroke: Bool {
        historicalRevision == nil && isVisible && studioSession?.isCurrentDocument == true
            && boundDocumentID == project.currentDocumentID
    }

    private var strokeScopes: [CreativeCaptureScope] {
        if isCurrentManuscriptEmpty { return [.beginning] }
        var scopes: [CreativeCaptureScope] = []
        if editorController.selectedRange.length > 0 { scopes.append(.selection) }
        return scopes + [.insertion, .scene, .continuation]
    }

    private var defaultStrokeScope: CreativeCaptureScope {
        if isCurrentManuscriptEmpty { return .beginning }
        let selection = editorController.selectedRange
        if selection.length > 0 { return .selection }
        let text = project.screenplayText as NSString
        let caret = min(selection.location, text.length)
        let rest = text.substring(from: caret)
        return rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .continuation : .insertion
    }

    private var strokeScopeDetail: String {
        switch desk.composerScope {
        case .selection: "只改所选的 \(editorController.selectedRange.length) 个字符，其余正文不动"
        case .insertion: "插在光标所在段落之后，前后原文不动"
        case .scene: "这一场可改，场外正文不动"
        case .document: "整集可改"
        case .continuation: "接在本集末尾"
        case .beginning: "空白页，先试一个开场"
        }
    }

    private func beginStroke(scope: CreativeCaptureScope? = nil) {
        guard canStroke, !desk.isPreviewing else { return }
        let requested = scope ?? defaultStrokeScope
        desk.composerScope = strokeScopes.contains(requested) ? requested : defaultStrokeScope
        desk.showsStrokeError = false
        if creativeSession?.isSending != true { creativeSession?.clearError() }
        withAnimation(.smooth(duration: 0.2)) { desk.isComposing = true }
    }

    /// Capture the scope from the live buffer at the moment of sending, then
    /// send one request. The author keeps writing while it runs.
    private func sendStroke() {
        guard canStroke else { return }
        if let session = creativeSession, session.isSending {
            session.report(WorkbenchError.message("上一笔还在写。可以先停止它，再试新的一笔。"))
            return
        }
        // The model cannot know what kind of drama this is unless it is told;
        // it would assume one. The frame is checked here, before anything is sent.
        guard WorkFrameStore.shared.frame(for: project.id).hasGenre else {
            creativeSession?.report(WorkbenchError.message(WorkFrame.missingGenre))
            desk.isComposing = true
            return
        }
        let scope = desk.composerScope
        guard prepareCreativeScope(scope), let session = creativeSession else { return }
        session.episodeOrdinal = project.currentEpisode?.ordinal ?? 1
        session.instructionDraft = desk.composerText
        session.stopAtDraft = scope.acceptsStopAt ? desk.composerStopAt : ""
        session.reachDraft = scope.writingKind.map { desk.composerReach.fits($0) ? desk.composerReach : .exchange } ?? .exchange
        session.preservationDraft = desk.composerPreservations
        session.mode = desk.composerIsBold ? .restructure : .refine
        session.send(settings: aiSettings)
        guard session.isSending else { return }
        withAnimation(.smooth(duration: 0.2)) { desk.isComposing = false }
        desk.awaitsStroke = true
        desk.showsStrokeError = false
        desk.hasPendingReply = false
        desk.hasReadyProposal = false
        desk.clearComposer()
        returnFocusToPaper()
    }

    /// A finished request opens on the page only if the author is not in the
    /// middle of writing; otherwise a quiet notice waits for them.
    private func strokeDidFinish() {
        guard let session = creativeSession else { return }
        let awaited = desk.awaitsStroke
        desk.awaitsStroke = false
        let fresh = session.branch?.activeRevision
        if let projection = desk.projection {
            if let fresh, fresh.id != projection.revisionID, fresh.source == .ai { openProjection() }
            else if session.errorMessage.isEmpty, !session.latestReply.isEmpty { desk.showsReply = true }
            return
        }
        guard session.hasCandidate, session.errorMessage.isEmpty, fresh?.source == .ai,
              session.branch?.status == .ready else {
            if awaited, !session.errorMessage.isEmpty { desk.showsStrokeError = true }
            // The model may ask before it writes. Its question waits quietly.
            else if awaited, !session.hasCandidate, !session.latestReply.isEmpty { desk.hasPendingReply = true }
            return
        }
        let isQuiet = Date.now.timeIntervalSince(desk.lastFormalEditAt) > 1.5 && !editorController.hasMarkedText
        if awaited && isQuiet && !session.sourceHasChanged && !desk.isComposing {
            openProjection()
        } else {
            desk.hasReadyProposal = true
        }
    }

    private func openProjection() {
        guard let session = creativeSession, let branch = session.branch,
              let revision = branch.activeRevision, let range = session.capturedRange,
              let source = branch.sourceDocuments.first(where: { $0.documentID == branch.documentID }),
              branch.documentID == project.currentDocumentID, historicalRevision == nil else { return }
        guard !editorController.hasMarkedText else {
            desk.hasReadyProposal = true
            return
        }
        _ = editorController.flushEditing()
        session.refreshReferenceState()
        do {
            let projection = try ProposalProjection(branchID: branch.id, revisionID: revision.id,
                baseline: source.text, range: range)
            let candidate = session.candidateDraft
            var assignments = projection.projectedAssignments(
                workspaceState?.documentElementAssignments ?? [], candidate: candidate)
            // Elements the author chose on this very text come back with it.
            if let choices = session.elementChoices(for: candidate) {
                assignments = projection.assignments(assignments, replacingWindowWith: choices, candidate: candidate)
            }
            withAnimation(.smooth(duration: 0.22)) {
                desk.open(projection, text: projection.text(candidate: candidate), assignments: assignments)
            }
        } catch { present(error) }
    }

    private typealias TrialReading = (projection: ProposalProjection, text: String, candidate: String,
                                      elements: [ProposalElementChoice])

    /// Pull the trial paper's live text and element choices into the round.
    private func flushProjectionEdits() -> TrialReading? {
        Self.readTrial(desk: desk, session: creativeSession)
    }

    private static func readTrial(desk: AuthoringDesk, session: CreativeRevisionSession?) -> TrialReading? {
        guard let projection = desk.projection, let session,
              session.branch?.id == projection.branchID else { return nil }
        // Before AppKit has made the trial editor, the bound text is current.
        let projected = desk.projectionController.flushEditing() ?? desk.projectionText
        guard let candidate = projection.candidate(in: projected) else { return nil }
        let elements = projection.explicitElements(in: projected, assignments: desk.projectionAssignments)
        session.updateCandidate(candidate, elements: elements)
        return (projection, projected, candidate, elements)
    }

    private var proposalChangeCount: Int {
        guard let projection = desk.projection,
              let candidate = projection.candidate(in: desk.projectionText) else { return 0 }
        return projection.hunks(candidate: candidate).count
    }

    private var canKeepOnlyHere: Bool {
        guard let session = creativeSession, session.writingGoal == nil, !session.isSending,
              !session.sourceHasChanged, !session.referenceReviewRequired, desk.projection != nil else { return false }
        return proposalChangeCount > 1
    }

    private func keepProposal(onlyHere: Bool = false) {
        guard let session = creativeSession else { return }
        guard let live = flushProjectionEdits() else {
            session.report(WorkbenchError.message("试稿纸面与本轮原文对不上，正文没有改动。"))
            return
        }
        if onlyHere {
            let caret = desk.projectionController.selectedRange.location - live.projection.prefixUTF16
            let hunks = live.projection.hunks(candidate: live.candidate)
            guard let hunk = ProposalDiff.hunk(at: caret, in: hunks) else {
                desk.flash("把光标放在想留下的那处改动里，再选“只留这一处”。")
                return
            }
            // The kept change brings the elements the author gave it on the
            // trial; the formal lines around it keep their own.
            let formal = live.projection.originalElements(workspaceState?.documentElementAssignments ?? [])
            session.updateCandidate(ProposalDiff.keepingOnly(hunk, original: live.projection.original,
                                                             candidate: live.candidate),
                elements: ProposalDiff.keepingOnlyElements(hunk, original: formal, candidate: live.elements))
        }
        // Adoption saves the candidate first; its element choices follow any
        // normalization and are applied with the text in one undo step.
        session.adopt(currentDocuments: creativeCurrentDocuments, apply: commitCreativeChange)
        guard session.isApplied else {
            // The trial on the paper stays whole; a failed partial keep must
            // not leave the round's candidate cut down to one change.
            if onlyHere { session.updateCandidate(live.candidate, elements: live.elements) }
            return
        }
        withAnimation(.smooth(duration: 0.22)) { desk.closeProjection() }
        returnFocusToPaper()
        presentInk(onlyHere ? "只留下了这一处。完整试稿在历史里；⌘Z 可撤回。" : "已留下。⌘Z 可撤回这一笔。",
                   autoDismissAfter: 3.5)
    }

    /// Sets the trial aside once its hand edits and element choices are saved.
    /// If saving fails, the trial stays on the paper with the reason; nothing
    /// pretends to have reached the disk. Returns whether the paper closed.
    @discardableResult
    private func setAsideProposal() -> Bool {
        guard let projection = desk.projection else { return true }
        // A trial left over from another round has nothing to save into this one.
        if let session = creativeSession, session.branch?.id == projection.branchID {
            guard flushProjectionEdits() != nil else {
                desk.setAsideFailed = true
                session.report(WorkbenchError.message("试稿纸面与本轮原文对不上，没能保存；试稿仍在纸面上。"))
                return false
            }
            do { try session.flushCandidateEdits() }
            catch {
                desk.setAsideFailed = true
                session.report(WorkbenchError.message("试稿没有保存，仍留在纸面上：\(error.localizedDescription)"))
                return false
            }
            if desk.setAsideFailed { session.clearError() }
        }
        withAnimation(.smooth(duration: 0.22)) { desk.closeProjection() }
        if let session = creativeSession, session.hasCandidate, session.canContinue { desk.hasReadyProposal = true }
        returnFocusToPaper()
        return true
    }

    private func tryAnotherProposal() {
        guard let session = creativeSession, !session.isSending else { return }
        _ = flushProjectionEdits()
        session.tryAnother(settings: aiSettings)
    }

    private func sendFollowup() {
        guard let session = creativeSession, !session.isSending,
              !session.followupDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        _ = flushProjectionEdits()
        session.send(settings: aiSettings)
    }

    /// The formal text moved under a trial. Reopen the composer with the same
    /// direction so the author can try again against what is there now.
    private func retryFromCurrent() {
        if let session = creativeSession, !session.sourceHasChanged {
            _ = flushProjectionEdits()
            session.retryWithCurrentReferences(settings: aiSettings)
            return
        }
        let previousIntent = creativeSession?.branch?.intent
        let instruction = previousIntent?.instruction ?? ""
        let scope = creativeSession?.writingGoal.map { goal -> CreativeCaptureScope in
            switch goal.kind {
            case .beginning: .beginning
            case .continuation: .continuation
            case .insertion: .insertion
            }
        }
        withAnimation(.smooth(duration: 0.22)) { desk.closeProjection() }
        desk.hasReadyProposal = false
        beginStroke(scope: scope ?? .scene)
        desk.composerText = instruction
        desk.composerPreservations = previousIntent?.preservations.joined(separator: "\n") ?? ""
        desk.composerStopAt = previousIntent?.writingGoal?.stopAt ?? ""
        desk.composerReach = previousIntent?.writingGoal?.reach ?? .exchange
        desk.composerIsBold = previousIntent?.mode == .restructure
    }

    private var authoringActions: AuthoringActions {
        let session = creativeSession
        let isPreviewing = desk.isPreviewing
        let glances = studioSession?.planningController?.glances
        return AuthoringActions(
            canGlance: canGlance,
            canStroke: canStroke && session?.isSending != true,
            isComposing: desk.isComposing,
            isPreviewing: isPreviewing,
            canKeep: isPreviewing && session?.canAdopt == true,
            canKeepOnlyHere: canKeepOnlyHere,
            canDismiss: isPreviewing || desk.isComposing || session?.isSending == true || glances?.isSending == true,
            primary: {
                if desk.isPreviewing { keepProposal() }
                else if desk.isComposing { sendStroke() }
                else if showsWritingStart, !writingSeed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    startCreativeWriting(writingSeed.trimmingCharacters(in: .whitespacesAndNewlines))
                } else { beginStroke() }
            },
            keepOnlyHere: { keepProposal(onlyHere: true) },
            dismiss: {
                if desk.isPreviewing { setAsideProposal() }
                else if desk.isComposing { desk.isComposing = false; returnFocusToPaper() }
                else if session?.isSending == true { session?.stop() }
                else { glances?.stop() }
            },
            togglePanel: { studioSession?.planningController?.toggleGlancePanel() })
    }

    // MARK: 看一眼 on the 正文

    private var canGlance: Bool {
        canStroke && !desk.isPreviewing && !isCurrentManuscriptEmpty
            && studioSession?.planningController?.glances.isSending == false
    }

    /// The words picked, or the scene the caret is in, from where the author
    /// picks or wherever the model chooses. The result opens beside the paper.
    private func glanceManuscript(_ reach: GlanceReach? = nil, from seat: GlanceSeat? = nil) {
        guard canGlance, let planning = studioSession?.planningController else { return }
        planning.glance(.manuscript(reach ?? planning.defaultReach), from: seat, settings: aiSettings)
    }

    @ViewBuilder private var creativeInspector: some View {
        if let creativeSession {
            CreativeRevisionInspector(session: creativeSession,
                canCaptureSelection: editorController.selectedRange.length > 0,
                canBeginWriting: isCurrentManuscriptEmpty,
                onCapture: { openCreativeInspector(scope: $0) },
                onAdopt: {
                    if desk.isPreviewing { keepProposal() }
                    else { creativeSession.adopt(currentDocuments: creativeCurrentDocuments, apply: commitCreativeChange) }
                },
                onOpenOnPaper: openProjection,
                onUndo: {
                    creativeSession.undo(currentDocuments: creativeCurrentDocuments, apply: commitCreativeChange)
                },
                onLoad: { saved in
                    do {
                        if saved.id == creativeSession.branch?.id {
                            try creativeSession.resume(currentDocuments: creativeCurrentDocuments())
                        } else {
                            guard !hasUnsentCreativeRequirements else {
                                throw WorkbenchError.message("当前还有未发送或未记下的文字。先发送、记下或清空，再打开往轮；你的输入已保留。")
                            }
                            try creativeSession.load(saved, currentDocuments: creativeCurrentDocuments())
                        }
                    }
                    catch { creativeSession.report(error) }
                },
                onOpenEvidence: openCreativeEvidence,
                onClose: { showsCreativeInspector = false })
                .environment(aiSettings)
        } else {
            ContentUnavailableView("共创暂时无法打开", systemImage: "doc.text",
                description: Text("请重新打开当前剧本后再试。"))
        }
    }

    @discardableResult
    private func openCreativeInspector(scope requestedScope: CreativeCaptureScope? = nil,
                                       initialSeed: String? = nil) -> Bool {
        let prepared = prepareCreativeScope(requestedScope, initialSeed: initialSeed)
        if prepared || creativeSession != nil { showsCreativeInspector = true }
        return prepared
    }

    /// Opens or restores this document's collaboration session and, when asked,
    /// captures a new scope from the flushed live buffer. Shows no UI itself.
    @discardableResult
    private func prepareCreativeScope(_ requestedScope: CreativeCaptureScope?,
                                      initialSeed: String? = nil) -> Bool {
        guard studioSession?.planningController?.flushTextEdits() != false else { return false }
        guard historicalRevision == nil, isVisible, boundDocumentID == project.currentDocumentID,
              let text = editorController.flushEditing() else { return false }
        do {
            let session: CreativeRevisionSession
            if let existing = creativeSession, existing.documentID == project.currentDocumentID {
                session = existing
            } else if let retained = CreativeSessionRecoveryCache.take(projectID: project.id, documentID: project.currentDocumentID) {
                session = retained
                creativeSession = retained
            } else {
                session = CreativeRevisionSession(projectID: project.id, documentID: project.currentDocumentID,
                    store: try LockedBundleStore.project(project.id))
                creativeSession = session
                try session.restore(currentDocuments: CreativeProjectSnapshot.capture(project, liveText: text))
            }
            session.episodeOrdinal = project.currentEpisode?.ordinal ?? 1
            try session.resume(currentDocuments: CreativeProjectSnapshot.capture(project, liveText: text))
            if requestedScope != nil || !session.hasScope {
                if session.isSending || session.needsRequestRecovery || session.needsReceiptRecovery {
                    throw WorkbenchError.message("请先停止当前请求或完成保存恢复，再开始新一轮；当前试稿已保留。")
                }
                if session.branch != nil, !session.followupDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    throw WorkbenchError.message("当前还有未发送的要求。先发送或清空这段要求，再开始新一轮。")
                }
                if initialSeed != nil, hasUnsentCreativeRequirements {
                    throw WorkbenchError.message("已保留你正在填写的创作要求，请在正文共创中继续。")
                }
                let retainedDraft = session.branch == nil
                    ? (session.instructionDraft, session.preservationDraft, session.stopAtDraft, session.mode) : nil
                let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let scope = requestedScope ?? (empty ? .beginning : (editorController.selectedRange.length > 0 ? .selection : .scene))
                let range = try CreativeScopeCapture.range(in: text, selection: editorController.selectedRange, scope: scope,
                    overrides: ScreenplayScenes.headingOverrides(assignments: workspaceState?.documentElementAssignments ?? [],
                                                                  styles: workspaceState?.elementStyles ?? []))
                let sources = CreativeProjectSnapshot.capture(project, liveText: text)
                try session.capture(sources: sources, range: range, scope: scope,
                    title: sources.first(where: { $0.documentID == project.currentDocumentID })?.title ?? project.title)
                if let retainedDraft {
                    session.instructionDraft = retainedDraft.0
                    session.preservationDraft = retainedDraft.1
                    session.stopAtDraft = retainedDraft.2
                    session.mode = retainedDraft.3
                }
                if let initialSeed { session.instructionDraft = initialSeed }
            }
            session.noteDocumentChanged(text)
            #if DEBUG
            desk.debugSession = session
            #endif
            return true
        } catch {
            if let creativeSession { creativeSession.report(error) }
            else { present(error) }
            return false
        }
    }

    /// Puts the caret on the scene heading, so the next keystroke or stroke
    /// lands where the author is looking.
    private func jumpToScene(_ index: Int) {
        guard historicalRevision == nil else { return }
        // An unsaved trial stays on the paper; the caret does not move under it.
        if desk.isPreviewing, !setAsideProposal() { return }
        // 侧栏的场次按作者的元素指定划分，这里也一样，序号才对得上。
        let overrides = studioSession.map {
            ScreenplayScenes.headingOverrides(assignments: $0.paragraphAssignments, styles: $0.workspace.elementStyles)
        } ?? []
        guard let text = editorController.flushEditing(),
              let range = FountainParser.characterRange(forSceneAt: index, in: text, overrides: overrides) else { return }
        editorController.selectRange(NSRange(location: range.location, length: 0))
        editorController.focusEditor()
        focusedSceneIndex = index
    }

    private var documentReferenceNavigationKey: String {
        "\(documentNavigation.pending?.id ?? "")|\(boundDocumentID?.uuidString ?? "")|\(isVisible)|\(studioSession?.planningController != nil)"
    }

    private func openPendingDocumentReference() {
        guard isVisible, historicalRevision == nil, let reference = documentNavigation.pending,
              reference.projectID == project.id || reference.documentID == project.currentDocumentID,
              boundDocumentID == project.currentDocumentID, let studioSession else { return }
        if reference.kind == .material {
            guard let planning = studioSession.planningController else { return }
            documentNavigation.finish(reference)
            guard planning.plan.beats.contains(where: { $0.id == reference.documentID }) else {
                present(WorkbenchError.message("引用的资料条目已经不在当前项目中。"))
                return
            }
            planningModeRaw = ScreenplayPlanningMode.bagua.rawValue
            planning.focus(reference.documentID)
            return
        }
        guard reference.documentID == project.currentDocumentID else { return }
        if desk.isPreviewing, !setAsideProposal() { return }
        planningModeRaw = ScreenplayPlanningMode.script.rawValue
        guard reference.kind == .screenplayScene, let anchor = reference.anchor else {
            documentNavigation.finish(reference)
            editorController.focusEditor()
            return
        }
        guard let text = editorController.flushEditing() else { return }
        let paragraphs = ScreenplayElementResolver.paragraphs(in: text, assignments: studioSession.paragraphAssignments,
                                                              styles: studioSession.workspace.elementStyles)
        let scenes = ScreenplayScenes.split(paragraphs)
        var occurrences: [String: Int] = [:]
        for scene in scenes {
            occurrences[scene.heading, default: 0] += 1
            let record = studioSession.workspace.sceneRecords.first { $0.order == scene.number - 1 && $0.heading == scene.heading }
            let currentAnchor = record.map { "scene-" + $0.id.uuidString.lowercased() }
                ?? "heading-" + String(LockedBundleStore.hash(scene.heading).prefix(16)) + "-\(occurrences[scene.heading]!)"
            if currentAnchor == anchor, let paragraph = scene.paragraphs.first {
                documentNavigation.finish(reference)
                editorController.selectRange(NSRange(location: paragraph.range.location, length: 0))
                editorController.focusEditor()
                return
            }
        }
        documentNavigation.finish(reference)
        present(WorkbenchError.message("已打开分集，但引用的场景已改名、删除或重新编排，无法确认原位置。"))
    }

    /// Leaving the document: save trial edits, stop any request, clear the page.
    /// Leaving cannot wait for a disk. When saving fails this returns false and
    /// the round, with its unsaved text and element choices, stays in memory
    /// for this launch (see `suspend`).
    @discardableResult
    private func closeCreativeInspector() -> Bool {
        if desk.isPreviewing { _ = flushProjectionEdits() }
        let saved = creativeSession?.suspend() ?? true
        desk.reset()
        showsCreativeInspector = false
        creativeEvidence = nil
        return saved
    }

    private func presentUnsavedTrialNotice() {
        presentInk("试稿没能保存，已在本次打开期间保留；回到原处可以继续并重试保存。", autoDismissAfter: 6)
    }

    private func creativeCurrentDocuments() throws -> [CreativeDocumentSnapshot] {
        guard historicalRevision == nil, isVisible,
              boundDocumentID == project.currentDocumentID,
              studioSession?.isCurrentDocument == true,
              let text = editorController.flushEditing() else {
            throw WorkbenchError.message("当前正文已切换，请回到这轮所属的文档。")
        }
        return CreativeProjectSnapshot.capture(project, liveText: text)
    }

    private func commitCreativeChange(_ prepared: CreativePreparedChange) throws {
        guard historicalRevision == nil, isVisible,
              boundDocumentID == prepared.branch.documentID,
              let studioSession, let creativeSession else {
            throw WorkbenchError.message("当前文档已切换，原稿未被覆盖。")
        }
        saveTask?.cancel()
        // The trial's element choices travel only with the exact text they
        // were made on; undo restores elements from its own snapshot.
        let elements = prepared.branch.status == .applying
            ? prepared.changeSet.operations.first.flatMap { creativeSession.elementChoices(for: $0.replacement) } ?? []
            : []
        let text = try CreativeEditorCommit.apply(prepared, session: studioSession, store: creativeSession.store,
                                                  elementChoices: elements)
        lastSavedText = text
        revisionCheckpointText = text
        lastCheckpointAt = .now
        isDocumentEdited = false
        validatedFinalDraftXML = nil
        elementStyleRevision += 1
        creativeSession.noteDocumentChanged(text)
        scheduleFormatAudit(text)
    }

    private func openCreativeEvidence(_ evidence: CreativeEvidenceReference) {
        guard let creativeSession,
              let source = creativeSession.sourceDocuments.first(where: { $0.documentID == evidence.documentID }),
              source.contentHash == evidence.sourceHash,
              let quote = try? CreativeScopeCapture.excerpt(in: source.text, range: evidence.range.nsRange),
              quote.utf16.elementsEqual(evidence.quote.utf16) else {
            creativeSession?.report(WorkbenchError.message("这处引用与保存的原文不符，未跳转到其他位置。"))
            return
        }
        creativeEvidence = CreativeEvidenceReaderRequest(evidence: evidence, source: source)
    }

    private func canLocateCreativeEvidence(_ evidence: CreativeEvidenceReference) -> Bool {
        historicalRevision == nil && isVisible && evidence.documentID == project.currentDocumentID
            && boundDocumentID == evidence.documentID
            && LockedBundleStore.hash(project.screenplayText) == evidence.sourceHash
    }

    private func locateCreativeEvidence(_ evidence: CreativeEvidenceReference) {
        guard canLocateCreativeEvidence(evidence), let text = editorController.flushEditing(),
              LockedBundleStore.hash(text) == evidence.sourceHash else {
            creativeSession?.report(WorkbenchError.message("正文已变化，引用仍可在保存的快照中阅读。"))
            return
        }
        editorController.selectRange(evidence.range.nsRange)
        editorController.focusEditor()
    }

    private var manuscriptToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button("试一笔", systemImage: "sparkles") { beginStroke() }
                .labelStyle(.iconOnly)
                .help("在光标处、所选文字或本集末尾试一笔；试稿出现在同一张纸上（⌘↩）")
                .accessibilityLabel("试一笔")
                .disabled(!canStroke || desk.isPreviewing || desk.isComposing || creativeSession?.isSending == true)
        }
    }

    private func applyConvertedScript(
        _ delivery: ScriptFormatEngine.FormattedScriptDelivery,
        allowsEpisodeSplit: Bool = false
    ) {
        if allowsEpisodeSplit,
           project.episodes.count <= 1,
           let parts = EpisodeMarkerSplitter.split(delivery.fountainText) {
            if !project.screenplayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                _ = workspaceState?.addRevision(title: "转换前版本", fountainText: project.screenplayText)
            }
            do {
                let count = try StoryEpisodeStore.applySplitEpisodes(
                    project: project,
                    parts: parts,
                    in: modelContext
                )
                conversionWarnings = delivery.classification.warnings
                conversionElements = delivery.classification.elements
                ScreenplayEditorSync.noteEpisodeSplit(projectID: project.id, text: project.screenplayText)
                presentInk("已拆成 \(count) 集", autoDismissAfter: 4)
            } catch {
                present(error)
            }
            return
        }
        if !project.screenplayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            _ = workspaceState?.addRevision(title: "转换前版本", fountainText: project.screenplayText)
        }
        project.screenplayText = delivery.fountainText
        project.currentEpisode?.bodyText = delivery.fountainText
        workspaceState?.documentElementAssignments = delivery.assignments
        conversionWarnings = delivery.classification.warnings
        conversionElements = delivery.classification.elements
        revisionCheckpointText = delivery.fountainText
        lastCheckpointAt = .now
        saveNow(checkpoint: false, textOverride: delivery.fountainText)
    }

    private func documentStatus(zoom: Double) -> some View {
        HStack(spacing: 8) {
            if project.projectFormat == .shortDrama && historicalRevision == nil {
                let counts = outlineCache.counts(
                    in: project.screenplayText,
                    assignments: workspaceState?.documentElementAssignments ?? [],
                    styles: workspaceState?.elementStyles ?? []
                )
                Text("第 \(project.currentEpisode?.ordinal ?? 1) 集 · 1 页 · 目标 90 秒").monospacedDigit()
                Text(counts.summary)
                    .foregroundStyle(counts.isLong ? Color.orange : Color.secondary)
                    .help(counts.guidance)
            } else {
                Text("\(editorController.currentPage) / \(editorController.pageCount) 页")
                    .monospacedDigit()
            }
            let frame = WorkFrameStore.shared.frame(for: project.id)
            if historicalRevision == nil, frame.target != nil {
                ScreenplayEpisodeTargetLabel(
                    measure: outlineCache.measure(in: project.screenplayText, unit: frame.unit), frame: frame)
            } else {
                Text("本集 \(outlineCache.wordCount(in: historicalRevision?.fountainText ?? project.screenplayText).formatted()) 字")
                    .monospacedDigit()
                    .help("本集全部文字，含场景标题与人物名；中文每字计 1，英文每词计 1，不计空格与标点。")
            }
            Text(isDocumentEdited ? "正在保存…" : "已保存").foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if project.projectFormat != .shortDrama && historicalRevision == nil {
                ScreenplayInputHint(controller: editorController)
                Spacer(minLength: 4)
            }
            Menu {
                Button("本集正文…") { exportEpisodePDF() }
                Button("整剧 PDF 交付…") { exportProjectPDF() }
                Button("Word 征稿版 (.docx)…") { openSubmissionExport() }
                Button("Final Draft (.fdx)…") { exportFinalDraft() }
                Button("原文 (.txt)…") { exportPlainText() }
            } label: {
                Label("导出", systemImage: "square.and.arrow.up")
            }
            .labelStyle(.iconOnly)
            .menuStyle(.borderedButton)
            .controlSize(.small)
            .help("导出本集 PDF、整剧 PDF、Word 征稿版、Final Draft 或原文文本")
            .accessibilityLabel("导出")
            .disabled(historicalRevision != nil)
            Menu {
                Picker("主题", selection: $themeID) {
                    ForEach(EditorThemeStore.shared.all) { theme in
                        Text(theme.title).tag(theme.id)
                    }
                }
                .pickerStyle(.inline)
                Toggle("总是使用浅色主题", isOn: $alwaysLightTheme)
                Divider()
                SettingsLink { Text("编辑主题…") }
            } label: {
                Label("主题", systemImage: "paintpalette")
            }
            .labelStyle(.iconOnly)
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("主题：\(EditorThemeStore.shared.theme(themeID).title)。只改屏幕上的纸面与文字颜色，导出的 PDF 始终是白纸")
            .accessibilityLabel("主题，决定纸面与文字颜色")
            .accessibilityValue(EditorThemeStore.shared.theme(themeID).title)
            Menu {
                Toggle("适合窗口宽度", isOn: $fitsPaperWidth)
                ForEach(screenplayZoomValues, id: \.self) { value in
                    Button("\(Int(value * 100))%") { setPaperZoom(value) }
                }
            } label: { Text("\(Int(zoom * 100))%").monospacedDigit() }
            .menuStyle(.borderlessButton).fixedSize()
            .help("纸面缩放：\(Int(zoom * 100))%；可选择适合窗口宽度")
            .accessibilityLabel("纸面缩放")
            .accessibilityValue("\(Int(zoom * 100))%")
        }
        .interfaceFont(.caption)
        .padding(.horizontal, 12)
        .frame(minHeight: 34)
        .studioGlassSurface(cornerRadius: 12)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var documentAssignmentsBinding:
        Binding<[ScreenplayParagraphElementAssignment]> {
        Binding(
            get: { workspaceState?.documentElementAssignments ?? [] },
            set: { assignments in
                guard boundDocumentID == nil || boundDocumentID == project.currentDocumentID else { return }
                workspaceState?.documentElementAssignments = assignments
                markEditedAndScheduleSave()
            }
        )
    }

    private var focusedActions: ScreenplayFocusedActions {
        // While a trial is on the page, element commands reach the trial
        // buffer; document-wide typography waits until the author returns.
        let controller = activeController
        return ScreenplayFocusedActions(
            canEdit: true,
            canFormatCurrentElement: !desk.isPreviewing && currentElementStyle.baseType != .pageBreak,
            canPolishSelection: !desk.isPreviewing && cursorContext.selectedRange.length > 0,
            applyElement: { controller.applyElement($0) },
            showElementMenu: { controller.showElementMenu() },
            documents: documents.map {
                ScreenplayDocumentReference(id: $0.id, title: $0.title)
            },
            activeDocumentID: project.currentDocumentID,
            newDocument: {
                saveNow(checkpoint: true)
                _ = onCreateDocument()
            },
            newProject: {
                saveNow(checkpoint: true)
                _ = onCreateProject()
            },
            selectDocument: { documentID in
                guard documentID != project.id else { return }
                saveNow(checkpoint: true)
                onSelectDocument(documentID)
            },
            deleteDocument: { documentID in
                saveNow(checkpoint: true)
                onDeleteDocument(documentID)
            },
            renameDocument: {
                renameDraft = project.title
                showingRenamePrompt = true
            },
            saveDocument: {
                saveNow(checkpoint: true)
            },
            importScreenplay: {
                NotificationCenter.default.post(name: .storyMentorImportScript, object: nil)
            },
            pasteConvert: {
                showingPasteConvertSheet = true
            },
            tidyEpisodeElements: {},
            exportFountain: { exportPlainText() },
            exportFinalDraft: {
                exportFinalDraft()
            },
            exportMarkdown: {},
            exportPDF: {
                exportEpisodePDF()
            },
            exportProjectPDF: { exportProjectPDF() },
            exportDOCX: { openSubmissionExport() },
            currentElementName: activeCursor.elementName,
            currentElementFontName: currentElementStyle.fontName,
            currentElementFontStyle: currentElementStyle.fontStyle,
            currentElementAlignment: currentElementStyle.alignment,
            currentElementFontSize: currentElementStyle.fontSize,
            currentElementIsUppercase: currentElementStyle.isUppercase,
            isCurrentElementTypographyDefault: isCurrentElementTypographyDefault,
            availableFontNames: availableFontNames,
            setCurrentElementFont: setCurrentElementFont,
            setCurrentElementFontStyle: setCurrentElementFontStyle,
            setCurrentElementAlignment: setCurrentElementAlignment,
            setCurrentElementFontSize: setCurrentElementFontSize,
            toggleCurrentElementUppercase: {
                mutateCurrentElementTypography(field: "uppercase") { $0.isUppercase.toggle() }
            },
            resetCurrentElementTypography: resetCurrentElementTypography,
            customizeElements: { showingElementSettings = true },
            polishSelection: openSelectionAssistant,
            polishHistory: {},
            perform: { performScreenplayCommand($0) },
            macros: studioSession?.documentOptions.macros ?? []
        )
    }

    /// 面板命令交给 sheet；直接命令在这里作用于光标或选区。
    private func performScreenplayCommand(_ command: ScreenplayCommand) {
        guard historicalRevision == nil, let session = studioSession, session.isCurrentDocument else { return }
        if command.isSheet {
            screenplayCommand = command
            return
        }
        let controller = activeController
        _ = controller.flushEditing()
        let text = session.text
        let selection = controller.selectedRange
        let paragraphs = ScreenplayElementResolver.paragraphs(
            in: text, assignments: session.paragraphAssignments, styles: session.workspace.elementStyles
        )
        switch command {
        case .selectScene:
            let scenes = ScreenplayScenes.split(paragraphs)
            if let scene = ScreenplayScenes.sceneContaining(selection.location, in: scenes),
               let range = ScreenplayScenes.range(of: scene) {
                controller.selectRange(range)
            }
        case .caseChange(let mode):
            guard selection.length > 0 else {
                present(WorkbenchError.message("先选中要改大小写的文字。"))
                return
            }
            let original = (text as NSString).substring(with: selection)
            let changed = mode.apply(original)
            guard changed != original else { return }
            session.replace(range: selection, with: changed, title: mode.title)
            controller.selectRange(NSRange(location: selection.location, length: (changed as NSString).length))
        case .insertNote:
            controller.applyElement(ScreenplayElementStyleID.note)
        case .insertAlternateDialogue:
            let value = text as NSString
            let line = value.paragraphRange(for: NSRange(location: selection.location, length: 0))
            // 插在当前段落末尾的换行之前，新的一行接在它后面。
            var end = NSMaxRange(line)
            if end > line.location, value.character(at: end - 1) == 0x0A { end -= 1 }
            let picked = selection.length > 0 ? (text as NSString).substring(with: selection) : ""
            session.replace(range: NSRange(location: end, length: 0), with: "\n【替代台词】" + picked, title: "替代台词")
        case .rebuildSmartType:
            var options = session.documentOptions
            let scenes = ScreenplayScenes.split(paragraphs)
            var entries = options.smartTypeEntries
            entries["characters"] = ScreenplayReports.speakers(in: paragraphs)
            entries["locations"] = uniqueValues(scenes.compactMap(\.location))
            entries["times"] = uniqueValues(scenes.compactMap { $0.hasHeading ? sceneTime(in: $0.heading) : nil })
            entries["transitions"] = uniqueValues(paragraphs.filter { $0.type == .transition }.map(\.text))
            options.smartTypeEntries = entries
            session.documentOptions = options
        case .tagAllCharacters:
            var production = session.productionOptions
            let categoryID = production.tagCategories.first { $0.name == ProductionTagKind.castMember.rawValue }?.id
                ?? production.tagCategories.first?.id
            guard let categoryID else { return }
            for name in ScreenplayReports.speakers(in: paragraphs)
            where !production.tags.contains(where: { $0.linkedCharacter == name && $0.categoryID == categoryID }) {
                production.tags.append(ProductionTag(name: name, categoryID: categoryID, linkedCharacter: name))
            }
            session.productionOptions = production
            session.save()
        case .setTextColor(let hex):
            applyColorMark(selection, hex: hex, isText: true, session: session)
        case .setHighlight(let hex):
            applyColorMark(selection, hex: hex, isText: false, session: session)
        case .addBookmark:
            session.addBookmark()
        case .insertMacro(let id):
            guard let macro = session.documentOptions.macros.first(where: { $0.id == id }) else { return }
            session.replace(range: selection, with: macro.text, title: "插入宏「\(macro.name)」")
        default:
            break
        }
    }

    /// 给选区设置文字颜色或高亮色；hex 为 nil 时清除选区里这一类颜色。
    private func applyColorMark(_ range: NSRange, hex: String?, isText: Bool, session: ScreenplayStudioSession) {
        guard range.length > 0 else {
            present(WorkbenchError.message("先选中要设置颜色的文字。"))
            return
        }
        var production = session.productionOptions
        production.colorMarks = production.colorMarks.compactMap { mark in
            guard NSIntersectionRange(mark.range.nsRange, range).length > 0 else { return mark }
            var copy = mark
            if isText { copy.textColorHex = nil } else { copy.highlightHex = nil }
            return copy.textColorHex == nil && copy.highlightHex == nil ? nil : copy
        }
        if let hex {
            production.colorMarks.append(ProductionColorMark(
                range: ProductionTextRange(range),
                textColorHex: isText ? hex : nil,
                highlightHex: isText ? nil : hex
            ))
        }
        session.productionOptions = production
        session.save()
    }

    private func uniqueValues(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// 场景标题里最后一段的时间词，例如“内. 候车室 - 清晨”的“清晨”。
    private func sceneTime(in heading: String) -> String? {
        guard let tail = heading.components(separatedBy: " - ").last?.trimmingCharacters(in: .whitespaces),
              !tail.isEmpty, tail != heading else { return nil }
        return tail
    }

    private var viewActions: ScreenplayViewActions {
        ScreenplayViewActions(
            zoom: clampedPaperZoom,
            fitsWidth: fitsPaperWidth,
            showsRuler: showsRuler,
            showsInvisibles: showsInvisibles,
            setZoom: { setPaperZoom($0) },
            setFitsWidth: { fitsPaperWidth = $0 },
            setShowsRuler: { showsRuler = $0 },
            setShowsInvisibles: { showsInvisibles = $0 },
            themeID: themeID,
            setTheme: { themeID = $0 },
            alwaysLightTheme: alwaysLightTheme,
            setAlwaysLightTheme: { alwaysLightTheme = $0 },
            typewriterEnabled: typewriterEnabled,
            setTypewriterEnabled: { typewriterEnabled = $0 },
            typewriterMark: typewriterMark,
            setTypewriterMark: { typewriterMark = $0 },
            structureLines: structureLines,
            setStructureLines: { structureLines = $0 },
            focusMode: focusMode,
            setFocusMode: { focusMode = $0 }
        )
    }

    /// 专注模式：与 Final Draft 一样进入全屏并收起工具栏；关闭时恢复工具栏，并退出由它进入的全屏。
    private func applyFocusWindow(_ focused: Bool) {
        guard let window = NSApp.keyWindow else { return }
        window.toolbar?.isVisible = !focused
        let isFullScreen = window.styleMask.contains(.fullScreen)
        if focused, !isFullScreen {
            focusEnteredFullScreen = true
            window.toggleFullScreen(nil)
        } else if !focused, focusEnteredFullScreen {
            focusEnteredFullScreen = false
            if isFullScreen { window.toggleFullScreen(nil) }
        }
    }

    /// Esc 退出专注模式；不在专注模式时返回 false，Esc 照常交给编辑器。
    private func exitFocusMode() -> Bool {
        guard focusMode else { return false }
        focusMode = false
        return true
    }

    private var clampedPaperZoom: Double {
        min(3, max(0.5, paperZoom))
    }

    private var screenplayZoomValues: [Double] {
        [0.5, 0.75, 1, 1.25, 1.5, 2, 2.5, 3]
    }

    private func setPaperZoom(_ value: Double) {
        paperZoom = min(3, max(0.5, value))
        fitsPaperWidth = false
    }

    private var currentElementStyle: ScreenplayElementStyleDefinition {
        let styles = workspaceState?.elementStyles
            ?? ScreenplayElementStyleDefinition.defaultStyles
        return styles.first { $0.id == cursorContext.elementID }
            ?? ScreenplayElementStyleDefinition.defaultStyle(
                id: ScreenplayElementStyleID.action
            )!
    }

    private var availableFontNames: [String] {
        var names = ScreenplayFontCatalog.installedFixedPitchFamilies
        names += NSFontManager.shared.availableFontFamilies.sorted().filter { !names.contains($0) }
        if !names.contains(currentElementStyle.fontName) {
            names.insert(currentElementStyle.fontName, at: 0)
        }
        return names
    }

    private var isCurrentElementTypographyDefault: Bool {
        guard let defaults = ScreenplayElementStyleDefinition.defaultTextFormatting(
            for: currentElementStyle, format: project.projectFormat
        ) else {
            return false
        }
        return currentElementStyle.hasSameTextFormatting(as: defaults)
    }

    private var finalDraftExportDocument: FinalDraftDocument {
        FinalDraftDocument(xml: finalDraftExportSnapshot ?? "")
    }

    private func exportFinalDraft() {
        guard historicalRevision == nil, !desk.isPreviewing, let studioSession,
              boundDocumentID == project.currentDocumentID else { return }
        do {
            finalDraftExportSnapshot = try FinalDraftEditorExport.prepare(session: studioSession)
            pendingExportKind = "finalDraftVerified"
            exportingFinalDraft = true
        } catch { present(error) }
    }

    private func exportPlainText() {
        guard historicalRevision == nil, !desk.isPreviewing, let studioSession,
              boundDocumentID == project.currentDocumentID else { return }
        do {
            plainTextExportSnapshot = try ScreenplayTextExport.capture(session: studioSession)
            pendingExportKind = "plainText"
            exportingPlainText = true
        } catch { present(error) }
    }

    @MainActor
    private func configureDocument() async {
        let leftTrialUnsaved = !closeCreativeInspector()
        creativeSession = nil
        saveTask?.cancel()
        inkDismissTask?.cancel()
        sceneCountTask?.cancel()
        formatAuditTask?.cancel()
        if leftTrialUnsaved { presentUnsavedTrialNotice() }

        do {
            let documentID = project.currentDocumentID
            boundDocumentID = documentID
            let state = try ProjectPersistenceStore.screenplayState(
                for: project,
                in: modelContext
            )
            workspaceState = state
            var migratedBody = false
            for episode in project.episodes {
                guard !episode.sourceFormat.preservesLiteralText else { continue }
                let cleaned = FountainParser.elementFormattedText(FountainParser.finalDraftEditorText(episode.bodyText))
                if cleaned != episode.bodyText {
                    episode.bodyText = cleaned
                    migratedBody = true
                }
            }
            let cleanedBody = project.currentEpisode?.sourceFormat.preservesLiteralText == true
                ? project.screenplayText
                : FountainParser.elementFormattedText(FountainParser.finalDraftEditorText(project.screenplayText))
            if cleanedBody != project.screenplayText {
                project.screenplayText = cleanedBody
                project.currentEpisode?.bodyText = cleanedBody
                migratedBody = true
            }
            if migratedBody {
                state.documentElementAssignments = Self.elementAssignments(for: project.screenplayText, format: project.projectFormat)
            }
            if project.currentEpisode?.sourceFormat.preservesLiteralText != true, rewriteFinalDraftFingerprints(in: state) {
                migratedBody = true
            }
            if migratedBody {
                try ProjectPersistenceStore.savePendingChanges(in: modelContext)
                ScreenplayEditorSync.noteEpisodeSplit(projectID: project.id, text: project.screenplayText, resetAssignments: false)
            }
            try ScreenplayVersionStore.migrateLegacy(state)
            studioSession = ScreenplayStudioSession(project: project, workspace: state,
                                                    modelContext: modelContext, editor: editorController)
            do {
                if let retained = CreativeSessionRecoveryCache.take(projectID: project.id, documentID: documentID) {
                    creativeSession = retained
                    retained.episodeOrdinal = project.currentEpisode?.ordinal ?? 1
                    try retained.resume(currentDocuments: CreativeProjectSnapshot.capture(project))
                } else {
                    let session = CreativeRevisionSession(projectID: project.id, documentID: documentID,
                        store: try LockedBundleStore.project(project.id))
                    creativeSession = session
                    session.episodeOrdinal = project.currentEpisode?.ordinal ?? 1
                    try session.restore(currentDocuments: CreativeProjectSnapshot.capture(project))
                }
            } catch {
                // A damaged collaboration history must not stop authoring the
                // independent screenplay document.
                creativeSession?.report(error)
            }
            lastSavedText = project.screenplayText
            revisionCheckpointText = project.screenplayText
            lastCheckpointAt = .now
            revision = 0
            isDocumentEdited = false
            validatedFinalDraftXML = nil
            ledgerIntegrityValid = state.memoryLedger.verify()

            if !ledgerIntegrityValid {
                presentInk(
                    "创作记录校验异常；修复前不会执行可信导出。"
                )
            } else {
                if !project.screenplayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !state.memoryLedger.entries.contains(where: {
                       $0.event.kind == "textCheckpoint"
                   }) {
                    var baseline = Self.screenplayMemoryIndex(for: project.screenplayText,
                        overrides: ScreenplayScenes.headingOverrides(assignments: state.documentElementAssignments,
                                                                    styles: state.elementStyles))
                    baseline["revision"] = "0"
                    baseline["reason"] = "baselineMigration"
                    baseline["screenplayFingerprint"] = scriptFingerprint(
                        project.screenplayText
                    )
                    state.appendMemoryEvent(kind: "textCheckpoint", payload: baseline)
                }
                state.appendMemoryEvent(
                    kind: "documentOpened",
                    payload: [
                        "revision": "\(revision)",
                        "screenplayFingerprint": scriptFingerprint(project.screenplayText),
                    ]
                )
            }

            try ProjectPersistenceStore.savePendingChanges(in: modelContext)
            await Task.yield()
            scheduleFormatAudit(project.screenplayText)
            editorController.focusEditor()
        } catch {
            present(error)
        }
    }

    private func screenplayDidChange(from oldValue: String, to newValue: String) {
        creativeSession?.noteDocumentChanged(newValue)
        guard oldValue != newValue else { return }
        let cleaned = project.currentEpisode?.sourceFormat.preservesLiteralText == true ? newValue : FountainParser.finalDraftEditorText(newValue)
        if cleaned != newValue {
            project.screenplayText = cleaned
            project.currentEpisode?.bodyText = cleaned
            if let state = workspaceState {
                _ = rewriteFinalDraftFingerprints(in: state)
            }
            return
        }
        revision += 1
        isDocumentEdited = true
        validatedFinalDraftXML = nil
        desk.lastFormalEditAt = .now
        scheduleFormatAudit(newValue)
        scheduleSave()
    }

    /// The episode as it is now: the live text if it is open, its saved body if not.
    static func digestEpisode(_ episodeID: UUID, in project: StoryProject) -> StoryDigestEpisode? {
        let episode = project.episodes.first { $0.id == episodeID }
        guard episode != nil || project.currentDocumentID == episodeID else { return nil }
        let text = project.currentDocumentID == episodeID ? project.screenplayText : (episode?.bodyText ?? "")
        return StoryDigestEpisode(id: episodeID, title: episode?.title ?? "", ordinal: episode?.ordinal ?? 1, text: text)
    }

    /// Same classifier as the 43-episode audit. Narration quotes stay quiet;
    /// a standalone quote with no character cue still warns. The scan runs
    /// off the main actor so a large paste is not classified on the UI thread.
    private func scheduleFormatAudit(_ text: String) {
        formatAuditTask?.cancel()
        let snapshot = text
        guard !snapshot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            conversionWarnings = []
            return
        }
        formatAuditTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let found = await Task.detached(priority: .utility) {
                ScriptElementFormatAudit.issues(in: snapshot)
            }.value
            guard !Task.isCancelled else { return }
            conversionWarnings = found.map {
                ScriptConversionWarning(
                    index: $0.paragraphIndex,
                    message: "段落 \($0.paragraphIndex + 1)：\($0.detail)"
                )
            }
        }
    }

    private func markEditedAndScheduleSave() {
        isDocumentEdited = true
        scheduleSave()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            saveNow(checkpoint: false)
        }
    }

    private func handleDisappear() {
        saveTask?.cancel()
        inkDismissTask?.cancel()
        formatAuditTask?.cancel()
        sceneCountTask?.cancel()
        saveNow(checkpoint: true)
    }

    private func handleFlushNotification(_ notification: Notification) {
        guard notification.object as? UUID == project.id, historicalRevision == nil else { return }
        _ = editorController.flushEditing()
    }

    private func handleEpisodeSplit(_ notification: Notification) {
        guard notification.object as? UUID == project.id,
              let text = notification.userInfo?["text"] as? String,
              historicalRevision == nil else { return }
        guard boundDocumentID == nil || boundDocumentID == project.currentDocumentID else { return }
        editorController.presentExternalText(text, selecting: NSRange(location: 0, length: 0))
        if notification.userInfo?["resetAssignments"] as? Bool != false {
            workspaceState?.documentElementAssignments = []
        }
        elementStyleRevision += 1
        revisionCheckpointText = text
        lastCheckpointAt = .now
        saveNow(checkpoint: false, textOverride: text)
    }

    private func runHeartbeatCheckpoint() {
        saveNow(checkpoint: true)
    }

    private func checkpointHeartbeat() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, historicalRevision == nil,
                  project.screenplayText != revisionCheckpointText else { continue }
            runHeartbeatCheckpoint()
        }
    }

    private static func elementAssignments(for text: String, format: StoryProjectFormat) -> [ScreenplayParagraphElementAssignment] {
        let styles = ScreenplayElementStyleDefinition.defaultStyles(for: format)
        let names = ScriptFormatEngine.mineCharacterNames(from: text)
        return FountainParser.paragraphs(in: text, knownCharacterNames: names).filter { !$0.trimmedText.isEmpty }.map { paragraph in
            ScreenplayParagraphElementAssignment(
                paragraphIndex: paragraph.index,
                elementStyleID: styles.first(where: { $0.baseType == paragraph.inferredType })?.id ?? ScreenplayElementStyleID.action,
                textFingerprint: paragraph.trimmedText
            )
        }
    }

    private func rewriteFinalDraftFingerprints(in state: ScreenplayWorkspaceState) -> Bool {
        let updated = state.documentElementAssignments.map { assignment in
            var copy = assignment
            let cleaned = FountainParser.finalDraftEditorText(assignment.textFingerprint)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned != assignment.textFingerprint {
                copy.textFingerprint = cleaned
            }
            return copy
        }
        guard updated != state.documentElementAssignments else { return false }
        state.documentElementAssignments = updated
        return true
    }

    private func saveNow(checkpoint: Bool, textOverride: String? = nil) {
        saveTask?.cancel()
        saveTask = nil
        guard boundDocumentID == nil || boundDocumentID == project.currentDocumentID else { return }
        // Imports update the model before AppKit has rendered the new value.
        // In that narrow window, flushing the text view would return the old
        // screenplay and overwrite the import. An explicit source of truth
        // keeps imports atomic while ordinary saves still flush live editing.
        // The historical paper is a read-only projection. Its controller may
        // still receive window lifecycle callbacks, so never flush it into
        // the live project while history mode is active.
        let text: String
        if historicalRevision != nil && textOverride == nil {
            text = project.screenplayText
        } else {
            text = textOverride ?? editorController.flushEditing() ?? project.screenplayText
        }

        let previousActiveRevisionID = project.currentEpisode?.activeRevisionID
        var createdCheckpoint = false
        var advancedActiveRevision = false
        do {
            if let state = workspaceState,
               shouldCreateCheckpoint(for: text, explicitlyRequested: checkpoint) {
                guard state.addRevision(
                    title: checkpoint ? "手动保存前" : "自动保存前",
                    fountainText: text,
                    sourceOutline: ScreenplayVersionStore.outlineSnapshot(project),
                    templateID: nil,
                    adoptedScenesData: project.currentEpisode?.adoptedScenesData,
                    parentID: project.currentEpisode?.activeRevisionID
                ) else {
                    throw NSError(domain: "ScreenplayVersionStore", code: 1, userInfo: [NSLocalizedDescriptionKey: state.lastVersionError ?? "版本快照保存失败"])
                }
                // The newest checkpoint is the formal source for episode-aware
                // context extraction. Advance this pointer only after the
                // snapshot is present and matches the text being saved.
                if let revision = state.revisions.first, revision.fountainText == text {
                    project.currentEpisode?.activeRevisionID = revision.id
                    advancedActiveRevision = true
                }
                if ledgerIntegrityValid {
                    recordCheckpointMemory(of: text, in: state, payload: [
                        "revision": "\(revision)",
                        "reason": checkpoint ? "explicitSave" : "automaticMilestone",
                        "previousFingerprint": scriptFingerprint(revisionCheckpointText),
                        "screenplayFingerprint": scriptFingerprint(text),
                        "characters": "\(text.count)",
                    ])
                }
                revisionCheckpointText = text
                lastCheckpointAt = .now
                createdCheckpoint = true
            }
            project.screenplayText = text
            project.touch()
            workspaceState?.updatedAt = .now
            if checkpoint, !createdCheckpoint, ledgerIntegrityValid {
                workspaceState?.appendMemoryEvent(
                    kind: "documentSaved",
                    payload: [
                        "revision": "\(revision)",
                        "screenplayFingerprint": scriptFingerprint(text),
                    ]
                )
            }
            try ProjectPersistenceStore.savePendingChanges(in: modelContext)
            lastSavedText = text
            isDocumentEdited = false
        } catch {
            if advancedActiveRevision, let episode = project.currentEpisode {
                // Keep a failed persistence attempt from pointing the active
                // episode at a checkpoint that was not actually saved.
                episode.activeRevisionID = previousActiveRevisionID
            }
            isDocumentEdited = true
            present(error)
        }
    }

    private func shouldCreateCheckpoint(
        for text: String,
        explicitlyRequested: Bool
    ) -> Bool {
        if explicitlyRequested, workspaceState?.revisions.isEmpty == true,
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        guard text != revisionCheckpointText else {
            return false
        }
        if explicitlyRequested { return true }
        if Date.now.timeIntervalSince(lastCheckpointAt) >= 5 { return true }
        // A new scene is a milestone. Counting scenes parses the whole
        // episode, so it happens off the main thread and decides afterwards.
        guard let previousScenes = sceneCounts.count(of: revisionCheckpointText),
              let currentScenes = sceneCounts.count(of: text) else {
            countScenesThenSave(previous: revisionCheckpointText, current: text)
            return false
        }
        return currentScenes > previousScenes
    }

    private func countScenesThenSave(previous: String, current: String) {
        let counts = sceneCounts
        guard !counts.isCounting else { return }
        counts.isCounting = true
        sceneCountTask = Task { @MainActor in
            let found = await Task.detached(priority: .utility) {
                (FountainParser.scenes(in: previous).count, FountainParser.scenes(in: current).count)
            }.value
            counts.isCounting = false
            guard !Task.isCancelled else { return }
            counts.store(found.0, of: previous)
            counts.store(found.1, of: current)
            guard found.1 > found.0, project.screenplayText == current,
                  revisionCheckpointText == previous, historicalRevision == nil else { return }
            saveNow(checkpoint: false)
        }
    }

    /// The memory event that goes with a checkpoint. Its scene index parses
    /// the whole episode, so it is built off the main thread and appended
    /// when ready; the checkpoint itself is already saved.
    private func recordCheckpointMemory(of text: String, in state: ScreenplayWorkspaceState,
                                        payload: [String: String]) {
        let context = modelContext
        let container = context.container
        let documentID = state.projectID
        let overrides = ScreenplayScenes.headingOverrides(assignments: state.documentElementAssignments,
                                                         styles: state.elementStyles)
        Task { @MainActor in
            let index = await Task.detached(priority: .utility) {
                Self.screenplayMemoryIndex(for: text, overrides: overrides)
            }.value
            // A context does not retain its container. The editor can close
            // during indexing; retain the store, then resolve a fresh model
            // instead of touching a reference invalidated by reset/deletion.
            withExtendedLifetime(container) {
                guard let current = try? ProjectPersistenceStore.existingScreenplayState(documentID: documentID, in: context),
                      !current.isDeleted else { return }
                current.appendMemoryEvent(kind: "textCheckpoint",
                                          payload: index.merging(payload) { _, new in new })
                try? context.save()
            }
        }
    }

    nonisolated private static func screenplayMemoryIndex(for text: String,
        overrides: [FountainSceneHeadingOverride] = []) -> [String: String] {
        let scenes = FountainParser.scenes(in: text, overrides: overrides)
        let characters = Set(scenes.flatMap(\.characterNames)).sorted()
        let paragraphs = FountainParser.paragraphs(in: text)
            .filter { !$0.trimmedText.isEmpty }
        let counts = Dictionary(grouping: paragraphs, by: \.inferredType)
            .map { "\($0.key.rawValue)=\($0.value.count)" }
            .sorted()
            .joined(separator: ",")
        let headings = scenes.map(\.heading).joined(separator: " | ")
        let sceneDigest = scenes.map { scene in
            let cast = scene.characterNames.isEmpty
                ? "无已识别人名"
                : scene.characterNames.joined(separator: "、")
            return "场 \(scene.index + 1)｜\(scene.heading)｜\(cast)｜\(scene.summary)"
        }.joined(separator: "\n")
        return [
            "sceneHeadings": String(headings.prefix(2_400)),
            "sceneDigest": String(sceneDigest.prefix(7_200)),
            "knownCharacters": characters.joined(separator: "、"),
            "elementCounts": counts,
            "unresolvedMarkers": "\(text.components(separatedBy: "[[").count - 1)",
            "scenes": "\(scenes.count)",
        ]
    }

    /// 被动 toast：只播报导入/导出结果。DS 不再做写作引导，
    /// 这里没有任何建议、接受与反馈路径。

    private func scriptFingerprint(_ text: String) -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in normalized.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }

    private func presentInk(
        _ text: String,
        autoDismissAfter seconds: Double? = nil
    ) {
        inkDismissTask?.cancel()
        inkText = text
        isInkPresented = true
        if let seconds {
            inkDismissTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                isInkPresented = false
            }
        }
    }

    private func setCurrentElementFont(_ fontName: String) {
        mutateCurrentElementTypography(field: "fontFamily") {
            $0.fontName = fontName
        }
    }

    private func setCurrentElementFontStyle(
        _ fontStyle: ScreenplayElementFontStyle
    ) {
        mutateCurrentElementTypography(field: "fontStyle") {
            $0.fontStyle = fontStyle
        }
    }

    private func setCurrentElementAlignment(
        _ alignment: ScreenplayElementTextAlignment
    ) {
        mutateCurrentElementTypography(field: "alignment") {
            $0.alignment = alignment
        }
    }

    private func setCurrentElementFontSize(_ requestedSize: Double) {
        guard requestedSize.isFinite, requestedSize > 0 else { return }
        mutateCurrentElementTypography(field: "fontSize") {
            $0.fontSize = requestedSize
        }
    }

    private func mutateCurrentElementTypography(
        field: String,
        update: (inout ScreenplayElementStyleDefinition) -> Void
    ) {
        guard let state = workspaceState else { return }
        var styles = state.elementStyles
        guard let index = styles.firstIndex(where: {
            $0.id == cursorContext.elementID
        }) else { return }
        update(&styles[index])
        state.elementStyles = styles
        elementStyleRevision += 1
        recordTypographyChange(
            kind: "elementTypographyChanged",
            payload: [
                "field": field,
                "elementID": styles[index].id,
                "elementName": styles[index].displayName,
                "fontName": styles[index].fontName,
                "fontSize": String(format: "%.2f", styles[index].fontSize),
                "bold": styles[index].isBold ? "true" : "false",
                "italic": styles[index].isItalic ? "true" : "false",
                "uppercase": styles[index].isUppercase ? "true" : "false",
                "alignment": styles[index].alignment.rawValue,
            ]
        )
    }

    private func resetCurrentElementTypography() {
        guard let state = workspaceState else { return }
        var styles = state.elementStyles
        guard let index = styles.firstIndex(where: {
            $0.id == cursorContext.elementID
        }) else { return }
        let style = styles[index]
        guard let defaults = ScreenplayElementStyleDefinition.defaultTextFormatting(
            for: style, format: project.projectFormat
        ) else { return }
        styles[index].applyTextFormatting(from: defaults)
        state.elementStyles = styles
        recordTypographyChange(
            kind: "elementTypographyReset",
            payload: [
                "elementID": style.id,
                "elementName": style.displayName,
                "fontName": defaults.fontName,
                "fontSize": String(format: "%.2f", defaults.fontSize),
                "fontStyle": defaults.fontStyle.rawValue,
                "uppercase": defaults.isUppercase ? "true" : "false",
                "alignment": defaults.alignment.rawValue,
            ]
        )
    }

    private func recordTypographyChange(
        kind: String,
        payload: [String: String]
    ) {
        isDocumentEdited = true
        validatedFinalDraftXML = nil
        if ledgerIntegrityValid {
            var eventPayload = payload
            eventPayload["revision"] = "\(revision)"
            eventPayload["screenplayFingerprint"] = scriptFingerprint(
                project.screenplayText
            )
            workspaceState?.appendMemoryEvent(kind: kind, payload: eventPayload)
        }
        scheduleSave()
    }

    private func handleExport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            if ledgerIntegrityValid {
                workspaceState?.appendMemoryEvent(
                    kind: "screenplayExported",
                    payload: [
                        "revision": "\(revision)",
                        "format": pendingExportKind,
                        "filename": url.lastPathComponent,
                        "screenplayFingerprint": scriptFingerprint(project.screenplayText),
                    ]
                )
                try? ProjectPersistenceStore.savePendingChanges(in: modelContext)
            }
            let message = pendingExportKind == "finalDraftVerified"
                ? "Final Draft 已通过回读校验并导出。"
                : "剧本已导出。"
            presentInk(message, autoDismissAfter: 5)
        case .failure(let error):
            present(error)
        }
        pendingExportKind = ""
        validatedFinalDraftXML = nil
        finalDraftExportSnapshot = nil
    }

    private func exportProjectPDF() {
        guard historicalRevision == nil else { return }
        guard studioSession?.planningController?.flushTextEdits() != false else { return }
        saveNow(checkpoint: false)
        guard !isDocumentEdited else { return }
        do {
            let store = try LockedBundleStore.project(project.id)
            let workshop = try workshopSession?.document ?? WorkshopStore.existing(store)
            let plan = studioSession?.planningController?.plan ?? SeriesStoryPlanStore.read(projectID: project.id) ?? ScreenplayStoryPlan()
            let snapshot = ProjectDeliveryExport.snapshot(project: project, plan: plan, workshop: workshop,
                                                          printSources: try episodePrintSources())
            guard let folder = try ProjectDeliveryExport.promptAndWrite(snapshot, watermark: studioSession?.documentOptions.watermarkText ?? "") else { return }
            presentInk("整剧 PDF 已交付到 \(folder.lastPathComponent)。", autoDismissAfter: 6)
        } catch {
            present(error)
        }
    }

    private func openSubmissionExport() {
        guard historicalRevision == nil, !desk.isPreviewing, studioSession != nil else { return }
        showingSubmissionExport = true
    }

    /// Word 征稿版范围里的集：本集用纸面上的正文和版式；全剧和前几集用整剧交付的那一份，
    /// 每一集按它自己的元素样式，没有正文的集不写进去，告诉作者是哪几集。
    private func submissionEpisodes(_ scope: ScreenplaySubmissionExportSheet.Scope,
                                    count: Int) throws -> ScreenplaySubmissionExportSheet.Episodes {
        guard historicalRevision == nil, let session = studioSession, session.isCurrentDocument else {
            throw WorkbenchError.message("正文尚未准备好，请稍后再导出。")
        }
        guard session.planningController?.flushTextEdits() != false else {
            throw WorkbenchError.message("大纲里的修改还没有写回，请稍后再导出。")
        }
        saveNow(checkpoint: false)
        guard !isDocumentEdited else { throw WorkbenchError.message("正文还没有保存好，请稍后再导出。") }
        if scope == .current {
            guard let episode = project.currentEpisode else { throw WorkbenchError.message("请先选择一集。") }
            let print = ManuscriptExport.EpisodePrint(assignments: session.paragraphAssignments,
                                                      styles: session.workspace.elementStyles,
                                                      document: session.documentOptions,
                                                      production: session.productionOptions)
            return .init(episodes: [.init(heading: ScreenplaySubmission.heading(ordinal: episode.ordinal, title: episode.title),
                                          text: project.screenplayText, print: print)],
                         missing: [])
        }
        let store = try LockedBundleStore.project(project.id)
        let workshop = try workshopSession?.document ?? WorkshopStore.existing(store)
        let plan = session.planningController?.plan ?? SeriesStoryPlanStore.read(projectID: project.id) ?? ScreenplayStoryPlan()
        let snapshot = ProjectDeliveryExport.snapshot(project: project, plan: plan, workshop: workshop,
                                                      printSources: try episodePrintSources())
        let slices = snapshot.episodes.sorted { $0.ordinal < $1.ordinal }
            .filter { scope == .all || $0.ordinal <= count }
        let fallback = ManuscriptExport.EpisodePrint(
            document: ScreenplayStudioSession.documentOptions(data: Data(), format: project.projectFormat))
        let written = slices.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return .init(episodes: written.map {
                         .init(heading: ScreenplaySubmission.heading(ordinal: $0.ordinal, title: $0.title),
                               text: $0.text, print: $0.print ?? fallback)
                     },
                     missing: slices.filter { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map(\.ordinal))
    }

    /// 每一集打印版用的元素指定、样式和文档选项。当前这一集用纸面上的；别的集用它存下的，
    /// 从没打开过的集不在这里，交付时按默认版式排。
    private func episodePrintSources() throws -> [UUID: ManuscriptExport.EpisodePrint] {
        var sources: [UUID: ManuscriptExport.EpisodePrint] = [:]
        for episode in project.episodes {
            if let session = studioSession, session.isCurrentDocument, episode.id == session.workspace.projectID {
                sources[episode.id] = .init(assignments: session.paragraphAssignments, styles: session.workspace.elementStyles,
                                            document: session.documentOptions, production: session.productionOptions)
            } else if let state = try ProjectPersistenceStore.existingScreenplayState(documentID: episode.id, in: modelContext) {
                sources[episode.id] = .init(
                    assignments: state.documentElementAssignments,
                    styles: state.elementStyles,
                    document: ScreenplayStudioSession.documentOptions(data: state.documentOptionsData, format: project.projectFormat),
                    production: ScreenplayStudioSession.productionOptions(data: state.productionOptionsData)
                )
            }
        }
        return sources
    }

    private func exportEpisodePDF() {
        saveNow(checkpoint: false)
        guard !isDocumentEdited else { return }
        guard let episode = project.currentEpisode else {
            present(WorkbenchError.message("请先选择一集。"))
            return
        }
        do {
            guard let session = studioSession, session.isCurrentDocument else {
                throw WorkbenchError.message("正文尚未准备好，请稍后再导出。")
            }
            let file = try ManuscriptExport.screenplayFile(
                projectTitle: project.title,
                part: "第\(episode.ordinal)集",
                text: project.screenplayText,
                assignments: session.paragraphAssignments,
                styles: session.workspace.elementStyles,
                document: session.documentOptions,
                production: session.productionOptions
            )
            guard let url = try ManuscriptExport.promptAndWrite(file) else { return }
            presentInk("已写入 \(url.lastPathComponent)。", autoDismissAfter: 4)
        } catch {
            present(error)
        }
    }

    private func safeFilename(_ rawTitle: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let clean = rawTitle.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "无题剧本" : clean
    }

    private func present(_ error: Error) {
        errorMessage = error.localizedDescription
        showingError = true
        isInkPresented = false
    }
}

/// Scene counts of the last few texts, counted off the main thread.
@MainActor
private final class ScreenplaySceneCounts {
    private var counts: [(text: String, count: Int)] = []
    var isCounting = false

    func count(of text: String) -> Int? {
        counts.first { $0.text == text }?.count
    }

    func store(_ count: Int, of text: String) {
        counts.removeAll { $0.text == text }
        counts.append((text, count))
        if counts.count > 4 { counts.removeFirst(counts.count - 4) }
    }
}

@MainActor
private final class ScreenplayOutlineCache {
    private var text = ""
    private var sceneSnapshots: [FountainSceneSnapshot] = []
    private var lengthCounts: ShortDramaLengthAssessment.Counts?
    private var lengthKey = ""
    private var wordCountText: String?
    private var wordCountValue = 0

    func scenes(in text: String) -> [FountainSceneSnapshot] {
        refresh(text)
        return sceneSnapshots
    }

    /// Counted once per text, not on every redraw of the status bar.
    func wordCount(in text: String) -> Int {
        if wordCountText != text {
            wordCountText = text
            wordCountValue = ManuscriptWordCount.count(in: text)
        }
        return wordCountValue
    }

    private var measureText: String?
    private var measureUnit = WorkFrame.Unit.characters
    private var measureValue = 0.0

    /// The episode's length in the 作品框架's unit, also once per text.
    func measure(in text: String, unit: WorkFrame.Unit) -> Double {
        if unit == .characters { return Double(wordCount(in: text)) }
        if measureText != text || measureUnit != unit {
            measureText = text
            measureUnit = unit
            measureValue = WorkFrame.measure(text, in: unit)
        }
        return measureValue
    }

    func counts(
        in text: String,
        assignments: [ScreenplayParagraphElementAssignment] = [],
        styles: [ScreenplayElementStyleDefinition] = []
    ) -> ShortDramaLengthAssessment.Counts {
        refresh(text)
        let key = assignments.map { "\($0.paragraphIndex):\($0.elementStyleID):\($0.textFingerprint)" }.joined(separator: "|")
            + "#"
            + styles.map { "\($0.id):\($0.baseTypeRawValue)" }.joined(separator: ",")
        if key != lengthKey {
            lengthKey = key
            lengthCounts = nil
        }
        if let lengthCounts { return lengthCounts }
        let value = ShortDramaLengthAssessment.counts(in: text, assignments: assignments, styles: styles)
        lengthCounts = value
        return value
    }

    private func refresh(_ text: String) {
        guard text != self.text else { return }
        self.text = text
        sceneSnapshots = FountainParser.scenes(in: text)
        lengthCounts = nil
    }
}

/// A narrow AppKit bridge for document semantics that SwiftUI does not expose:
/// the native title and the edited-dot in the red close button.
private struct WindowDocumentStateBridge: NSViewRepresentable {
    let title: String
    let isDocumentEdited: Bool

    func makeNSView(context: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        Task { @MainActor in
            guard let window = nsView.window else { return }
            window.title = title
            window.isDocumentEdited = isDocumentEdited
            window.titleVisibility = .visible
        }
    }
}

/// Final Draft's hint bar: what Tab and Return do here, or the element
/// shortcuts while ⌘ is held. Its own view, so a new hint redraws only this.
private struct ScreenplayInputHint: View {
    let controller: FountainEditorController

    var body: some View {
        Text(controller.heldModifierHint ?? controller.inputHint)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .accessibilityLabel("按键提示：\(controller.heldModifierHint ?? controller.inputHint)")
    }
}
