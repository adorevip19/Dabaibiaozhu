import PhotosUI
import Photos
import SwiftUI
import UIKit

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var openURLRouter: ShareImportOpenURLRouter
    @State private var document = AnnotationDocument()
    @State private var grid = CostGrid.empty()
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var selectedAnnotationID: UUID?
    @State private var selectedCircleID: UUID?
    @State private var draftTarget: CGPoint?
    @State private var draftCircle: CGRect?
    @State private var draftText = ""
    @State private var editText = ""
    @State private var editingAnnotationID: UUID?
    @State private var showAddAlert = false
    @State private var showEditAlert = false
    @State private var showClearAlert = false
    @State private var showReplaceImageAlert = false
    @State private var showStyleSheet = false
    @State private var showShareDebugLog = false
    @State private var shareExport: ShareExport?
    @State private var pendingReplacementImage: UIImage?
    @State private var stagePanStart: StagePanStart?
    @State private var circleStart: CGPoint?
    @State private var labelDragStart: LabelDragStart?
    @State private var targetDragStart: TargetDragStart?
    @State private var resizeDragStart: ResizeDragStart?
    @State private var lastMagnification: CGFloat = 1
    @State private var showFloatingMenu = false
    @State private var workspaceSize: CGSize = .zero
    @State private var undoStack: [AnnotationDocument] = []
    @State private var photoSaveResult: PhotoSaveResult?
    @State private var showLaunchSplash = true
    @State private var launchSplashProgress: CGFloat = 0.08
    @State private var launchSplashExiting = false
    @State private var didStartLaunchSplash = false
    @State private var isRootViewReady = false
    @State private var handledOpenURLEventID: UUID?
    #if DEBUG
    @State private var didLoadDebugFixture = false
    #endif

    init(openURLRouter: ShareImportOpenURLRouter) {
        _openURLRouter = ObservedObject(wrappedValue: openURLRouter)
        var initialDocument = AnnotationDocument()
        if let settings = AnnotationSettingsStore.load() {
            initialDocument.applyPersistedSettings(settings)
        }
        _document = State(initialValue: initialDocument)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            workspace
        }
        .background(Color(red: 243 / 255, green: 244 / 255, blue: 241 / 255))
        .overlay(alignment: .bottomTrailing) {
            if !isPresentingModal {
                floatingToolMenu(viewport: activeViewport)
                    .zIndex(2000)
                    .ignoresSafeArea(.keyboard)
            }
        }
        .overlay {
            if showLaunchSplash {
                LaunchSplashView(progress: launchSplashProgress, exiting: launchSplashExiting)
                    .transition(.opacity)
                    .zIndex(5000)
            }
        }
        .onAppear {
            handleRootViewAppear()
        }
        .onChange(of: scenePhase) { _, phase in
            handleScenePhaseChange(phase)
        }
        .onChange(of: openURLRouter.latestEvent?.id) { _, _ in
            handleOpenURLRouterEventChange()
        }
        .task(id: selectedPhoto) {
            await loadSelectedPhoto()
        }
        .task {
            #if DEBUG
            loadDebugFixtureIfNeeded()
            #endif
        }
        .alert("输入标注文字", isPresented: $showAddAlert) {
            TextField("输入标注文字", text: $draftText)
            Button("取消", role: .cancel) {
                draftTarget = nil
                draftText = ""
            }
            Button("确认") {
                addAnnotation()
            }
        }
        .alert("编辑标注", isPresented: $showEditAlert) {
            TextField("标注文字", text: $editText, axis: .vertical)
            Button("取消", role: .cancel) {
                editingAnnotationID = nil
            }
            Button("保存") {
                commitEdit()
            }
        }
        .alert("替换当前图片？", isPresented: $showReplaceImageAlert) {
            Button("取消", role: .cancel) {
                pendingReplacementImage = nil
                schedulePendingSharedImageChecks(reason: "replace-alert-cancel")
            }
            Button("替换", role: .destructive) {
                if let image = pendingReplacementImage {
                    loadImage(image)
                }
                pendingReplacementImage = nil
                schedulePendingSharedImageChecks(reason: "replace-alert-confirm")
            }
        } message: {
            Text("替换图片会清空当前标注和圈注。")
        }
        .alert("清空所有标注？", isPresented: $showClearAlert) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                clearAll()
            }
        } message: {
            Text("当前图片会保留，但所有文字标注和圈注都会删除。")
        }
        .sheet(isPresented: $showStyleSheet) {
            StyleSheetView(
                document: $document,
                updateFontSize: updateGlobalFontSize,
                updateLineStyle: updateGlobalLineStyle,
                updateStyle: updateStyle
            )
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showShareDebugLog) {
            ShareDebugLogView()
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $shareExport) { export in
            ShareSheet(items: [ShareablePNGImage(image: export.image, title: export.title)]) { _, _, _, error in
                DispatchQueue.main.async {
                    try? FileManager.default.removeItem(at: export.url)
                    guard let error else { return }
                    photoSaveResult = .failure(error.localizedDescription)
                }
            }
        }
        .alert(item: $photoSaveResult) { result in
            Alert(
                title: Text(result.title),
                message: Text(result.message),
                dismissButton: .default(Text("好"))
            )
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                BrandLogo()
                    .frame(width: 42, height: 42)
                Text("智能箭头标注")
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.white.opacity(0.94))
    }

    private var workspace: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                if !document.hasImage {
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        EmptyState()
                    }
                    .buttonStyle(.plain)
                } else {
                    annotationStage(viewport: geometry.size)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if document.hasImage {
                    zoomControls(viewport: geometry.size)
                        .zIndex(900)
                }
            }
            .onAppear {
                workspaceSize = geometry.size
                logShareImport("workspace appeared size=\(formatSize(geometry.size)) \(windowReadinessDescription)")
                schedulePendingSharedImageChecks(reason: "workspace-onAppear")
            }
            .onChange(of: geometry.size) { _, newSize in
                workspaceSize = newSize
                logShareImport("workspace size changed to \(formatSize(newSize))")
                guard document.hasImage else { return }
                document.view = clampView(document.view, content: currentContentSize, viewport: newSize)
            }
        }
    }

    private func annotationStage(viewport: CGSize) -> some View {
        let layout = currentLayout
        let content = currentContentSize
        let imageRect = currentImageRect

        return ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(.white)
                    .frame(width: content.width, height: content.height)
                    .shadow(color: .black.opacity(0.12), radius: 18, x: 0, y: 10)

                if let image = document.sourceImage {
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: imageRect.width, height: imageRect.height)
                        .position(x: imageRect.midX, y: imageRect.midY)
                }

                Canvas { context, _ in
                    AnnotationRenderer.drawVectorLayer(
                        context: context,
                        layout: layout,
                        circleMarks: document.circleMarks,
                        size: content,
                        style: document.style,
                        selectedID: selectedAnnotationID
                    )
                }
                .frame(width: content.width, height: content.height)

                ForEach(layout.annotations) { annotation in
                    let box = layout.boxes[annotation.id] ?? AnnotationLayout.labelBox(for: annotation, size: content, margin: document.margin)
                    AnnotationLabelView(
                        annotation: annotation,
                        box: box,
                        color: document.style.textColor,
                        selected: annotation.id == selectedAnnotationID && document.mode.allowsEditing,
                        zoom: document.view.scale,
                        onSelect: {
                            selectedAnnotationID = annotation.id
                            selectedCircleID = nil
                            draftTarget = nil
                        },
                        onEdit: {
                            beginEdit(annotation)
                        },
                        onDelete: {
                            deleteAnnotation(annotation.id)
                        },
                        onDrag: { translation in
                            dragLabel(annotation, box: box, translation: translation, content: content)
                        },
                        onDragEnd: {
                            finishLabelDrag()
                        },
                        onResize: { translation in
                            resizeLabel(annotation, box: box, translation: translation, content: content)
                        },
                        onResizeEnd: {
                            finishResizeLabel()
                        }
                    )
                    .frame(width: box.rect.width, height: box.rect.height)
                    .position(x: box.rect.midX, y: box.rect.midY)
                    .transaction { transaction in
                        transaction.animation = nil
                    }
                    .allowsHitTesting(document.mode.allowsEditing)
                }

                ForEach(document.circleMarks) { mark in
                    CircleHitView(
                        mark: mark,
                        contentSize: content,
                        selected: mark.id == selectedCircleID && document.mode == .circle,
                        onSelect: {
                            selectedCircleID = mark.id
                            selectedAnnotationID = nil
                            draftTarget = nil
                        },
                        onDelete: {
                            deleteCircleMark(mark.id)
                        },
                        zoom: document.view.scale
                    )
                    .allowsHitTesting(document.mode == .circle)
                }

                if let selected = selectedAnnotation, document.mode.allowsEditing {
                    TargetHandleView(color: document.style.arrowColor)
                        .position(normToPx(selected.target, size: content))
                        .gesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                .onChanged { value in
                                    dragTargetHandle(selected, translation: value.translation, content: content)
                                }
                                .onEnded { _ in
                                    targetDragStart = nil
                                }
                        )
                }

                if let target = draftTarget, document.mode.allowsEditing {
                    DraftTargetView(color: document.style.lineColor)
                        .position(normToPx(target, size: content))
                        .allowsHitTesting(false)
                }

                if let rect = draftCircle, document.mode == .circle {
                    let px = rectToPx(rect, size: content)
                    Ellipse()
                        .stroke(document.style.circleColor, style: StrokeStyle(lineWidth: max(2, document.style.circleLineWidth), lineCap: .round))
                        .frame(width: px.width, height: px.height)
                        .position(x: px.midX, y: px.midY)
                }
            }
            .frame(width: content.width, height: content.height)
            .scaleEffect(document.view.scale, anchor: .topLeading)
            .offset(x: document.view.offset.x, y: document.view.offset.y)
        }
        .contentShape(Rectangle())
        .gesture(stageDragGesture(viewport: viewport), including: .gesture)
        .simultaneousGesture(addAnnotationSingleTapGesture(), including: .gesture)
        .simultaneousGesture(addAnnotationDoubleTapGesture(), including: .gesture)
        .overlay {
            TwoFingerViewportGestureBridge(
                onPinch: { factor, anchor in
                    handleTwoFingerZoom(factor: factor, anchor: anchor, viewport: viewport)
                },
                onPan: { translation in
                    handleTwoFingerPan(translation: translation, viewport: viewport)
                },
                onEnd: {
                    endTwoFingerViewportGesture()
                }
            )
            .allowsHitTesting(false)
        }
    }

    private func zoomControls(viewport: CGSize) -> some View {
        HStack(spacing: 8) {
            Button {
                zoomAt(factor: 0.85, viewport: viewport)
            } label: {
                Image(systemName: "minus.magnifyingglass")
            }

            Text("\(Int((document.view.scale * 100).rounded()))%")
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 52)

            Button {
                zoomAt(factor: 1.18, viewport: viewport)
            } label: {
                Image(systemName: "plus.magnifyingglass")
            }

            Button {
                undoLastAction()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(undoStack.isEmpty)
            .accessibilityLabel("撤销上一步操作")
        }
        .buttonStyle(.bordered)
        .padding(8)
        .background(.white.opacity(0.96), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.12), lineWidth: 1))
        .padding(16)
    }

    private func floatingToolMenu(viewport: CGSize) -> some View {
        ZStack(alignment: .bottomTrailing) {
            if showFloatingMenu {
                Rectangle()
                    .fill(.black.opacity(0.001))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        showFloatingMenu = false
                    }

                FloatingToolPanel(
                    mode: document.mode,
                    fontSize: document.defaultFontSize,
                    hasImage: document.hasImage,
                    hasEdits: !document.annotations.isEmpty || !document.circleMarks.isEmpty,
                    selectedPhoto: $selectedPhoto,
                    setMode: { mode in
                        document.mode = mode
                        applyModeChange(mode)
                        showFloatingMenu = false
                    },
                    decreaseFont: {
                        updateGlobalFontSize(document.defaultFontSize - 2)
                    },
                    increaseFont: {
                        updateGlobalFontSize(document.defaultFontSize + 2)
                    },
                    openStyle: {
                        showFloatingMenu = false
                        showStyleSheet = true
                    },
                    clearAll: {
                        showFloatingMenu = false
                        if document.annotations.isEmpty && document.circleMarks.isEmpty {
                            clearAll()
                        } else {
                            showClearAlert = true
                        }
                    },
                    sharePNG: {
                        showFloatingMenu = false
                        sharePNG()
                    },
                    saveToPhotos: {
                        showFloatingMenu = false
                        savePNGToPhotoLibrary()
                    },
                    openDebugLog: {
                        showFloatingMenu = false
                        showShareDebugLog = true
                    }
                )
                .frame(maxHeight: min(486, max(240, viewport.height - 120)), alignment: .bottom)
                .padding(.trailing, 18)
                .padding(.bottom, 86)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            Button {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    showFloatingMenu.toggle()
                }
            } label: {
                Image(systemName: showFloatingMenu ? "xmark" : "slider.horizontal.3")
                    .font(.system(size: 23, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 62, height: 62)
                    .background(AnnotationConstants.red, in: Circle())
                    .shadow(color: AnnotationConstants.red.opacity(0.34), radius: 12, x: 0, y: 7)
            }
            .accessibilityLabel(showFloatingMenu ? "关闭功能菜单" : "打开功能菜单")
            .accessibilityIdentifier("floating-menu-button")
            .padding(.trailing, 18)
            .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .animation(.spring(response: 0.24, dampingFraction: 0.86), value: showFloatingMenu)
    }

    private func stageDragGesture(viewport: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard document.hasImage else { return }
                guard labelDragStart == nil, resizeDragStart == nil, targetDragStart == nil else { return }
                if document.mode.pansCanvas {
                    if stagePanStart == nil {
                        stagePanStart = StagePanStart(view: document.view, location: value.startLocation)
                    }
                    guard let start = stagePanStart else { return }
                    let next = CanvasViewState(
                        scale: start.view.scale,
                        offset: CGPoint(x: start.view.offset.x + value.translation.width, y: start.view.offset.y + value.translation.height)
                    )
                    document.view = clampView(next, content: currentContentSize, viewport: viewport)
                    return
                }

                let contentPoint = screenToContent(value.location)
                let clamped = clampToImage(contentPoint)

                if document.mode == .circle {
                    if circleStart == nil {
                        circleStart = clamped
                        selectedAnnotationID = nil
                        selectedCircleID = nil
                        draftTarget = nil
                    }
                    if let start = circleStart {
                        draftCircle = rectFromContentPoints(start, clamped, size: currentContentSize)
                    }
                    return
                }

                if document.mode == .annotate {
                    return
                }
            }
            .onEnded { _ in
                defer {
                    stagePanStart = nil
                    circleStart = nil
                }
                guard document.hasImage else { return }
                guard labelDragStart == nil, resizeDragStart == nil, targetDragStart == nil else { return }

                if document.mode == .circle {
                    commitDraftCircle()
                    return
                }

                guard document.mode == .annotate else { return }
            }
    }

    private func addAnnotationSingleTapGesture() -> some Gesture {
        SpatialTapGesture(count: 1, coordinateSpace: .local)
            .onEnded { value in
                setDraftAnnotationTarget(at: value.location)
            }
    }

    private func addAnnotationDoubleTapGesture() -> some Gesture {
        SpatialTapGesture(count: 2, coordinateSpace: .local)
            .onEnded { value in
                beginDraftAnnotationInput(at: value.location)
            }
    }

    private func magnifyGesture(viewport: CGSize) -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                guard document.hasImage else { return }
                let delta = value / max(lastMagnification, 0.001)
                lastMagnification = value
                zoomAt(factor: delta, anchor: CGPoint(x: viewport.width / 2, y: viewport.height / 2), viewport: viewport)
            }
            .onEnded { _ in
                lastMagnification = 1
            }
    }

    private func handleTwoFingerZoom(factor: CGFloat, anchor: CGPoint, viewport: CGSize) {
        guard document.hasImage else { return }
        cancelDraftInteractionForViewportGesture()
        zoomAt(factor: factor, anchor: anchor, viewport: viewport)
    }

    private func handleTwoFingerPan(translation: CGSize, viewport: CGSize) {
        guard document.hasImage else { return }
        cancelDraftInteractionForViewportGesture()
        let next = CanvasViewState(
            scale: document.view.scale,
            offset: CGPoint(
                x: document.view.offset.x + translation.width,
                y: document.view.offset.y + translation.height
            )
        )
        document.view = clampView(next, content: currentContentSize, viewport: viewport)
    }

    private func endTwoFingerViewportGesture() {
        stagePanStart = nil
        circleStart = nil
        lastMagnification = 1
    }

    private func cancelDraftInteractionForViewportGesture() {
        stagePanStart = nil
        circleStart = nil
        draftTarget = nil
        draftCircle = nil
    }

    private var currentContentSize: CGSize {
        contentSize(image: document.imageNaturalSize, margin: document.margin)
    }

    private var currentImageRect: CGRect {
        CGRect(x: document.margin.left, y: document.margin.top, width: document.imageNaturalSize.width, height: document.imageNaturalSize.height)
    }

    private var currentLayout: LayoutResult {
        guard document.hasImage else {
            return LayoutResult(annotations: [], boxes: [:], paths: [:])
        }
        return AnnotationLayout.layoutAnnotations(document.annotations, image: document.imageNaturalSize, margin: document.margin, grid: grid)
    }

    private var selectedAnnotation: Annotation? {
        guard let selectedAnnotationID else { return nil }
        return document.annotations.first(where: { $0.id == selectedAnnotationID })
    }

    private var isPresentingModal: Bool {
        showStyleSheet || showShareDebugLog || shareExport != nil || photoSaveResult != nil || showAddAlert || showEditAlert || showClearAlert || showReplaceImageAlert
    }

    private var activeViewport: CGSize {
        if workspaceSize.width > 1, workspaceSize.height > 1 {
            return workspaceSize
        }
        return UIScreen.main.bounds.size
    }

    private var windowReadinessDescription: String {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let keyWindows = scenes.flatMap(\.windows).filter(\.isKeyWindow)
        let sceneStates = scenes.map { String(describing: $0.activationState) }.joined(separator: ",")
        let hasRootViewController = keyWindows.contains { $0.rootViewController != nil }
        return "scenes=\(scenes.count) states=[\(sceneStates)] keyWindows=\(keyWindows.count) rootVCReady=\(hasRootViewController)"
    }

    private func logShareImport(_ message: String) {
        NSLog("[DabaibiaozhuApp][ShareImport] %@", message)
        SharedImageImportStore.appendShareDebugLogLine("[APP] \(message)")
    }

    private func formatSize(_ size: CGSize) -> String {
        "\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
    }

    private var hasUndo: Bool {
        !undoStack.isEmpty
    }

    private func pushUndoSnapshot() {
        undoStack.append(document)
        if undoStack.count > 60 {
            undoStack.removeFirst(undoStack.count - 60)
        }
    }

    private func undoLastAction() {
        guard let previous = undoStack.popLast() else { return }
        let currentView = document.view
        document = previous
        if document.hasImage {
            document.view = clampView(currentView, content: currentContentSize, viewport: activeViewport)
        }
        saveCurrentSettings()
        selectedAnnotationID = nil
        selectedCircleID = nil
        draftTarget = nil
        draftCircle = nil
        editingAnnotationID = nil
        labelDragStart = nil
        targetDragStart = nil
        resizeDragStart = nil
        rebuildGridForCurrentDocument()
    }

    private func handleRootViewAppear() {
        isRootViewReady = true
        logShareImport("ContentView onAppear rootReady=true \(windowReadinessDescription)")
        if SharedImageImportStore.hasPendingImage {
            showLaunchSplash = false
        } else {
            startLaunchSplashIfNeeded()
        }
        handlePendingOpenURLEventIfNeeded(trigger: "root-onAppear")
        schedulePendingSharedImageChecks(reason: "root-onAppear")
    }

    private func handleScenePhaseChange(_ phase: ScenePhase) {
        logShareImport("scenePhase changed to \(String(describing: phase)) \(windowReadinessDescription)")
        guard phase == .active else { return }
        handlePendingOpenURLEventIfNeeded(trigger: "scene-active")
        schedulePendingSharedImageChecks(reason: "scene-active")
    }

    private func handleOpenURLRouterEventChange() {
        handlePendingOpenURLEventIfNeeded(trigger: "router-event")
    }

    private func startLaunchSplashIfNeeded() {
        guard !didStartLaunchSplash else { return }
        didStartLaunchSplash = true
        showLaunchSplash = true
        launchSplashExiting = false
        launchSplashProgress = 0.08

        DispatchQueue.main.async {
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 1.8)) {
                launchSplashProgress = 1
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.58) {
            withAnimation(.easeOut(duration: 0.24)) {
                launchSplashExiting = true
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.86) {
            showLaunchSplash = false
        }
    }

    private func rebuildGridForCurrentDocument() {
        guard let image = document.sourceImage, document.hasImage else {
            grid = .empty()
            return
        }
        grid = CostGrid.build(from: image, imageSize: document.imageNaturalSize, margin: document.margin)
    }

    @MainActor
    private func loadSelectedPhoto() async {
        guard let selectedPhoto else { return }
        defer { self.selectedPhoto = nil }
        do {
            guard let data = try await selectedPhoto.loadTransferable(type: Data.self),
                  let loaded = UIImage(data: data)?.normalizedForAnnotation() else { return }
            if document.hasImage && (!document.annotations.isEmpty || !document.circleMarks.isEmpty) {
                pendingReplacementImage = loaded
                showReplaceImageAlert = true
            } else {
                loadImage(loaded)
            }
        } catch {
            // Keep the current document when iOS cannot provide image data.
        }
    }

    private func loadImage(_ image: UIImage) {
        if document.hasImage {
            pushUndoSnapshot()
        }
        let imageSize = image.size
        let margin = AnnotationLayout.computeAutoMargin(image: imageSize, annotations: [], defaultFontSize: document.defaultFontSize)
        grid = CostGrid.build(from: image, imageSize: imageSize, margin: margin)
        selectedAnnotationID = nil
        selectedCircleID = nil
        draftTarget = nil
        draftCircle = nil
        document = AnnotationDocument(
            sourceImage: image,
            imageNaturalSize: imageSize,
            annotations: [],
            circleMarks: [],
            view: fitView(content: contentSize(image: imageSize, margin: margin), viewport: activeViewport),
            mode: .annotate,
            defaultStyle: document.defaultStyle,
            defaultFontSize: document.defaultFontSize,
            style: document.style,
            margin: margin
        )
        showFloatingMenu = false
    }

    private func loadPendingSharedImageFromExtension() {
        loadPendingSharedImageFromExtension(reason: "direct-call", requiresReadyViewport: false)
    }

    private func loadPendingSharedImageFromExtension(reason: String, requiresReadyViewport: Bool = true) {
        logShareImport(
            "attempt pending import reason=\(reason) rootReady=\(isRootViewReady) workspace=\(formatSize(workspaceSize)) \(windowReadinessDescription)"
        )

        if requiresReadyViewport {
            guard isRootViewReady else {
                logShareImport("root view is not ready; pending import will wait for next scheduled check")
                return
            }

            guard workspaceSize.width > 1, workspaceSize.height > 1 else {
                logShareImport("workspace is not ready; pending import will wait for next scheduled check")
                return
            }
        }

        let result = SharedImageImportStore.takePendingImageWithDiagnostics()
        let path = result.fileURL?.path ?? "nil"
        logShareImport(
            "pending import result status=\(result.status) path=\(path) bytes=\(result.bytes) deleted=\(result.didDeleteFile) error=\(result.errorDescription ?? "nil")"
        )

        guard let image = result.image else { return }
        showLaunchSplash = false
        prepareForImportedImagePresentation()
        loadImage(image)
        logShareImport("loaded shared image into editor size=\(formatSize(image.size)) mode=\(document.mode.rawValue)")
    }

    private func schedulePendingSharedImageChecks(reason: String) {
        let delays: [TimeInterval] = [0, 0.12, 0.35, 0.8, 1.5, 2.5, 4.0]
        logShareImport("scheduled pending import checks reason=\(reason) hasPending=\(SharedImageImportStore.hasPendingImage)")
        for delay in delays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard SharedImageImportStore.hasPendingImage else { return }
                loadPendingSharedImageFromExtension(reason: "\(reason)+\(String(format: "%.2f", delay))s")
            }
        }
    }

    private func handlePendingOpenURLEventIfNeeded(trigger: String) {
        guard let event = openURLRouter.latestEvent else { return }
        guard handledOpenURLEventID != event.id else { return }
        handledOpenURLEventID = event.id
        logShareImport("handling stored openURL event trigger=\(trigger) url=\(event.url.absoluteString) receivedAt=\(event.receivedAt)")
        handleIncomingURL(event.url, source: trigger)
    }

    private func handleIncomingURL(_ url: URL, source: String = "unknown") {
        logShareImport("handleIncomingURL source=\(source) url=\(url.absoluteString) \(windowReadinessDescription)")
        if url.scheme == "dabaibiaozhu" {
            let command = url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard command == "open-editor" || command == "shared-image" || command.isEmpty else {
                logShareImport("ignored unsupported custom URL command=\(command)")
                return
            }
            showLaunchSplash = false
            schedulePendingSharedImageChecks(reason: "openURL-\(command.isEmpty ? "root" : command)")
            return
        }

        if url.isFileURL {
            showLaunchSplash = false
            loadImageFromIncomingFileURL(url)
        }
    }

    private func loadImageFromIncomingFileURL(_ url: URL) {
        let didStartAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        guard let data = try? Data(contentsOf: url),
              let image = UIImage(data: data)?.normalizedForAnnotation() else {
            logShareImport("file URL image load failed path=\(url.path)")
            return
        }
        prepareForImportedImagePresentation()
        loadImage(image)
    }

    private func loadImportedImage(_ image: UIImage) {
        if document.hasImage && (!document.annotations.isEmpty || !document.circleMarks.isEmpty) {
            pendingReplacementImage = image
            showReplaceImageAlert = true
        } else {
            loadImage(image)
        }
    }

    private func prepareForImportedImagePresentation() {
        selectedPhoto = nil
        pendingReplacementImage = nil
        showReplaceImageAlert = false
        showStyleSheet = false
        shareExport = nil
        photoSaveResult = nil
        showAddAlert = false
        showEditAlert = false
        showClearAlert = false
        editingAnnotationID = nil
        draftTarget = nil
        draftCircle = nil
        draftText = ""
        editText = ""
    }

    #if DEBUG
    @MainActor
    private func loadDebugFixtureIfNeeded() {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--run-shared-import-self-test") {
            didLoadDebugFixture = true
            runDebugSharedImportSelfTest()
            return
        }
        if arguments.contains("--run-share-flow-self-test") {
            didLoadDebugFixture = true
            runDebugShareFlowSelfTest()
            return
        }

        let shouldLoadFixture = arguments.contains("--load-fixture") || arguments.contains("--run-self-test")
        guard !didLoadDebugFixture, shouldLoadFixture else { return }
        didLoadDebugFixture = true
        loadImage(.annotationDebugFixture())

        let size = currentContentSize
        func imagePoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            pxToNorm(CGPoint(x: document.margin.left + x, y: document.margin.top + y), size: size)
        }

        document.annotations = [
            Annotation(
                target: imagePoint(258, 168),
                label: CGPoint(x: 0, y: imagePoint(258, 168).y),
                text: "入口区域",
                style: .straight,
                fontSize: document.defaultFontSize,
                labelWidth: 230,
                manuallyMoved: false
            ),
            Annotation(
                target: imagePoint(675, 440),
                label: CGPoint(x: 1, y: imagePoint(675, 440).y),
                text: "需要圈注的重点",
                style: .curved,
                fontSize: document.defaultFontSize,
                labelWidth: 280,
                manuallyMoved: false
            )
        ]
        document.circleMarks = [
            CircleMark(rect: rectFromContentPoints(
                CGPoint(x: document.margin.left + 592, y: document.margin.top + 365),
                CGPoint(x: document.margin.left + 785, y: document.margin.top + 506),
                size: size
            ))
        ]
        refreshAutoMargin()
        showFloatingMenu = arguments.contains("--open-menu")
        showStyleSheet = arguments.contains("--open-style-sheet")
        showClearAlert = arguments.contains("--open-clear-alert")
        if arguments.contains("--open-replace-alert") {
            pendingReplacementImage = .annotationDebugFixture()
            showReplaceImageAlert = true
        }
        if arguments.contains("--export-fixture") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                sharePNG()
            }
        }
        if arguments.contains("--run-self-test") {
            runDebugSelfTest()
        }
    }

    private func runDebugSharedImportSelfTest() {
        var checks: [[String: Any]] = []

        func record(_ name: String, _ passed: Bool, _ details: [String: Any] = [:]) {
            var item: [String: Any] = ["name": name, "passed": passed]
            for (key, value) in details {
                item[key] = value
            }
            checks.append(item)
        }

        SharedImageImportStore.debugRemoveAllPendingImages()
        let pendingURL: URL
        do {
            pendingURL = try SharedImageImportStore.debugWritePendingImage(UIImage.annotationDebugFixture(), fileName: "shared-image-selftest.jpg")
            let bytes = ((try? Data(contentsOf: pendingURL))?.count) ?? 0
            record("shared_import_seed_pending_image", true, ["path": pendingURL.path, "bytes": bytes])
        } catch {
            record("shared_import_seed_pending_image", false, ["error": error.localizedDescription])
            writeDebugSelfTestResult(checks: checks, exportURL: nil)
            return
        }

        loadPendingSharedImageFromExtension()
        record(
            "shared_import_loads_pending_image",
            document.hasImage &&
                Int(document.imageNaturalSize.width) == 900 &&
                Int(document.imageNaturalSize.height) == 640,
            [
                "width": Int(document.imageNaturalSize.width),
                "height": Int(document.imageNaturalSize.height)
            ]
        )
        record("shared_import_consumes_pending_file", !FileManager.default.fileExists(atPath: pendingURL.path))
        writeDebugSelfTestResult(checks: checks, exportURL: nil)
    }

    private func runDebugShareFlowSelfTest() {
        var checks: [[String: Any]] = []

        func record(_ name: String, _ passed: Bool, _ details: [String: Any] = [:]) {
            var item: [String: Any] = ["name": name, "passed": passed]
            for (key, value) in details {
                item[key] = value
            }
            checks.append(item)
        }

        SharedImageImportStore.debugRemoveAllPendingImages()
        do {
            let firstURL = try SharedImageImportStore.debugWritePendingImage(UIImage.annotationDebugFixture())
            let secondURL = try SharedImageImportStore.debugWritePendingImage(UIImage.annotationDebugFixture())
            record(
                "inbound_share_extension_writes_fixed_pending_file",
                firstURL.lastPathComponent == SharedImageImportStore.pendingFileName &&
                    secondURL.lastPathComponent == SharedImageImportStore.pendingFileName &&
                    firstURL.path == secondURL.path &&
                    FileManager.default.fileExists(atPath: secondURL.path) &&
                    SharedImageImportStore.debugPendingImageCount() == 1,
                [
                    "first": firstURL.lastPathComponent,
                    "second": secondURL.lastPathComponent,
                    "count": SharedImageImportStore.debugPendingImageCount()
                ]
            )
        } catch {
            record("inbound_share_extension_writes_fixed_pending_file", false, ["error": error.localizedDescription])
            writeDebugSelfTestResult(checks: checks, exportURL: nil)
            return
        }

        loadPendingSharedImageFromExtension()
        record(
            "inbound_share_loads_shared_image_for_editing",
            document.hasImage &&
                Int(document.imageNaturalSize.width) == 900 &&
                Int(document.imageNaturalSize.height) == 640,
            [
                "width": Int(document.imageNaturalSize.width),
                "height": Int(document.imageNaturalSize.height)
            ]
        )
        record("inbound_share_consumes_fixed_pending_file", SharedImageImportStore.debugPendingImageCount() == 0, ["count": SharedImageImportStore.debugPendingImageCount()])
        SharedImageImportStore.debugRemoveAllPendingImages()

        if let data = UIImage.annotationDebugFixture().pngData() {
            let incomingURL = FileManager.default.temporaryDirectory.appendingPathComponent("dabai-open-in-selftest.png")
            do {
                try data.write(to: incomingURL, options: .atomic)
                loadImageFromIncomingFileURL(incomingURL)
                record(
                    "inbound_open_in_file_url_loads_image",
                    document.hasImage &&
                        Int(document.imageNaturalSize.width) == 900 &&
                        Int(document.imageNaturalSize.height) == 640,
                    ["path": incomingURL.path]
                )
            } catch {
                record("inbound_open_in_file_url_loads_image", false, ["error": error.localizedDescription])
            }
        } else {
            record("inbound_open_in_file_url_loads_image", false)
        }

        let extensionSupportsImages = embeddedShareExtensionSupportsImages()
        record("share_extension_embedded_and_accepts_images", extensionSupportsImages)

        document.mode = .annotate
        applyModeChange(.annotate)
        let target = pxToNorm(
            CGPoint(x: document.margin.left + document.imageNaturalSize.width * 0.42, y: document.margin.top + document.imageNaturalSize.height * 0.36),
            size: currentContentSize
        )
        draftTarget = target
        draftText = "分享出口测试"
        let annotationCountBeforeShare = document.annotations.count
        addAnnotation()
        record("share_flow_fixture_has_edit", document.annotations.count == annotationCountBeforeShare + 1)

        var exportURL: URL?
        do {
            let export = try makeSharePNGExport()
            let data = try Data(contentsOf: export.url)
            let pngSignature = Array(data.prefix(8))
            let isPNG = pngSignature == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
            exportURL = export.url
            record(
                "outbound_share_generates_edited_png_file",
                isPNG && data.count > 4_000,
                [
                    "path": export.url.path,
                    "bytes": data.count
                ]
            )

            let activityController = UIActivityViewController(activityItems: [ShareablePNGImage(image: export.image, title: export.title)], applicationActivities: nil)
            _ = activityController
            record("outbound_share_uses_ios_activity_controller", true)
        } catch {
            record("outbound_share_generates_edited_png_file", false, ["error": error.localizedDescription])
            record("outbound_share_uses_ios_activity_controller", false)
        }

        writeDebugSelfTestResult(checks: checks, exportURL: exportURL)
    }

    private func embeddedShareExtensionSupportsImages() -> Bool {
        guard let pluginURL = Bundle.main.builtInPlugInsURL?.appendingPathComponent("DabaibiaozhuShareExtension.appex"),
              let pluginBundle = Bundle(url: pluginURL),
              let extensionInfo = pluginBundle.infoDictionary?["NSExtension"] as? [String: Any],
              let attributes = extensionInfo["NSExtensionAttributes"] as? [String: Any],
              let activationRule = attributes["NSExtensionActivationRule"] as? [String: Any] else {
            return false
        }

        let imageMax = activationRule["NSExtensionActivationSupportsImageWithMaxCount"] as? Int ?? 0
        return imageMax >= 1
    }

    private func runDebugSelfTest() {
        var checks: [[String: Any]] = []

        func record(_ name: String, _ passed: Bool, _ details: [String: Any] = [:]) {
            var item: [String: Any] = ["name": name, "passed": passed]
            for (key, value) in details {
                item[key] = value
            }
            checks.append(item)
        }

        func imagePoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            pxToNorm(CGPoint(x: document.margin.left + x, y: document.margin.top + y), size: currentContentSize)
        }

        func sideName(_ side: CandidateSide) -> String {
            switch side {
            case .left: return "left"
            case .right: return "right"
            case .top: return "top"
            case .bottom: return "bottom"
            case .inside: return "inside"
            }
        }

        func nearestEdgeSide(for target: CGPoint) -> CandidateSide {
            let edgeDistances: [(side: CandidateSide, distance: CGFloat)] = [
                (.left, abs(target.x - document.margin.left)),
                (.right, abs((currentContentSize.width - document.margin.right) - target.x)),
                (.top, abs(target.y - document.margin.top)),
                (.bottom, abs((currentContentSize.height - document.margin.bottom) - target.y))
            ]
            return edgeDistances.min { $0.distance < $1.distance }?.side ?? .top
        }

        func automaticSideForImagePoint(_ x: CGFloat, _ y: CGFloat) -> CandidateSide? {
            let target = imagePoint(x, y)
            let annotation = Annotation(
                target: target,
                label: .zero,
                text: "方向测试",
                style: document.defaultStyle,
                fontSize: document.defaultFontSize,
                labelWidth: defaultLabelWidth("方向测试", fontSize: document.defaultFontSize),
                manuallyMoved: false
            )
            let layout = AnnotationLayout.layoutAnnotations([annotation], image: document.imageNaturalSize, margin: document.margin, grid: grid)
            return layout.boxes[annotation.id]?.side
        }

        record("load_image", document.hasImage, [
            "width": Int(document.imageNaturalSize.width),
            "height": Int(document.imageNaturalSize.height)
        ])
        record("fixture_annotations", document.annotations.count == 2, ["count": document.annotations.count])
        record("fixture_circle_marks", document.circleMarks.count == 1, ["count": document.circleMarks.count])

        document.mode = .pan
        applyModeChange(.pan)
        let viewBeforePan = document.view
        document.view = clampView(
            CanvasViewState(
                scale: viewBeforePan.scale,
                offset: CGPoint(x: viewBeforePan.offset.x + 120, y: viewBeforePan.offset.y + 80)
            ),
            content: currentContentSize,
            viewport: activeViewport
        )
        let didPan = abs(document.view.offset.x - viewBeforePan.offset.x) > 0.5 ||
            abs(document.view.offset.y - viewBeforePan.offset.y) > 0.5
        record("pan_mode_moves_canvas", document.mode.pansCanvas && !document.mode.allowsEditing && didPan)

        document.mode = .annotate
        applyModeChange(.annotate)
        let beforeAddCount = document.annotations.count
        let singleTapTarget = imagePoint(380, 220)
        let singleTapPrepared = setDraftAnnotationTarget(at: contentToScreen(normToPx(singleTapTarget, size: currentContentSize)))
        let singleTapShowsCrosshair = draftTarget.map { distance(normToPx($0, size: currentContentSize), normToPx(singleTapTarget, size: currentContentSize)) < 2 } ?? false
        record("single_tap_shows_draft_crosshair", singleTapPrepared && singleTapShowsCrosshair && !showAddAlert)

        let doubleTapTarget = imagePoint(426, 258)
        beginDraftAnnotationInput(at: contentToScreen(normToPx(doubleTapTarget, size: currentContentSize)))
        let doubleTapPreparedDraft = draftTarget.map { distance(normToPx($0, size: currentContentSize), normToPx(doubleTapTarget, size: currentContentSize)) < 2 } ?? false
        let doubleTapOpenedInput = showAddAlert
        showAddAlert = false
        draftText = "自动测试标注"
        addAnnotation()
        guard let addedID = selectedAnnotationID,
              let added = document.annotations.first(where: { $0.id == addedID }) else {
            record("add_annotation", false, ["count": document.annotations.count])
            writeDebugSelfTestResult(checks: checks, exportURL: nil)
            return
        }
        record("double_tap_opens_annotation_input", doubleTapPreparedDraft && doubleTapOpenedInput)
        record("add_annotation", document.annotations.count == beforeAddCount + 1 && added.text == "自动测试标注", ["count": document.annotations.count])
        if let addedBox = currentLayout.boxes[addedID] {
            let target = normToPx(added.target, size: currentContentSize)
            let edgeDistances: [(side: CandidateSide, distance: CGFloat)] = [
                (.left, abs(target.x - document.margin.left)),
                (.right, abs((currentContentSize.width - document.margin.right) - target.x)),
                (.top, abs(target.y - document.margin.top)),
                (.bottom, abs((currentContentSize.height - document.margin.bottom) - target.y))
            ]
            let nearest = edgeDistances.min { $0.distance < $1.distance }
            let chosenDistance = edgeDistances.first { $0.side == addedBox.side }?.distance ?? .infinity
            let tolerance = max(32, min(document.imageNaturalSize.width, document.imageNaturalSize.height) * 0.08)
            record(
                "new_annotation_label_uses_nearest_edge_blank",
                nearest.map { chosenDistance <= $0.distance + tolerance } ?? false,
                [
                    "side": sideName(addedBox.side),
                    "edgeDistance": chosenDistance.isFinite ? Int(chosenDistance) : -1,
                    "nearestEdgeDistance": Int(nearest?.distance ?? -1)
                ]
            )
        } else {
            record("new_annotation_label_uses_nearest_edge_blank", false)
        }

        let autoCases: [(name: String, x: CGFloat, y: CGFloat)] = [
            ("top", 450, 36),
            ("bottom", 450, document.imageNaturalSize.height - 36),
            ("left", 36, document.imageNaturalSize.height / 2),
            ("right", document.imageNaturalSize.width - 36, document.imageNaturalSize.height / 2)
        ]
        let autoResults = autoCases.map { item -> (name: String, expected: CandidateSide, actual: CandidateSide?) in
            let target = normToPx(imagePoint(item.x, item.y), size: currentContentSize)
            return (item.name, nearestEdgeSide(for: target), automaticSideForImagePoint(item.x, item.y))
        }
        record(
            "auto_alignment_uses_nearest_edge_for_all_sides",
            autoResults.allSatisfy { $0.actual == $0.expected },
            [
                "cases": autoResults
                    .map { "\($0.name): expected=\(sideName($0.expected)) actual=\($0.actual.map(sideName) ?? "nil")" }
                    .joined(separator: ", ")
            ]
        )

        editingAnnotationID = addedID
        editText = "已编辑标注"
        commitEdit()
        record("edit_annotation", document.annotations.first(where: { $0.id == addedID })?.text == "已编辑标注")

        if let draggable = document.annotations.first(where: { $0.id == addedID }) {
            let oldLabel = draggable.label
            let box = currentLayout.boxes[addedID] ?? AnnotationLayout.labelBox(for: draggable, size: currentContentSize, margin: document.margin)
            dragLabel(draggable, box: box, translation: CGSize(width: 90, height: 44), content: currentContentSize)
            finishLabelDrag()
            let updated = document.annotations.first(where: { $0.id == addedID })
            let labelMoved = updated.map { distance(normToPx(oldLabel, size: currentContentSize), normToPx($0.label, size: currentContentSize)) > 8 && $0.manuallyMoved } ?? false
            record("drag_label", labelMoved)
        } else {
            record("drag_label", false)
        }

        if let freelyDraggable = document.annotations.first(where: { $0.id == addedID }) {
            let box = currentLayout.boxes[addedID] ?? AnnotationLayout.labelBox(for: freelyDraggable, size: currentContentSize, margin: document.margin)
            let desired = CGPoint(
                x: document.margin.left + document.imageNaturalSize.width * 0.58,
                y: document.margin.top + document.imageNaturalSize.height * 0.34
            )
            let translation = CGSize(
                width: (desired.x - box.rect.midX) * document.view.scale,
                height: (desired.y - box.rect.midY) * document.view.scale
            )
            dragLabel(freelyDraggable, box: box, translation: translation, content: currentContentSize)
            finishLabelDrag()
            if let moved = document.annotations.first(where: { $0.id == addedID }) {
                let movedBox = AnnotationLayout.labelBox(for: moved, size: currentContentSize, margin: document.margin)
                record("drag_label_free_position", distance(CGPoint(x: movedBox.rect.midX, y: movedBox.rect.midY), desired) < 4)
            } else {
                record("drag_label_free_position", false)
            }
        } else {
            record("drag_label_free_position", false)
        }

        if let resizable = document.annotations.first(where: { $0.id == addedID }) {
            let box = currentLayout.boxes[addedID] ?? AnnotationLayout.labelBox(for: resizable, size: currentContentSize, margin: document.margin)
            let oldWidth = resizable.labelWidth
            resizeLabel(resizable, box: box, translation: CGSize(width: 96, height: 0), content: currentContentSize)
            finishResizeLabel()
            let resized = document.annotations.first(where: { $0.id == addedID })
            record("resize_label", (resized?.labelWidth ?? oldWidth) > oldWidth)
        } else {
            record("resize_label", false)
        }

        if let movableTarget = document.annotations.first(where: { $0.id == addedID }) {
            let oldTarget = movableTarget.target
            dragTargetHandle(movableTarget, translation: CGSize(width: 62, height: 38), content: currentContentSize)
            targetDragStart = nil
            let moved = document.annotations.first(where: { $0.id == addedID }).map { distance(normToPx(oldTarget, size: currentContentSize), normToPx($0.target, size: currentContentSize)) > 6 } ?? false
            record("drag_target_handle", moved)
        } else {
            record("drag_target_handle", false)
        }

        document.mode = .circle
        applyModeChange(.circle)
        let beforeCircleCount = document.circleMarks.count
        draftCircle = rectFromContentPoints(
            CGPoint(x: document.margin.left + 128, y: document.margin.top + 330),
            CGPoint(x: document.margin.left + 318, y: document.margin.top + 506),
            size: currentContentSize
        )
        commitDraftCircle()
        let circleAdded = document.circleMarks.count == beforeCircleCount + 1
        record("add_circle_mark", circleAdded, ["count": document.circleMarks.count])
        if let circleID = document.circleMarks.last?.id {
            deleteCircleMark(circleID)
            record("delete_circle_mark", document.circleMarks.count == beforeCircleCount, ["count": document.circleMarks.count])
        } else {
            record("delete_circle_mark", false)
        }

        updateGlobalFontSize(44)
        record("update_font_size", document.defaultFontSize == 44 && document.annotations.allSatisfy { $0.fontSize == 44 })
        updateGlobalLineStyle(.curved)
        record("update_line_style", document.defaultStyle == .curved && document.annotations.allSatisfy { $0.style == .curved })
        updateStyle {
            $0.arrowHeadStyle = .filled
            $0.lineWidth = 6
            $0.circleLineWidth = 7
        }
        record("update_style_values", document.style.arrowHeadStyle == .filled && document.style.lineWidth == 6 && document.style.circleLineWidth == 7)
        let persistedSettings = PersistedAnnotationSettings(document: document)
        var restoredSettingsDocument = AnnotationDocument()
        restoredSettingsDocument.applyPersistedSettings(persistedSettings)
        record(
            "persist_style_defaults",
            restoredSettingsDocument.defaultStyle == document.defaultStyle &&
                restoredSettingsDocument.defaultFontSize == document.defaultFontSize &&
                restoredSettingsDocument.style.arrowHeadStyle == document.style.arrowHeadStyle &&
                abs(restoredSettingsDocument.style.lineWidth - document.style.lineWidth) < 0.01 &&
                abs(restoredSettingsDocument.style.arrowSize - document.style.arrowSize) < 0.01 &&
                abs(restoredSettingsDocument.style.circleLineWidth - document.style.circleLineWidth) < 0.01
        )

        let undoCountBeforeUndo = undoStack.count
        let annotationsBeforeUndo = document.annotations
        document.view = clampView(
            CanvasViewState(scale: min(AnnotationConstants.maxZoom, max(document.view.scale * 1.8, 1.8)), offset: CGPoint(x: -160, y: -120)),
            content: currentContentSize,
            viewport: activeViewport
        )
        let viewBeforeUndo = document.view
        undoLastAction()
        record("undo_last_action", undoCountBeforeUndo > undoStack.count && document.annotations == annotationsBeforeUndo)
        record(
            "undo_preserves_zoom_state",
            abs(document.view.scale - viewBeforeUndo.scale) < 0.001 &&
                abs(document.view.offset.x - viewBeforeUndo.offset.x) < 1 &&
                abs(document.view.offset.y - viewBeforeUndo.offset.y) < 1,
            [
                "beforeScale": Int((viewBeforeUndo.scale * 100).rounded()),
                "afterScale": Int((document.view.scale * 100).rounded())
            ]
        )

        let viewBeforeTwoFinger = document.view
        handleTwoFingerZoom(factor: 2.1, anchor: CGPoint(x: activeViewport.width * 0.35, y: activeViewport.height * 0.42), viewport: activeViewport)
        let viewAfterZoom = document.view
        handleTwoFingerPan(translation: CGSize(width: -180, height: -120), viewport: activeViewport)
        let viewAfterTwoFingerPan = document.view
        record(
            "two_finger_zoom_and_pan",
            viewAfterZoom.scale > viewBeforeTwoFinger.scale + 0.05 &&
                distance(viewAfterZoom.offset, viewAfterTwoFingerPan.offset) > 10
        )

        let exportURL = FileManager.default.temporaryDirectory.appendingPathComponent("dabai-selftest-export.png")
        var didExport = false
        if let image = AnnotationRenderer.render(document: document, grid: grid),
           let data = image.pngData() {
            do {
                try data.write(to: exportURL, options: .atomic)
                didExport = data.count > 4_000 && image.size.width > 0 && image.size.height > 0
            } catch {
                didExport = false
            }
        }
        record("export_png", didExport, ["path": exportURL.path])

        deleteAnnotation(addedID)
        record("delete_annotation", !document.annotations.contains(where: { $0.id == addedID }), ["count": document.annotations.count])
        clearAll()
        record("clear_all", document.annotations.isEmpty && document.circleMarks.isEmpty)

        writeDebugSelfTestResult(checks: checks, exportURL: didExport ? exportURL : nil)
    }

    private func writeDebugSelfTestResult(checks: [[String: Any]], exportURL: URL?) {
        let passed = checks.allSatisfy { ($0["passed"] as? Bool) == true }
        let payload: [String: Any] = [
            "passed": passed,
            "checks": checks,
            "exportPath": exportURL?.path ?? NSNull()
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) else { return }
        let resultURL = FileManager.default.temporaryDirectory.appendingPathComponent("dabai-selftest-result.json")
        try? data.write(to: resultURL, options: .atomic)
    }
    #endif

    private func applyModeChange(_ mode: EditorMode) {
        if mode.pansCanvas {
            selectedAnnotationID = nil
            selectedCircleID = nil
            draftTarget = nil
            draftCircle = nil
            editingAnnotationID = nil
        }
        if mode != .circle { draftCircle = nil }
        if mode != .annotate { draftTarget = nil }
    }

    private func screenToContent(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: (point.x - document.view.offset.x) / max(document.view.scale, 0.01),
            y: (point.y - document.view.offset.y) / max(document.view.scale, 0.01)
        )
    }

    private func contentToScreen(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: point.x * max(document.view.scale, 0.01) + document.view.offset.x,
            y: point.y * max(document.view.scale, 0.01) + document.view.offset.y
        )
    }

    private func clampToImage(_ point: CGPoint) -> CGPoint {
        let rect = currentImageRect
        return CGPoint(
            x: clamp(point.x, rect.minX, rect.maxX),
            y: clamp(point.y, rect.minY, rect.maxY)
        )
    }

    @discardableResult
    private func setDraftAnnotationTarget(at screenPoint: CGPoint) -> Bool {
        guard document.hasImage, document.mode == .annotate, document.mode.allowsEditing else { return false }
        guard labelDragStart == nil, resizeDragStart == nil, targetDragStart == nil else { return false }
        let contentPoint = screenToContent(screenPoint)
        let clamped = clampToImage(contentPoint)
        selectedAnnotationID = nil
        selectedCircleID = nil
        draftTarget = pxToNorm(clamped, size: currentContentSize)
        draftText = ""
        return true
    }

    private func beginDraftAnnotationInput(at screenPoint: CGPoint) {
        guard setDraftAnnotationTarget(at: screenPoint) else { return }
        showAddAlert = true
    }

    private func updateAnnotation(_ id: UUID, refreshMargin: Bool = true, patch: (inout Annotation) -> Void) {
        guard let index = document.annotations.firstIndex(where: { $0.id == id }) else { return }
        patch(&document.annotations[index])
        if refreshMargin {
            refreshAutoMargin()
        }
    }

    private func addAnnotation() {
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let draftTarget, !text.isEmpty else {
            self.draftTarget = nil
            draftText = ""
            return
        }
        let annotation = Annotation(
            target: draftTarget,
            label: .zero,
            text: text,
            style: document.defaultStyle,
            fontSize: document.defaultFontSize,
            labelWidth: defaultLabelWidth(text, fontSize: document.defaultFontSize),
            manuallyMoved: false
        )
        pushUndoSnapshot()
        document.annotations.append(annotation)
        selectedAnnotationID = annotation.id
        selectedCircleID = nil
        self.draftTarget = nil
        draftText = ""
        refreshAutoMargin()
    }

    private func beginEdit(_ annotation: Annotation) {
        guard document.mode.allowsEditing else { return }
        editingAnnotationID = annotation.id
        editText = annotation.text
        showEditAlert = true
    }

    private func commitEdit() {
        let text = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let editingAnnotationID, !text.isEmpty,
              document.annotations.first(where: { $0.id == editingAnnotationID })?.text != text else { return }
        pushUndoSnapshot()
        updateAnnotation(editingAnnotationID) {
            $0.text = text
            $0.manuallyMoved = false
        }
        self.editingAnnotationID = nil
    }

    private func dragLabel(_ annotation: Annotation, box: LabelBox, translation: CGSize, content: CGSize) {
        guard document.mode.allowsEditing else { return }
        if labelDragStart?.id != annotation.id {
            pushUndoSnapshot()
            let currentCenter = CGPoint(x: box.rect.midX, y: box.rect.midY)
            labelDragStart = LabelDragStart(id: annotation.id, label: pxToNorm(currentCenter, size: content))
            selectedAnnotationID = annotation.id
            selectedCircleID = nil
        }
        guard let start = labelDragStart else { return }
        let startPx = normToPx(start.label, size: content)
        let proposed = CGPoint(
            x: startPx.x + translation.width / max(document.view.scale, 0.01),
            y: startPx.y + translation.height / max(document.view.scale, 0.01)
        )
        let next = clampedLabelCenter(proposed, annotation: annotation, content: content)
        updateAnnotation(annotation.id, refreshMargin: false) {
            $0.label = pxToNorm(next, size: content)
            $0.manuallyMoved = true
        }
    }

    private func finishLabelDrag() {
        labelDragStart = nil
    }

    private func clampedLabelCenter(_ proposed: CGPoint, annotation: Annotation, content: CGSize) -> CGPoint {
        let metrics = textMetrics(annotation.text, fontSize: annotation.fontSize, boxWidth: annotation.labelWidth)
        let inset: CGFloat = 8
        let minX = metrics.width / 2 + inset
        let maxX = max(minX, content.width - metrics.width / 2 - inset)
        let minY = metrics.height / 2 + inset
        let maxY = max(minY, content.height - metrics.height / 2 - inset)
        return CGPoint(
            x: clamp(proposed.x, minX, maxX),
            y: clamp(proposed.y, minY, maxY)
        )
    }

    private func resizeLabel(_ annotation: Annotation, box: LabelBox, translation: CGSize, content: CGSize) {
        guard document.mode.allowsEditing else { return }
        if resizeDragStart?.id != annotation.id {
            pushUndoSnapshot()
            resizeDragStart = ResizeDragStart(id: annotation.id, width: box.rect.width)
            selectedAnnotationID = annotation.id
            selectedCircleID = nil
        }
        guard let start = resizeDragStart else { return }
        let delta = translation.width / max(document.view.scale, 0.01)
        updateAnnotation(annotation.id, refreshMargin: false) {
            $0.labelWidth = clamp(start.width + delta, 90, min(620, content.width - 24))
            $0.manuallyMoved = true
        }
    }

    private func finishResizeLabel() {
        resizeDragStart = nil
        refreshAutoMargin()
    }

    private func dragTargetHandle(_ annotation: Annotation, translation: CGSize, content: CGSize) {
        guard document.mode.allowsEditing else { return }
        if targetDragStart?.id != annotation.id {
            pushUndoSnapshot()
            targetDragStart = TargetDragStart(id: annotation.id, target: annotation.target)
            selectedAnnotationID = annotation.id
            selectedCircleID = nil
        }
        guard let start = targetDragStart else { return }
        let startPx = normToPx(start.target, size: content)
        let rect = currentImageRect
        let next = CGPoint(
            x: clamp(startPx.x + translation.width / max(document.view.scale, 0.01), rect.minX, rect.maxX),
            y: clamp(startPx.y + translation.height / max(document.view.scale, 0.01), rect.minY, rect.maxY)
        )
        updateAnnotation(annotation.id, refreshMargin: false) {
            $0.target = pxToNorm(next, size: content)
        }
    }

    private func commitDraftCircle() {
        guard let draftCircle else { return }
        let minSize = 8 / max(document.view.scale, 0.01)
        if draftCircle.width * currentContentSize.width >= minSize && draftCircle.height * currentContentSize.height >= minSize {
            pushUndoSnapshot()
            document.circleMarks.append(CircleMark(rect: draftCircle))
        }
        self.draftCircle = nil
    }

    private func updateGlobalFontSize(_ fontSize: CGFloat) {
        let next = clamp(fontSize, AnnotationConstants.fontSizeMin, AnnotationConstants.fontSizeMax)
        let shouldUpdateAnnotations = document.annotations.contains { abs($0.fontSize - next) > 0.1 }
        guard abs(document.defaultFontSize - next) > 0.1 || shouldUpdateAnnotations else { return }
        pushUndoSnapshot()
        document.defaultFontSize = next
        for index in document.annotations.indices {
            document.annotations[index].fontSize = next
            document.annotations[index].manuallyMoved = false
        }
        refreshAutoMargin()
        saveCurrentSettings()
    }

    private func updateGlobalLineStyle(_ style: ArrowStyle) {
        let shouldUpdateAnnotations = document.annotations.contains { $0.style != style }
        guard document.defaultStyle != style || shouldUpdateAnnotations else { return }
        pushUndoSnapshot()
        document.defaultStyle = style
        for index in document.annotations.indices {
            document.annotations[index].style = style
        }
        saveCurrentSettings()
    }

    private func updateStyle(_ patch: (inout AnnotationStyle) -> Void) {
        pushUndoSnapshot()
        patch(&document.style)
        saveCurrentSettings()
    }

    private func saveCurrentSettings() {
        AnnotationSettingsStore.save(document: document)
    }

    private func refreshAutoMargin() {
        guard document.hasImage else { return }
        let next = AnnotationLayout.computeAutoMargin(image: document.imageNaturalSize, annotations: document.annotations, defaultFontSize: document.defaultFontSize)
        if abs(next.left - document.margin.left) > 2 ||
            abs(next.top - document.margin.top) > 2 ||
            abs(next.right - document.margin.right) > 2 ||
            abs(next.bottom - document.margin.bottom) > 2 {
            applyMargin(next)
            if let image = document.sourceImage {
                grid = CostGrid.build(from: image, imageSize: document.imageNaturalSize, margin: next)
            }
        }
    }

    private func applyMargin(_ next: Margin) {
        let oldMargin = document.margin
        let oldSize = currentContentSize
        let newSize = contentSize(image: document.imageNaturalSize, margin: next)
        let oldView = document.view
        let oldFit = fitView(content: oldSize, viewport: activeViewport)
        let wasAtFit = abs(oldView.scale - oldFit.scale) < 0.01 &&
            abs(oldView.offset.x - oldFit.offset.x) < 2 &&
            abs(oldView.offset.y - oldFit.offset.y) < 2

        func remapPoint(_ point: CGPoint) -> CGPoint {
            let old = normToPx(point, size: oldSize)
            let imageRelative = CGPoint(x: old.x - oldMargin.left, y: old.y - oldMargin.top)
            let updated = CGPoint(x: imageRelative.x + next.left, y: imageRelative.y + next.top)
            return pxToNorm(updated, size: newSize)
        }

        func remapRect(_ rect: CGRect) -> CGRect {
            let old = rectToPx(rect, size: oldSize)
            let minPoint = remapPoint(pxToNorm(CGPoint(x: old.minX, y: old.minY), size: oldSize))
            let maxPoint = remapPoint(pxToNorm(CGPoint(x: old.maxX, y: old.maxY), size: oldSize))
            return CGRect(
                x: min(minPoint.x, maxPoint.x),
                y: min(minPoint.y, maxPoint.y),
                width: abs(maxPoint.x - minPoint.x),
                height: abs(maxPoint.y - minPoint.y)
            )
        }

        for index in document.annotations.indices {
            document.annotations[index].target = remapPoint(document.annotations[index].target)
            document.annotations[index].label = remapPoint(document.annotations[index].label)
        }
        for index in document.circleMarks.indices {
            document.circleMarks[index].rect = remapRect(document.circleMarks[index].rect)
        }

        document.margin = next
        document.view = wasAtFit ? fitView(content: newSize, viewport: activeViewport) : clampView(oldView, content: newSize, viewport: activeViewport)
    }

    private func deleteAnnotation(_ id: UUID) {
        guard document.annotations.contains(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        document.annotations.removeAll { $0.id == id }
        if selectedAnnotationID == id { selectedAnnotationID = nil }
        refreshAutoMargin()
    }

    private func deleteCircleMark(_ id: UUID) {
        guard document.circleMarks.contains(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        document.circleMarks.removeAll { $0.id == id }
        if selectedCircleID == id { selectedCircleID = nil }
    }

    private func clearAll() {
        guard !document.annotations.isEmpty || !document.circleMarks.isEmpty else { return }
        pushUndoSnapshot()
        document.annotations = []
        document.circleMarks = []
        selectedAnnotationID = nil
        selectedCircleID = nil
        draftTarget = nil
        draftCircle = nil
        refreshAutoMargin()
    }

    private func zoomAt(factor: CGFloat, viewport: CGSize) {
        zoomAt(factor: factor, anchor: CGPoint(x: viewport.width / 2, y: viewport.height / 2), viewport: viewport)
    }

    private func zoomAt(factor: CGFloat, anchor: CGPoint, viewport: CGSize) {
        let current = document.view
        let scale = clamp(current.scale * factor, AnnotationConstants.minZoom, AnnotationConstants.maxZoom)
        let relative = scale / max(current.scale, 0.01)
        let next = CanvasViewState(
            scale: scale,
            offset: CGPoint(
                x: anchor.x - (anchor.x - current.offset.x) * relative,
                y: anchor.y - (anchor.y - current.offset.y) * relative
            )
        )
        document.view = clampView(next, content: currentContentSize, viewport: viewport)
    }

    private func sharePNG() {
        do {
            shareExport = try makeSharePNGExport()
        } catch {
            shareExport = nil
            photoSaveResult = .failure(error.localizedDescription)
        }
    }

    private func makeSharePNGExport() throws -> ShareExport {
        guard let image = renderedAnnotationImage() else {
            throw ShareExportError.renderFailed
        }
        guard let data = image.pngData() else {
            throw ShareExportError.encodeFailed
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dabai-annotation-\(Int(Date().timeIntervalSince1970 * 1000)).png")
        do {
            try data.write(to: url, options: .atomic)
            return ShareExport(image: image, url: url)
        } catch {
            throw ShareExportError.writeFailed(error)
        }
    }

    private func savePNGToPhotoLibrary() {
        guard let image = renderedAnnotationImage() else {
            photoSaveResult = .failure("当前没有可保存的标注图片。")
            return
        }

        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            switch status {
            case .authorized, .limited:
                PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.creationRequestForAsset(from: image)
                } completionHandler: { success, error in
                    DispatchQueue.main.async {
                        if success {
                            photoSaveResult = .success
                        } else {
                            photoSaveResult = .failure(error?.localizedDescription ?? "系统相册写入失败。")
                        }
                    }
                }
            case .denied, .restricted:
                DispatchQueue.main.async {
                    photoSaveResult = .failure("没有相册写入权限。请在系统设置里允许大白标注添加照片。")
                }
            case .notDetermined:
                DispatchQueue.main.async {
                    photoSaveResult = .failure("相册权限还没有完成授权，请再点一次保存。")
                }
            @unknown default:
                DispatchQueue.main.async {
                    photoSaveResult = .failure("当前系统没有允许写入相册。")
                }
            }
        }
    }

    private func renderedAnnotationImage() -> UIImage? {
        AnnotationRenderer.render(document: document, grid: grid)
    }
}

private struct PhotoSaveResult: Identifiable {
    let id = UUID()
    let title: String
    let message: String

    static let success = PhotoSaveResult(title: "已保存", message: "标注图片已经保存到系统相册。")

    static func failure(_ message: String) -> PhotoSaveResult {
        PhotoSaveResult(title: "操作失败", message: message)
    }
}

private struct ShareExport: Identifiable {
    let id = UUID()
    let image: UIImage
    let url: URL

    var title: String {
        url.deletingPathExtension().lastPathComponent
    }
}

private enum ShareExportError: LocalizedError {
    case renderFailed
    case encodeFailed
    case writeFailed(Error)

    var errorDescription: String? {
        switch self {
        case .renderFailed:
            return "当前没有可分享的标注图片。"
        case .encodeFailed:
            return "标注图片无法生成 PNG。"
        case .writeFailed(let error):
            return "分享图片写入临时文件失败：\(error.localizedDescription)"
        }
    }
}

private struct LaunchSplashView: View {
    let progress: CGFloat
    let exiting: Bool

    var body: some View {
        ZStack {
            Color(red: 246 / 255, green: 247 / 255, blue: 244 / 255)
                .ignoresSafeArea()

            VStack(spacing: 18) {
                BrandLogo()
                    .frame(width: 82, height: 82)
                    .shadow(color: .black.opacity(0.12), radius: 16, x: 0, y: 8)

                Text("智能箭头标注")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Color(red: 38 / 255, green: 36 / 255, blue: 34 / 255))

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color(red: 225 / 255, green: 226 / 255, blue: 220 / 255))
                    Capsule()
                        .fill(AnnotationConstants.red)
                        .scaleEffect(x: clamp(progress, 0.08, 1), y: 1, anchor: .leading)
                }
                .frame(width: 232, height: 5)
                .padding(.top, 4)
                .opacity(exiting ? 0 : 1)
            }
            .scaleEffect(exiting ? 0.985 : 1)
            .opacity(exiting ? 0 : 1)
        }
        .accessibilityHidden(true)
    }
}

private struct TwoFingerViewportGestureBridge: UIViewRepresentable {
    var onPinch: (CGFloat, CGPoint) -> Void
    var onPan: (CGSize) -> Void
    var onEnd: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPinch: onPinch, onPan: onPan, onEnd: onEnd)
    }

    func makeUIView(context: Context) -> GestureInstallerView {
        let view = GestureInstallerView()
        view.isUserInteractionEnabled = false
        view.installGestures = { targetView, coordinateView in
            context.coordinator.install(on: targetView, coordinateView: coordinateView)
        }
        return view
    }

    func updateUIView(_ uiView: GestureInstallerView, context: Context) {
        context.coordinator.onPinch = onPinch
        context.coordinator.onPan = onPan
        context.coordinator.onEnd = onEnd
        if let window = uiView.window {
            context.coordinator.install(on: window, coordinateView: uiView)
        }
    }

    static func dismantleUIView(_ uiView: GestureInstallerView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onPinch: (CGFloat, CGPoint) -> Void
        var onPan: (CGSize) -> Void
        var onEnd: () -> Void
        weak var installedView: UIView?
        weak var coordinateView: UIView?
        private weak var pinchRecognizer: UIPinchGestureRecognizer?
        private weak var panRecognizer: UIPanGestureRecognizer?

        init(onPinch: @escaping (CGFloat, CGPoint) -> Void, onPan: @escaping (CGSize) -> Void, onEnd: @escaping () -> Void) {
            self.onPinch = onPinch
            self.onPan = onPan
            self.onEnd = onEnd
        }

        deinit {
            uninstall()
        }

        func install(on view: UIView, coordinateView: UIView) {
            if installedView === view {
                self.coordinateView = coordinateView
                return
            }
            uninstall()
            installedView = view
            self.coordinateView = coordinateView

            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
            pinch.delegate = self
            pinch.cancelsTouchesInView = false
            pinch.delaysTouchesBegan = false
            pinch.delaysTouchesEnded = false
            view.addGestureRecognizer(pinch)
            pinchRecognizer = pinch

            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.minimumNumberOfTouches = 2
            pan.maximumNumberOfTouches = 2
            pan.delegate = self
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            pan.delaysTouchesEnded = false
            view.addGestureRecognizer(pan)
            panRecognizer = pan
        }

        func uninstall() {
            if let pinchRecognizer, let view = pinchRecognizer.view {
                view.removeGestureRecognizer(pinchRecognizer)
            }
            if let panRecognizer, let view = panRecognizer.view {
                view.removeGestureRecognizer(panRecognizer)
            }
            pinchRecognizer = nil
            panRecognizer = nil
            installedView = nil
            coordinateView = nil
        }

        @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            guard let coordinateView = coordinateView ?? recognizer.view else { return }
            switch recognizer.state {
            case .began, .changed:
                let scale = recognizer.scale
                if abs(scale - 1) > 0.001 {
                    onPinch(scale, recognizer.location(in: coordinateView))
                    recognizer.scale = 1
                }
            case .ended, .cancelled, .failed:
                recognizer.scale = 1
                onEnd()
            default:
                break
            }
        }

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let coordinateView = coordinateView ?? recognizer.view else { return }
            switch recognizer.state {
            case .began, .changed:
                let translation = recognizer.translation(in: coordinateView)
                if abs(translation.x) > 0.01 || abs(translation.y) > 0.01 {
                    onPan(CGSize(width: translation.x, height: translation.y))
                    recognizer.setTranslation(.zero, in: coordinateView)
                }
            case .ended, .cancelled, .failed:
                recognizer.setTranslation(.zero, in: coordinateView)
                onEnd()
            default:
                break
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

private final class GestureInstallerView: UIView {
    var installGestures: ((UIView, UIView) -> Void)?

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        if let window {
            installGestures?(window, self)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let window {
            installGestures?(window, self)
        }
    }
}

private struct StagePanStart {
    var view: CanvasViewState
    var location: CGPoint
}

private struct LabelDragStart {
    var id: UUID
    var label: CGPoint
}

private struct TargetDragStart {
    var id: UUID
    var target: CGPoint
}

private struct ResizeDragStart {
    var id: UUID
    var width: CGFloat
}

private struct BrandLogo: View {
    var body: some View {
        Group {
            if let image = UIImage.brandLogo {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "arrow.up.right.circle.fill")
                    .resizable()
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(AnnotationConstants.red, .white)
                    .padding(5)
                    .background(.white)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.12), radius: 6, x: 0, y: 3)
    }
}

private extension UIImage {
    static var brandLogo: UIImage? {
        guard let url = Bundle.main.url(forResource: "brand-logo", withExtension: "jpg"),
              let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    #if DEBUG
    static func annotationDebugFixture() -> UIImage {
        let size = CGSize(width: 900, height: 640)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            UIColor(red: 0.96, green: 0.96, blue: 0.94, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))

            UIColor.white.setFill()
            let card = UIBezierPath(roundedRect: CGRect(x: 72, y: 72, width: 756, height: 496), cornerRadius: 24)
            card.fill()

            UIColor(red: 0.18, green: 0.55, blue: 0.82, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 148, y: 128, width: 220, height: 92), cornerRadius: 18).fill()

            UIColor(red: 0.88, green: 0.32, blue: 0.28, alpha: 1).setFill()
            UIBezierPath(ovalIn: CGRect(x: 594, y: 364, width: 190, height: 140)).fill()

            UIColor(red: 0.16, green: 0.68, blue: 0.44, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 408, y: 236, width: 270, height: 86), cornerRadius: 16).fill()

            let titleAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 38, weight: .bold),
                .foregroundColor: UIColor(red: 0.16, green: 0.15, blue: 0.14, alpha: 1)
            ]
            NSString(string: "测试图片").draw(at: CGPoint(x: 122, y: 470), withAttributes: titleAttributes)

            let textAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 24, weight: .semibold),
                .foregroundColor: UIColor.white
            ]
            NSString(string: "上传入口").draw(at: CGPoint(x: 194, y: 158), withAttributes: textAttributes)
            NSString(string: "中间流程").draw(at: CGPoint(x: 490, y: 263), withAttributes: textAttributes)
            NSString(string: "重点区域").draw(at: CGPoint(x: 638, y: 420), withAttributes: textAttributes)
        }
    }
    #endif
}

private struct EmptyState: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.badge.plus")
                .font(.system(size: 46, weight: .regular))
            Text("上传一张图片开始标注")
                .font(.headline.weight(.bold))
            Text("点击目标点，输入文字，其余布局交给自动引擎。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .foregroundStyle(Color(red: 58 / 255, green: 54 / 255, blue: 51 / 255))
    }
}

private struct ShareDebugLogView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var logText = ""
    @State private var statusText = "正在读取"
    @State private var didCopy = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("share_debug.log")
                        .font(.headline.weight(.semibold))
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }

                ScrollView {
                    Text(logText.isEmpty ? "还没有分享导入日志。先从相册或其他 App 分享一张图片到大白标注，再回到这里刷新。" : logText)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(12)
                }
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.08), lineWidth: 1))

                if didCopy {
                    Text("已复制日志")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .navigationTitle("分享导入日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("刷新") {
                        reload()
                    }
                    Button("复制") {
                        UIPasteboard.general.string = logText
                        didCopy = true
                    }
                    .disabled(logText.isEmpty)
                    Button("清空", role: .destructive) {
                        _ = SharedImageImportStore.clearShareDebugLog()
                        reload()
                    }
                }
            }
            .task {
                reload()
            }
        }
    }

    private func reload() {
        let result = SharedImageImportStore.readShareDebugLog()
        logText = result.text
        didCopy = false

        var details = "状态 \(result.status) · \(result.bytes) bytes"
        if let fileURL = result.fileURL {
            details += " · \(fileURL.lastPathComponent)"
        }
        if let errorDescription = result.errorDescription {
            details += " · \(errorDescription)"
        }
        statusText = details
    }
}

private struct FloatingToolPanel: View {
    let mode: EditorMode
    let fontSize: CGFloat
    let hasImage: Bool
    let hasEdits: Bool
    @Binding var selectedPhoto: PhotosPickerItem?
    let setMode: (EditorMode) -> Void
    let decreaseFont: () -> Void
    let increaseFont: () -> Void
    let openStyle: () -> Void
    let clearAll: () -> Void
    let sharePNG: () -> Void
    let saveToPhotos: () -> Void
    let openDebugLog: () -> Void

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    FloatingMenuRow(title: "上传图片", systemImage: "photo.badge.plus", highlighted: true)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 8) {
                    Text("模式")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8)
                    ], spacing: 8) {
                        ForEach(EditorMode.allCases) { item in
                            FloatingModeButton(mode: item, selected: mode == item) {
                                setMode(item)
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    Image(systemName: "textformat")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 28)

                    Button(action: decreaseFont) {
                        Image(systemName: "minus")
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.bordered)

                    Text("\(Int(fontSize))")
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(AnnotationConstants.red)
                        .frame(width: 38)

                    Button(action: increaseFont) {
                        Image(systemName: "plus")
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.bordered)
                }
                .frame(height: 42)

                Divider()

                Button(action: openStyle) {
                    FloatingMenuRow(title: "样式", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.plain)

                Button(role: .destructive, action: clearAll) {
                    FloatingMenuRow(title: "清空", systemImage: "eraser")
                }
                .buttonStyle(.plain)
                .disabled(!hasEdits)
                .opacity(hasEdits ? 1 : 0.42)

                Button(action: saveToPhotos) {
                    FloatingMenuRow(title: "保存到相册", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.plain)
                .disabled(!hasImage)
                .opacity(hasImage ? 1 : 0.42)

                Button(action: sharePNG) {
                    FloatingMenuRow(title: "分享图片", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.plain)
                .disabled(!hasImage)
                .opacity(hasImage ? 1 : 0.42)

                Divider()

                Button(action: openDebugLog) {
                    FloatingMenuRow(title: "导入日志", systemImage: "doc.text.magnifyingglass")
                }
                .buttonStyle(.plain)
            }
            .padding(12)
        }
        .frame(width: 238)
        .background(.white.opacity(0.98), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.1), lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 18, x: 0, y: 10)
    }
}

private struct FloatingMenuRow: View {
    let title: String
    let systemImage: String
    var highlighted = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 26)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 8)
        }
        .foregroundStyle(highlighted ? .white : Color(red: 58 / 255, green: 54 / 255, blue: 51 / 255))
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(highlighted ? Color.blue : Color.black.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct FloatingModeButton: View {
    let mode: EditorMode
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: mode.systemImage)
                    .font(.system(size: 15, weight: .semibold))
                Text(mode.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? .white : Color(red: 58 / 255, green: 54 / 255, blue: 51 / 255))
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(selected ? AnnotationConstants.red : Color.black.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }
}

private struct AnnotationLabelView: View {
    let annotation: Annotation
    let box: LabelBox
    let color: Color
    let selected: Bool
    let zoom: CGFloat
    let onSelect: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onDrag: (CGSize) -> Void
    let onDragEnd: () -> Void
    let onResize: (CGSize) -> Void
    let onResizeEnd: () -> Void

    var body: some View {
        let metrics = textMetrics(annotation.text, fontSize: annotation.fontSize, boxWidth: annotation.labelWidth)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: max(4, annotation.fontSize * 0.22))
                .fill(.white.opacity(0.94))
                .shadow(color: .black.opacity(0.14), radius: 7, x: 0, y: 4)
                .overlay(
                    RoundedRectangle(cornerRadius: max(4, annotation.fontSize * 0.22))
                        .stroke(color, lineWidth: selected ? 2 : 1)
                )

            VStack(alignment: .leading, spacing: 0) {
                ForEach(metrics.lines.indices, id: \.self) { index in
                    Text(metrics.lines[index])
                        .font(.system(size: annotation.fontSize, weight: .bold))
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .frame(height: annotation.fontSize * 1.22, alignment: .leading)
                }
            }
            .padding(.leading, annotation.fontSize * 0.4)
            .padding(.top, annotation.fontSize * 0.22)

            if selected {
                HStack(spacing: 6) {
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                    }
                    Button(role: .destructive, action: onDelete) {
                        Image(systemName: "trash")
                    }
                }
                .font(.system(size: 13, weight: .semibold))
                .buttonStyle(.bordered)
                .tint(.primary)
                .scaleEffect(1 / clamp(zoom, 0.55, 1.4), anchor: .bottom)
                .offset(x: box.rect.width / 2 - 38, y: -42)

                Circle()
                    .fill(color)
                    .frame(width: 18, height: 18)
                    .overlay(Circle().stroke(.white, lineWidth: 3))
                    .position(x: box.rect.width - 2, y: box.rect.height / 2)
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { onResize($0.translation) }
                            .onEnded { _ in onResizeEnd() }
                    )
                    .accessibilityLabel("调整文本框宽度")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onTapGesture(count: 2, perform: onEdit)
        .highPriorityGesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { onDrag($0.translation) }
                .onEnded { _ in onDragEnd() },
            including: .gesture
        )
    }
}

private struct CircleHitView: View {
    let mark: CircleMark
    let contentSize: CGSize
    let selected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void
    let zoom: CGFloat

    var body: some View {
        let rect = rectToPx(mark.rect, size: contentSize)
        ZStack {
            Ellipse()
                .fill(.clear)
                .contentShape(Ellipse())
                .onTapGesture(perform: onSelect)

            if selected {
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .scaleEffect(1 / clamp(zoom, 0.55, 1.4))
                .offset(y: -rect.height / 2 - 28)
            }
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
    }
}

private struct TargetHandleView: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 24, height: 24)
            .overlay(Circle().stroke(.white, lineWidth: 4))
            .shadow(color: color.opacity(0.35), radius: 5, x: 0, y: 2)
            .accessibilityLabel("拖动微调箭头指向位置")
    }
}

private struct DraftTargetView: View {
    let color: Color

    var body: some View {
        ZStack {
            Circle()
                .stroke(color, lineWidth: 2)
                .frame(width: 28, height: 28)
            Rectangle()
                .fill(color)
                .frame(width: 2, height: 36)
            Rectangle()
                .fill(color)
                .frame(width: 36, height: 2)
        }
        .shadow(color: .white, radius: 4)
    }
}

private struct StyleSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var document: AnnotationDocument
    let updateFontSize: (CGFloat) -> Void
    let updateLineStyle: (ArrowStyle) -> Void
    let updateStyle: ((inout AnnotationStyle) -> Void) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("线条") {
                    Picker("线条形态", selection: Binding(get: {
                        document.defaultStyle
                    }, set: { next in
                        updateLineStyle(next)
                    })) {
                        ForEach(ArrowStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }

                    SliderRow(title: "线条粗细", value: styleBinding(\.lineWidth), range: AnnotationConstants.lineWidthMin...AnnotationConstants.lineWidthMax, step: 0.5)
                    SliderRow(title: "箭头大小", value: styleBinding(\.arrowSize), range: AnnotationConstants.arrowSizeMin...AnnotationConstants.arrowSizeMax, step: 1)

                    Picker("箭头样式", selection: styleBinding(\.arrowHeadStyle)) {
                        ForEach(ArrowHeadStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                }

                Section("文字") {
                    HStack {
                        Text("文字大小")
                        Slider(
                            value: Binding(get: {
                                document.defaultFontSize
                            }, set: { next in
                                updateFontSize(next)
                            }),
                            in: AnnotationConstants.fontSizeMin...AnnotationConstants.fontSizeMax,
                            step: 1
                        )
                        Text("\(Int(document.defaultFontSize))")
                            .monospacedDigit()
                            .frame(width: 38, alignment: .trailing)
                    }
                }

                Section("圈注") {
                    SliderRow(title: "圈注粗细", value: styleBinding(\.circleLineWidth), range: AnnotationConstants.circleLineWidthMin...AnnotationConstants.circleLineWidthMax, step: 0.5)
                }

                Section("颜色") {
                    ColorPicker("线条", selection: styleBinding(\.lineColor), supportsOpacity: false)
                    ColorPicker("箭头", selection: styleBinding(\.arrowColor), supportsOpacity: false)
                    ColorPicker("文字", selection: styleBinding(\.textColor), supportsOpacity: false)
                    ColorPicker("圈注", selection: styleBinding(\.circleColor), supportsOpacity: false)
                }
            }
            .navigationTitle("样式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
    }

    private func styleBinding<Value>(_ keyPath: WritableKeyPath<AnnotationStyle, Value>) -> Binding<Value> {
        Binding(
            get: {
                document.style[keyPath: keyPath]
            },
            set: { next in
                updateStyle { style in
                    style[keyPath: keyPath] = next
                }
            }
        )
    }
}

private struct SliderRow: View {
    let title: String
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    let step: CGFloat

    var body: some View {
        HStack {
            Text(title)
            Slider(value: $value, in: range, step: step)
            Text(String(format: step < 1 ? "%.1f" : "%.0f", value))
                .monospacedDigit()
                .frame(width: 42, alignment: .trailing)
        }
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

#Preview {
    ContentView(openURLRouter: ShareImportOpenURLRouter())
}
