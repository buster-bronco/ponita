import SwiftUI
import KraKit
import LibraryKit

struct CanvasView: View {
    enum Tool { case brush, marquee, fill, gradient }

    @State private var showingLayers = false
    @State private var showingTimeline = false
    @State private var tool = Tool.brush

    @State private var showingSettings = false

    let file: CanvasFile
    /// back to the library
    let close: () -> Void
    @Environment(FileOps.self) private var ops
    @Environment(CanvasCache.self) private var cache
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var document: Document?
    @State private var message = "Loading…"
    @State private var saveFailure: SaveFailure?
    @State private var renaming: URL?
    @State private var sharing: SharedFiles?
    /// name typed for Save as Copy; nil while the prompt is closed
    @State private var copyName: String?
    @State private var fileFailure: (title: String, error: any Error)?
    @State private var toast: String?

    private struct SaveFailure {
        let message: String
        /// the save was on the way back to the library
        let leaving: Bool
    }

    // painting
    /// Presets with this session's size/opacity tweaks, like Krita's
    /// "temporarily save tweaks to presets"; not saved to disk.
    @State private var brushes = BrushLibrary.builtIn
    @State private var brushID = BrushLibrary.builtIn[0].id
    private var brush: Brush { brushes.first { $0.id == brushID } ?? .fallback }
    @State private var showingBrushes = false
    @State private var erasing = false
    /// stroke smoothing for every brush, 0…1
    @AppStorage("brushSmoothing") private var smoothing = 0.0
    @AppStorage("paintColors") private var storedColors = Data()
    @AppStorage("sidebarSide") private var sidebarSide = SidebarSide.left
    private var colors: Binding<PaintColors> {
        Binding {
            (try? JSONDecoder().decode(PaintColors.self, from: storedColors)) ?? PaintColors()
        } set: {
            storedColors = (try? JSONEncoder().encode($0)) ?? Data()
        }
    }
    @State private var showingColors = false
    /// The layer the current stroke is painting on; nil while not painting.
    @State private var strokeTarget: PaintSurface?
    /// the keyframe the current stroke made, recorded with its pixels
    @State private var strokeKeyEdit: LayerTreeEdit?

    // selecting
    @State private var selectionMode = SelectionMode.add
    /// points of the lasso being drawn, in image pixels; empty while not drawing one
    @State private var lasso: [CGPoint] = []

    /// a stroke, lasso or gradient drag is underway
    private var drawing: Bool { strokeTarget != nil || !lasso.isEmpty || gradientDrag != nil }

    /// a stroke, transform, canvas resize or file op is underway
    private var busy: Bool { drawing || transforming != nil || cropping != nil || ops.busy != nil }

    // filling
    @AppStorage("fillOptions") private var storedFillOptions = Data()
    private var fillOptions: Binding<FillOptions> {
        Binding {
            (try? JSONDecoder().decode(FillOptions.self, from: storedFillOptions)) ?? FillOptions()
        } set: {
            storedFillOptions = (try? JSONEncoder().encode($0)) ?? Data()
        }
    }

    /// hint shown when a lasso fill paints nothing
    @State private var fillMiss: LassoFillMiss?

    // gradients
    @AppStorage("gradientOptions") private var storedGradientOptions = Data()
    private var gradientOptions: Binding<GradientOptions> {
        Binding {
            (try? JSONDecoder().decode(GradientOptions.self, from: storedGradientOptions)) ?? GradientOptions()
        } set: {
            storedGradientOptions = (try? JSONEncoder().encode($0)) ?? Data()
        }
    }
    /// the drag being drawn, in image pixels; nil while not dragging
    @State private var gradientDrag: GradientDrag?

    /// a gradient line underway, and the surface showing its preview
    private struct GradientDrag {
        let start: CGPoint
        var end: CGPoint
        let surface: PaintSurface?
        let mask: CIImage?
    }

    // transforming
    @State private var transforming: TransformSession?
    @AppStorage("transformLockWidth") private var lockWidth = false
    @AppStorage("transformLockHeight") private var lockHeight = false

    // resizing the canvas
    @State private var cropping: CropSession?
    @AppStorage("cropLockAspect") private var lockAspect = false

    /// On-screen size of the canvas before zoom/rotate/pan.
    @State private var viewSize: CGSize = .zero

    // navigation
    @State private var transform = ViewTransform()
    /// Size of the area the canvas is centered in.
    @State private var containerSize: CGSize = .zero

    let minSize: CGFloat = 0.25

    /// image pixels per screen point at the current zoom
    private var pixelsPerPoint: CGFloat {
        guard let document, viewSize.width > 0 else { return 1 }
        return document.stack.size.width / (viewSize.width * transform.zoom)
    }

    /// Fit size × minSize up to one image pixel spanning ~32 points.
    private var zoomLimits: ClosedRange<CGFloat> {
        guard let document, viewSize.width > 0 else { return minSize...32 }
        return minSize...max(1, 32 * document.stack.size.width / viewSize.width)
    }

    /// A point in the container's local space, relative to its center.
    private func fromCenter(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x - containerSize.width / 2, y: p.y - containerSize.height / 2)
    }

    /// image pixels to points in the container, as the canvas is shown
    private func imageToContainer(_ document: Document) -> CGAffineTransform {
        let scale = viewSize.width / document.stack.size.width
        return CGAffineTransform(translationX: containerSize.width / 2 + transform.pan.width,
                                 y: containerSize.height / 2 + transform.pan.height)
            .scaledBy(x: transform.zoom, y: transform.zoom)
            .rotated(by: transform.angle.radians)
            .translatedBy(x: -viewSize.width / 2, y: -viewSize.height / 2)
            .scaledBy(x: scale, y: scale)
    }

    private func navigate(_ change: (inout ViewTransform) -> Void) {
        change(&transform)
        transform.clamp(canvas: viewSize, view: containerSize)
    }

    var body: some View {
        Group {
            if let document {
                canvas(document)
            } else {
                Text(message)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGSize.self) { $0.size } action: {
            containerSize = $0
            navigate { _ in }
        }
        .contentShape(Rectangle())
        .renaming($renaming) { _, new in file.url = new }
        .sheet(item: $sharing) { ShareSheet(files: $0) }
        .alert("Save as Copy", isPresented: Binding(get: { copyName != nil }, set: { if !$0 { copyName = nil } })) {
            TextField("Name", text: Binding(get: { copyName ?? "" }, set: { copyName = $0 }))
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let copyName { Task { await saveCopy(named: copyName) } } }
                .disabled(Library.documents.problem(with: copyName ?? "") != nil)
        } message: {
            if let problem = Library.documents.problem(with: copyName ?? "") { Text(problem.message(for: copyName ?? "")) }
        }
        .alert(fileFailure?.title ?? "", isPresented: Binding(get: { fileFailure != nil }, set: { if !$0 { fileFailure = nil } })) {
            if case .photosDenied = fileFailure?.error as? ExportError {
                Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(fileFailure?.error.localizedDescription ?? "")
        }
        .toast($toast, systemImage: "checkmark.circle")
        .alert("Couldn't Save", isPresented: Binding(get: { saveFailure != nil }, set: { if !$0 { saveFailure = nil } }),
               presenting: saveFailure) { failure in
            Button("Retry") { Task { await save(leaving: failure.leaving) } }
            if failure.leaving {
                Button("Discard Changes", role: .destructive) {
                    cache.clear()
                    close()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { failure in
            Text(failure.message)
        }
        .gesture(FingerPanGesture { d in navigate { $0.pan(by: d) } })
        .gesture(FingerPinchGesture { factor, at in
            navigate { $0.zoom(by: factor, about: fromCenter(at), limits: zoomLimits) }
        })
        .gesture(FingerRotateGesture { delta, at in
            navigate { $0.rotate(by: delta, about: fromCenter(at)) }
        })
        .task { await load() }
        .onDisappear { cache.keep(transform, for: file.url) }
        // anything that moves on from the transform applies it, as Krita's tool switch does
        .onChange(of: tool) { if let document { applyTransform(document) } }
        .onChange(of: document?.selection) { if let document { applyTransform(document) } }
        .onChange(of: document?.time) { if let document { applyTransform(document) } }
        .onChange(of: showingLayers) { if showingLayers, let document { applyTransform(document) } }
        .onChange(of: scenePhase) {
            guard scenePhase == .background else { return }
            let app = UIApplication.shared
            let task = app.beginBackgroundTask(withName: "Save")
            Task {
                await save()
                app.endBackgroundTask(task)
            }
        }
        .overlay {
            if let document, let cropping {
                CropOverlay(session: cropping, toScreen: imageToContainer(document))
            }
        }
        .overlay(alignment: sidebarSide.edge(layoutDirection) == .leading ? .leading : .trailing) {
            if let document, document.readOnly == nil, tool == .brush, cropping == nil,
               let index = brushes.firstIndex(where: { $0.id == brushID }) {
                BrushSidebar(brush: $brushes[index], erasing: $erasing, edge: sidebarSide.edge(layoutDirection))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 16)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { topBar }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
    }

    /// timeline, the tool's options, colours; reserves one line and grows upward over the canvas
    @ViewBuilder
    private var bottomBar: some View {
        if let document, document.readOnly == nil {
            Color.clear
                .frame(height: Chrome.bottomBar)
                .overlay(alignment: .bottom) {
                    VStack(spacing: 8) {
                        if let problem = cropping?.problem(for: document.stack) {
                            BarNote(text: problem)
                        } else if let fillMiss, tool == .fill {
                            BarNote(text: fillMiss.message)
                                .task {
                                    try? await Task.sleep(for: .seconds(4))
                                    self.fillMiss = nil
                                }
                        }
                        if let session = cropping {
                            BottomBar {
                            } middle: {
                                CropOptions(session: Binding(get: { cropping ?? session }, set: { cropping = $0 }),
                                            lockAspect: $lockAspect,
                                            selection: document.selectionArea?.boundingBoxOfPath,
                                            blocked: session.problem(for: document.stack) != nil,
                                            cancel: endCrop,
                                            apply: { Task { await applyCrop(document) } })
                            } trailing: {
                            }
                        } else {
                            toolBar(document)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
        }
    }

    private func toolBar(_ document: Document) -> some View {
        BottomBar {
            Button { showingTimeline.toggle() } label: {
                Label { Text("\(document.time)").monospacedDigit() } icon: {
                    Image(systemName: "film.stack")
                }
            }
            .labelStyle(.titleAndIcon)
            .accessibilityLabel("Timeline, frame \(document.time)")
            .panel(isPresented: $showingTimeline, opens: .top) {
                FramesPanel()
                    .environment(document)
                    .frame(width: 500)
            }
        } middle: {
            switch tool {
            case .brush:
                Spacer()
            case .fill:
                FillBar(options: fillOptions)
            case .gradient:
                GradientBar(options: gradientOptions)
            case .marquee:
                if let surface = transforming?.surface {
                    TransformOptions(
                        lockWidth: $lockWidth, lockHeight: $lockHeight,
                        flipX: Binding(get: { surface.floating?.box.flipX ?? false },
                                       set: { surface.floating?.box.flipX = $0 }),
                        flipY: Binding(get: { surface.floating?.box.flipY ?? false },
                                       set: { surface.floating?.box.flipY = $0 }),
                        cancel: cancelTransform,
                        apply: { applyTransform(document) })
                } else {
                    MarqueeOptions(mode: $selectionMode, hasSelection: document.selectionArea != nil,
                                   canLift: document.stack.paintTarget(for: document.selection) != nil,
                                   deselect: { document.select(nil) },
                                   cut: { cutToNewLayer(document) },
                                   transform: { beginTransform(document) })
                }
            }
        } trailing: {
            ColorPill(colors: colors, showingPicker: $showingColors)
        }
    }

    /// editing on the leading side, painting on the trailing side
    private var topBar: some View {
        TopBar {
            Button("Ponita", systemImage: "chevron.backward") { Task { await save(leaving: true) } }
                .labelStyle(.titleAndIcon)
                .disabled(ops.busy != nil)
            titleMenu
            if let document, let model = document.readOnly {
                Text("\(model) · view only")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                fitButton
            } else if let document {
                Button("Undo", systemImage: "arrow.uturn.backward") { document.undo() }
                    .keyboardShortcut("z")
                    // mid-stroke, undo would swap pixels under the brush
                    .disabled(!document.canUndo || busy)
                    .accessibilityLabel(["Undo", document.undoName].compactMap(\.self).joined(separator: " "))
                Button("Redo", systemImage: "arrow.uturn.forward") { document.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!document.canRedo || busy)
                    .accessibilityLabel(["Redo", document.redoName].compactMap(\.self).joined(separator: " "))
                fitButton
            }
        } trailing: {
            if let document, document.readOnly == nil {
                // presets open from the brush once it's the active tool
                Group {
                    Toggle("Brush", systemImage: "paintbrush.pointed", isOn: Binding(
                        get: { tool == .brush },
                        set: { _ in if tool == .brush { showingBrushes.toggle() } else { tool = .brush } }))
                        .panel(isPresented: $showingBrushes) {
                            BrushList(brushes: $brushes, selection: $brushID, smoothing: $smoothing)
                                .frame(minWidth: 280, idealWidth: 500, maxWidth: 500)
                                .frame(minHeight: 300, idealHeight: 560, maxHeight: 560)
                        }
                    Toggle("Marquee", systemImage: "lasso", isOn: Binding(
                        get: { tool == .marquee },
                        set: { tool = $0 ? .marquee : .brush }))
                    Toggle("Fill", systemImage: Self.fillIcon, isOn: Binding(
                        get: { tool == .fill },
                        set: { tool = $0 ? .fill : .brush }))
                    Toggle("Gradient", systemImage: "square.fill.and.line.vertical.and.square", isOn: Binding(
                        get: { tool == .gradient },
                        set: { tool = $0 ? .gradient : .brush }))
                    Button("Layers", systemImage: "square.3.layers.3d") { showingLayers.toggle() }
                        .panel(isPresented: $showingLayers) {
                            LayerList(fillColor: colors.wrappedValue.foreground.cgColor)
                                .environment(document)
                                .frame(minWidth: 280, idealWidth: 500, maxWidth: 500)
                                .frame(minHeight: 300, idealHeight: 680, maxHeight: 680)
                        }
                }
                .disabled(cropping != nil)
            }
            Button("Settings", systemImage: "gearshape") { showingSettings.toggle() }
                .panel(isPresented: $showingSettings) { SettingsPanel() }
        }
    }

    /// the file's name, with file actions under it
    private var titleMenu: some View {
        Menu {
            Group {
                if document?.readOnly == nil {
                    Button("Save", systemImage: "square.and.arrow.down") { Task { await save() } }
                        .keyboardShortcut("s")
                        .disabled(document?.hasUnsavedChanges != true)
                    Button("Save as Copy…", systemImage: "plus.square.on.square") { copyName = file.name }
                    Divider()
                    // ponita can't tell yet that vector shapes move with the canvas
                    let hasVectors = document?.stack.layers.flattened.contains { $0.kind == .shape } == true
                    Button { beginCrop() } label: {
                        Label("Resize Canvas…", systemImage: "crop")
                        if hasVectors { Text("Not available with vector layers") }
                    }
                    .disabled(hasVectors)
                    Divider()
                }
                Button("Rename…", systemImage: "pencil") { renaming = file.url }
                Button("Share .kra…", systemImage: "square.and.arrow.up") { Task { await shareKra() } }
                Divider()
                Button("Save to Photos", systemImage: "photo.badge.arrow.down") {
                    Task { await export("Saving to Photos…", done: "Saved to Photos") { try await ExportFormat.png.saveToPhotos($0) } }
                }
                Button("Export PNG…", systemImage: "square.and.arrow.up.on.square") {
                    Task { await export("Exporting…") { try sharing = SharedFiles(urls: [ExportFormat.png.file($0, named: file.name)]) } }
                }
            }
            .labelStyle(.titleAndIcon)
            .disabled(busy || document == nil)
        } label: {
            HStack(spacing: 4) {
                Text(document?.hasUnsavedChanges == true ? "• " + file.name : file.name)
                    .font(.headline)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .menuStyle(.button)
        .accessibilityLabel(file.name)
        .accessibilityHint("File actions")
    }

    private var fitButton: some View {
        Button("Fit", systemImage: "arrow.up.left.and.down.right.magnifyingglass") {
            transform = ViewTransform()
        }
    }

    private static var fillIcon: String {
        if #available(iOS 26, *) { "paint.bucket.classic" } else { "drop.halffull" }
    }

    private func canvas(_ document: Document) -> some View {
        let stack = document.stack
        // an image pixel covers two device pixels or more
        let hardPixels = displayScale >= 2 * pixelsPerPoint
        return ZStack {
            // transparency backdrop, like Krita's
            Checkerboard(square: 12)
            if let preview = document.preview {
                Image(decorative: preview, scale: 1)
                    .interpolation(hardPixels ? .none : .medium)
                    .resizable()
            } else {
                LayerComposite(stack: stack, hardPixels: hardPixels)
            }
            if let session = transforming {
                SelectionOutline(area: session.movedArea, lasso: [],
                                 imageSize: stack.size, zoom: transform.zoom)
                if let box = session.surface.floating?.box {
                    TransformOverlay(box: box, imageSize: stack.size, zoom: transform.zoom)
                }
            } else if document.selectionArea != nil || !lasso.isEmpty {
                SelectionOutline(area: document.selectionArea, lasso: lasso,
                                 imageSize: stack.size, zoom: transform.zoom)
            }
            if let gradientDrag {
                GradientGuide(start: gradientDrag.start, end: gradientDrag.end,
                              imageSize: stack.size, zoom: transform.zoom)
            }
        }
        .aspectRatio(stack.size, contentMode: .fit)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewSize = $0 }
        // crop handles can sit outside the canvas
        .contentShape(Rectangle().inset(by: cropping == nil ? 0 : -100_000))
        // Before the effects, so stroke points land in untransformed canvas space.
        .gesture(StrokeGesture(
            toPixels: { p in
                guard viewSize.width > 0, viewSize.height > 0 else { return p }
                return CGPoint(x: p.x * stack.size.width / viewSize.width,
                               y: p.y * stack.size.height / viewSize.height)
            },
            smoothing: tool == .brush && transforming == nil && cropping == nil ? smoothing : 0,
            onBegin: { sample in
                guard document.readOnly == nil else { return }
                if cropping != nil {
                    cropping?.beginDrag(at: sample.point, tolerance: 22 * pixelsPerPoint)
                    return
                }
                if let session = transforming {
                    // touches outside the box do nothing
                    transforming?.drag = session.surface.floating.flatMap { floating in
                        floating.box.handle(at: sample.point, tolerance: 22 * pixelsPerPoint)
                            .map { ($0, floating.box, sample.point) }
                    }
                    return
                }
                switch tool {
                case .brush:
                    let target = document.strokeTarget()
                    strokeTarget = target?.surface
                    strokeKeyEdit = target?.keyEdit
                    strokeTarget?.begin(at: sample, brush: brush, canvasRotation: transform.angle.radians,
                                        color: colors.wrappedValue.foreground.cgColor,
                                        erasing: erasing || brush.compositeOp == "erase",
                                        alphaLocked: document.stack.alphaLocked(document.selection),
                                        clip: document.selectionArea)
                case .marquee:
                    lasso = [sample.point]
                case .fill:
                    fillMiss = nil
                    if fillOptions.wrappedValue.mode == .lasso {
                        lasso = [sample.point]
                    } else {
                        document.fill(at: sample.point, options: fillOptions.wrappedValue,
                                      color: colors.wrappedValue.foreground.cgColor, opacity: brush.opacity)
                    }
                case .gradient:
                    let surface = document.selection.flatMap { id in
                        document.stack.layers.paintableIDs.contains(id) ? document.stack.surfaces[id] : nil
                    }
                    gradientDrag = GradientDrag(start: sample.point, end: sample.point, surface: surface,
                                                mask: surface == nil ? nil : document.selectionMask())
                }
            },
            onExtend: { samples in
                if let point = samples.last?.point { cropping?.drag(to: point, lockAspect: lockAspect) }
                strokeTarget?.extend(to: samples)
                if var drag = gradientDrag, let point = samples.last?.point {
                    drag.end = point
                    gradientDrag = drag
                    if let surface = drag.surface {
                        surface.preview = document.gradientPreview(
                            .foregroundToBackground, from: drag.start, to: point, options: gradientOptions.wrappedValue,
                            colors: colors.wrappedValue, opacity: brush.opacity, on: surface, mask: drag.mask)
                    }
                }
                if let session = transforming, let drag = session.drag, let point = samples.last?.point {
                    // from the box at touch-down, so a side held at its limit stays under the finger
                    var box = drag.start
                    box.drag(drag.handle, by: CGSize(width: point.x - drag.from.x, height: point.y - drag.from.y),
                             lockWidth: lockWidth, lockHeight: lockHeight)
                    session.surface.floating?.box = box
                }
                guard !lasso.isEmpty else { return }
                // about a screen point apart, so the path stays light at any zoom
                for sample in samples {
                    guard let last = lasso.last,
                          hypot(sample.point.x - last.x, sample.point.y - last.y) >= pixelsPerPoint else { continue }
                    lasso.append(sample.point)
                }
            },
            onEnd: {
                // a cancelled stroke stays painted too, so it's recorded the same way
                endStroke(document)
                transforming?.drag = nil
                cropping?.endDrag()
                if let preview = gradientDrag?.surface?.preview {
                    gradientDrag?.surface?.preview = nil
                    document.paintGradient(preview)
                }
                gradientDrag = nil
                if !lasso.isEmpty {
                    if tool == .fill {
                        fillMiss = document.lassoFill(lasso, options: fillOptions.wrappedValue,
                                                      color: colors.wrappedValue.foreground.cgColor, opacity: brush.opacity)
                    } else {
                        document.select(selectionMode.apply(lasso, to: document.selectionArea))
                    }
                    lasso = []
                }
            }))
        .rotationEffect(transform.angle)
        .scaleEffect(transform.zoom)
        .offset(transform.pan)
    }

    private func endStroke(_ document: Document) {
        if let surface = strokeTarget {
            document.recordPaint("Brush Stroke", surface: surface, tile: surface.end(), keyEdit: strokeKeyEdit)
        }
        strokeTarget = nil
        strokeKeyEdit = nil
    }

    /// saves any changes, finishing what's underway first; back to the library after when `leaving`
    private func save(leaving: Bool = false) async {
        if let document, document.readOnly == nil {
            applyTransform(document)
            endStroke(document)
            lasso = []
            gradientDrag?.surface?.preview = nil
            gradientDrag = nil
            showingLayers = false
            showingTimeline = false
            showingBrushes = false
            showingColors = false
            // an op still running may leave changes of its own
            if document.hasUnsavedChanges || document.selectionUnsaved || ops.busy != nil {
                do {
                    let url = file.url
                    try await ops.run("Saving…") {
                        if document.hasUnsavedChanges {
                            try await document.save(to: url)
                        } else if document.selectionUnsaved {
                            try await document.saveSelection(to: url)
                        }
                    }
                    cache.saved(url)
                } catch {
                    saveFailure = SaveFailure(message: error.localizedDescription, leaving: leaving)
                    return
                }
            }
        }
        if leaving { close() }
    }

    /// writes the canvas as it is now to a new file in the library named `name`, leaving this one as it was
    private func saveCopy(named name: String) async {
        guard let document else { return }
        applyTransform(document)
        endStroke(document)
        let source = file.url
        let name = name.trimmingCharacters(in: .whitespaces)
        do {
            let copy = try await ops.run("Saving Copy…") {
                let copy = try Library.documents.copy(source, named: name)
                do {
                    try await document.save(to: copy, copy: true)
                } catch {
                    try? FileManager.default.removeItem(at: copy)
                    throw error
                }
                return copy
            }
            toast = "Saved “\(copy.deletingPathExtension().lastPathComponent)”"
        } catch {
            fileFailure = ("Couldn’t Save Copy", error)
        }
    }

    /// saves, then shares the .kra; a failed save shows its own alert and shares nothing
    private func shareKra() async {
        await save()
        guard saveFailure == nil, document?.hasUnsavedChanges != true else { return }
        sharing = SharedFiles(urls: [file.url])
    }

    /// the canvas flattened at the current frame, handed to `op` behind the file ops modal; `done` toasts after
    private func export(_ title: String, done: String? = nil, _ op: @escaping @MainActor (CGImage) async throws -> Void) async {
        guard let document else { return }
        applyTransform(document)
        endStroke(document)
        do {
            try await ops.run(title) {
                guard let image = document.preview ?? document.stack.render() else { throw ExportError.nothingToExport }
                try await op(image)
            }
            toast = done
        } catch {
            fileFailure = ("Couldn’t Export", error)
        }
    }

    /// moves the selected area's pixels onto a new layer just above, keeping the selection area
    private func cutToNewLayer(_ document: Document) {
        guard let area = document.selectionArea,
              let source = document.stack.paintTarget(for: document.selection) else { return }
        document.editPixels("Cut to New Layer") {
            guard let (image, rect, before) = source.lift(area) else { return [] }
            let id = document.stack.add(.paint, above: document.selection)
            document.stack.surfaces[id]?.place(image, in: TransformBox(rect: rect))
            document.selection = id
            return [PixelEdit(name: "Cut to New Layer", surface: source, tile: before)]
        }
    }

    /// lifts the selected area's pixels to float in a transform box over their layer
    private func beginTransform(_ document: Document) {
        guard let area = document.selectionArea,
              let surface = document.stack.paintTarget(for: document.selection) else { return }
        let start = surface.snapshot
        guard let (image, rect, before) = surface.lift(area) else { return }
        surface.floating = PaintSurface.Floating(image: image, box: TransformBox(rect: rect))
        transforming = TransformSession(surface: surface, original: rect, start: start,
                                        before: before, area: area)
    }

    /// drops the floating pixels where they were lifted from, leaving no undo step
    private func cancelTransform() {
        guard let session = transforming else { return }
        transforming = nil
        session.surface.floating = nil
        var before = session.before
        session.surface.swap(&before)
    }

    /// draws the floating pixels into their box and moves the selection area with them, as one undo step
    private func applyTransform(_ document: Document) {
        guard let session = transforming, let floating = session.surface.floating else { return }
        guard floating.box != TransformBox(rect: session.original), let area = session.movedArea else {
            cancelTransform()
            return
        }
        transforming = nil
        let surface = session.surface
        surface.floating = nil
        surface.place(floating.image, in: floating.box)
        let rect = session.original.union(floating.box.rect).integral
            .intersection(CGRect(origin: .zero, size: surface.size))
        var commands: [any Command] = []
        if let tile = surface.tile(from: session.start, in: rect) {
            commands.append(PixelEdit(name: "Transform", surface: surface, tile: tile))
        }
        commands.append(SelectionEdit(before: session.area, after: area))
        document.record(CommandGroup(name: "Transform", commands: commands))
        document.selectionArea = area
    }

    private func beginCrop() {
        guard let document else { return }
        showingLayers = false
        showingTimeline = false
        showingBrushes = false
        showingColors = false
        cropping = CropSession(canvas: document.stack.size)
        // room for the handles, and to drag outward
        transform = ViewTransform(zoom: 0.8)
    }

    private func endCrop() {
        cropping = nil
        transform = ViewTransform()
    }

    /// resizes the canvas to the crop box; a failure leaves both as they were
    private func applyCrop(_ document: Document) async {
        guard let session = cropping, session.rect != session.canvas else {
            endCrop()
            return
        }
        let url = file.url
        do {
            try await ops.run("Resizing…") { try await document.resize(to: session.rect, url: url) }
            cache.saved(url)
            endCrop()
        } catch {
            // the resize saves before anything else
            if !document.hasUnsavedChanges { cache.saved(url) }
            fileFailure = ("Couldn’t Resize", error)
        }
    }

    private func load() async {
        let url = file.url
        if let entry = cache.entry(for: url) {
            document = entry.document
            transform = entry.transform
            return
        }
        do {
            let decoded = try await ops.run("Opening…") {
                try await Task.detached { try LayerStack.decode(url) }.value
            }
            let stack = LayerStack(decoded)
            // the file's layer when it can be painted on, else the top paintable one
            let paintable = stack.layers.paintableIDs
            let selection = stack.layers.selectedID.flatMap { paintable.contains($0) ? $0 : nil }
                ?? stack.layers.flattened.first { paintable.contains($0.id) }?.id
                ?? stack.layers.selectedID
            document = Document(stack: stack, selection: selection,
                                readOnly: decoded.document.unwritableColorSpace, preview: decoded.preview)
            if let document { cache.store(document, for: url) }
        } catch {
            message = "Couldn't open: \(error)"
        }
    }
}
