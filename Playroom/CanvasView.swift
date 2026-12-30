import SwiftUI
import WebKit

// MARK: - Non-interactive Piece WebView

struct PieceWebView: UIViewRepresentable {
    let html: String
    let css: String
    var interactive = false

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.suppressesIncrementalRendering = false
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        wv.scrollView.isScrollEnabled = false
        wv.scrollView.bounces = false
        wv.scrollView.pinchGestureRecognizer?.isEnabled = false
        wv.isUserInteractionEnabled = false // Never steals touches from the native canvas
        return wv
    }

    func updateUIView(_ wv: WKWebView, context: Context) {
        wv.isUserInteractionEnabled = interactive
        let key = "\(interactive)\(css)\u{0}\(html)"
        guard context.coordinator.lastKey != key else { return }
        context.coordinator.lastKey = key
        let doc = """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
        <style>
        * { box-sizing: border-box; -webkit-user-select: none; user-select: none; \(interactive ? "" : "pointer-events: none !important;") }
        html, body { margin: 0; padding: 0; width: 100%; height: 100%; overflow: hidden; background: transparent; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif; }
        .pr-root { width: 100%; height: 100%; }
        \(css)
        </style>
        </head>
        <body><div class="pr-root">\(html)</div></body>
        </html>
        """
        wv.loadHTMLString(doc, baseURL: nil)
    }

    final class Coordinator {
        var lastKey: String = ""
    }
}

// MARK: - Native UIKit Background Pan / Pinch / Tap Surface

private struct BoardGestureSurface: UIViewRepresentable {
    let onPanDelta: (CGSize) -> Void
    let onPinch: (CGFloat, CGPoint) -> Void
    let onGestureEnded: () -> Void
    let onEmptyTap: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPanDelta: onPanDelta, onPinch: onPinch, onGestureEnded: onGestureEnded, onEmptyTap: onEmptyTap)
    }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        v.isMultipleTouchEnabled = true

        let pan1 = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan1.minimumNumberOfTouches = 1
        pan1.maximumNumberOfTouches = 2
        pan1.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                                  NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        pan1.delegate = context.coordinator
        v.addGestureRecognizer(pan1)

        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        pinch.delegate = context.coordinator
        v.addGestureRecognizer(pinch)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                                 NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        v.addGestureRecognizer(tap)

        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onPanDelta = onPanDelta
        context.coordinator.onPinch = onPinch
        context.coordinator.onGestureEnded = onGestureEnded
        context.coordinator.onEmptyTap = onEmptyTap
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onPanDelta: (CGSize) -> Void
        var onPinch: (CGFloat, CGPoint) -> Void
        var onGestureEnded: () -> Void
        var onEmptyTap: () -> Void

        private var lastPanTranslation: CGPoint = .zero
        private var lastPinchScale: CGFloat = 1.0

        init(onPanDelta: @escaping (CGSize) -> Void,
             onPinch: @escaping (CGFloat, CGPoint) -> Void,
             onGestureEnded: @escaping () -> Void,
             onEmptyTap: @escaping () -> Void) {
            self.onPanDelta = onPanDelta
            self.onPinch = onPinch
            self.onGestureEnded = onGestureEnded
            self.onEmptyTap = onEmptyTap
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            (gestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer is UIPinchGestureRecognizer)
            || (gestureRecognizer is UIPinchGestureRecognizer && otherGestureRecognizer is UIPanGestureRecognizer)
        }

        @objc func handlePan(_ g: UIPanGestureRecognizer) {
            guard let view = g.view else { return }
            let t = g.translation(in: view)
            switch g.state {
            case .began:
                lastPanTranslation = .zero
            case .changed:
                let dx = t.x - lastPanTranslation.x
                let dy = t.y - lastPanTranslation.y
                lastPanTranslation = t
                onPanDelta(CGSize(width: dx, height: dy))
            case .ended, .cancelled:
                lastPanTranslation = .zero
                onGestureEnded()
            default:
                break
            }
        }

        @objc func handlePinch(_ g: UIPinchGestureRecognizer) {
            guard let view = g.view else { return }
            let loc = g.location(in: view)
            switch g.state {
            case .began:
                lastPinchScale = 1.0
            case .changed:
                let factor = g.scale / max(lastPinchScale, 0.001)
                lastPinchScale = g.scale
                onPinch(factor, loc)
            case .ended, .cancelled:
                lastPinchScale = 1.0
                onGestureEnded()
            default:
                break
            }
        }

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            if g.state == .ended { onEmptyTap() }
        }
    }
}

// MARK: - Resize Handle Corners

private enum ResizeCorner: String, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight
}

// MARK: - Infinite Canvas View

struct CanvasView: View {
    @ObservedObject var store: PlayroomStore
    @Environment(\.undoManager) private var undoManager
    @Binding var viewportSize: CGSize

    let onOpenEditor: (BoardPiece) -> Void

    @State private var isDropTargeted: Bool = false
    @State private var hoveredPieceID: UUID? = nil

    // Rename alert state
    @State private var renamingPieceID: UUID? = nil
    @State private var renameText: String = ""

    // Active drag state for a piece
    @State private var draggingPieceID: UUID? = nil
    @State private var dragStartOrigin: CGPoint? = nil
    @State private var lastSnappedOrigin: CGPoint? = nil

    // Active resize state for a piece
    @State private var resizingPieceID: UUID? = nil
    @State private var resizeStartRect: CGRect? = nil
    @State private var lastSnappedRect: CGRect? = nil

    // Simultaneous SwiftUI pinch fallback when pinching over a piece
    @State private var swiftUIPinchStartZoom: CGFloat? = nil
    @State private var swiftUIPinchStartOffset: CGPoint? = nil

    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)
    private let mediumHaptic = UIImpactFeedbackGenerator(style: .medium)

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                // 1. Freeform-style dot grid background
                dotGridBackground(size: geo.size)
                    .ignoresSafeArea()

                // 2. Native pan/pinch/tap surface on empty space
                BoardGestureSurface(
                    onPanDelta: { delta in
                        store.board.offsetX += delta.width
                        store.board.offsetY += delta.height
                    },
                    onPinch: { factor, focal in
                        applyZoom(factor: factor, around: focal)
                    },
                    onGestureEnded: {
                        store.saveBoardSoon()
                    },
                    onEmptyTap: {
                        store.selectedPieceID = nil
                    }
                )

                // 3. Pieces layer
                ForEach(store.board.pieces.sorted(by: { $0.zIndex < $1.zIndex })) { piece in
                    pieceNode(piece)
                }

                // 4. Selected piece 44pt+ corner resize handles on top
                if let selected = store.selectedPiece {
                    selectionHandlesOverlay(for: selected)
                }

                // 5. Empty state hint
                if store.board.pieces.isEmpty {
                    emptyBoardHint
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }

                // 6. Drop target highlight
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                        .padding(12)
                        .allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: "canvas")
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("board-canvas")
            .clipped()
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        if swiftUIPinchStartZoom == nil {
                            swiftUIPinchStartZoom = store.board.zoom
                            swiftUIPinchStartOffset = CGPoint(x: store.board.offsetX, y: store.board.offsetY)
                        }
                        guard let baseZoom = swiftUIPinchStartZoom,
                              let baseOffset = swiftUIPinchStartOffset else { return }
                        let newZoom = min(max(baseZoom * value.magnification, 0.2), 4.0)
                        let anchor = value.startLocation
                        let worldX = (anchor.x - baseOffset.x) / baseZoom
                        let worldY = (anchor.y - baseOffset.y) / baseZoom
                        store.board.zoom = newZoom
                        store.board.offsetX = anchor.x - worldX * newZoom
                        store.board.offsetY = anchor.y - worldY * newZoom
                    }
                    .onEnded { _ in
                        swiftUIPinchStartZoom = nil
                        swiftUIPinchStartOffset = nil
                        store.saveBoardSoon()
                    }
            )
            .dropDestination(for: String.self) { items, location in
                guard let first = items.first,
                      let payload = ComponentDragPayload.decode(first),
                      let comp = store.component(sectionId: payload.sectionId, itemId: payload.itemId) else {
                    return false
                }
                let worldPoint = CGPoint(
                    x: (location.x - store.board.offsetX) / store.board.zoom,
                    y: (location.y - store.board.offsetY) / store.board.zoom
                )
                mediumHaptic.prepare()
                store.addPiece(from: comp, at: worldPoint, undoManager: undoManager)
                mediumHaptic.impactOccurred()
                return true
            } isTargeted: { targeted in
                isDropTargeted = targeted
            }
            .onAppear {
                viewportSize = geo.size
                lightHaptic.prepare()
            }
            .onChange(of: geo.size) { _, newSize in
                viewportSize = newSize
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .alert("Rename Piece", isPresented: Binding(
            get: { renamingPieceID != nil },
            set: { if !$0 { renamingPieceID = nil } }
        )) {
            TextField("Name", text: $renameText)
            Button("Save") {
                if let id = renamingPieceID {
                    store.renamePiece(id: id, to: renameText, undoManager: undoManager)
                }
                renamingPieceID = nil
            }
            Button("Cancel", role: .cancel) { renamingPieceID = nil }
        }
    }

    // MARK: - Dot Grid

    private func dotGridBackground(size: CGSize) -> some View {
        Canvas { ctx, sz in
            let step = max(12, store.board.gridSize * store.board.zoom * (store.board.zoom < 0.5 ? 2 : 1))
            let startX = store.board.offsetX.truncatingRemainder(dividingBy: step)
            let startY = store.board.offsetY.truncatingRemainder(dividingBy: step)
            let dotRadius: CGFloat = max(1.0, min(1.8, 1.3 * store.board.zoom))
            let color = Color.primary.opacity(0.14)

            var y = startY < 0 ? startY + step : startY
            while y < sz.height {
                var x = startX < 0 ? startX + step : startX
                while x < sz.width {
                    let rect = CGRect(x: x - dotRadius, y: y - dotRadius, width: dotRadius * 2, height: dotRadius * 2)
                    ctx.fill(Path(ellipseIn: rect), with: .color(color))
                    x += step
                }
                y += step
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: - Piece Node

    private func pieceNode(_ piece: BoardPiece) -> some View {
        let zoom = store.board.zoom
        let isSelected = store.selectedPieceID == piece.id
        let isHovered = hoveredPieceID == piece.id
        let isPlaying = store.playingPieceID == piece.id
        let mask: GestureMask = isPlaying ? .subviews : .all
        let screenW = piece.w * zoom
        let screenH = piece.h * zoom
        let centerX = piece.x * zoom + store.board.offsetX + screenW / 2
        let centerY = piece.y * zoom + store.board.offsetY + screenH / 2

        return ZStack(alignment: .topLeading) {
            PieceWebView(html: piece.styledHTML, css: piece.styledCSS, interactive: isPlaying)
                .frame(width: piece.w, height: piece.h)
                .scaleEffect(zoom, anchor: .center)
                .frame(width: screenW, height: screenH)
                .clipped()
                .allowsHitTesting(isPlaying)
        }
        .frame(width: screenW, height: screenH)
        .contentShape(Rectangle())
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.accentColor : (isHovered ? Color.accentColor.opacity(0.55) : .clear),
                    lineWidth: isSelected ? 2 : 1.5
                )
        )
        .overlay(alignment: .topLeading) {
            if isSelected || isHovered {
                Text(isPlaying ? "▶︎ Playing · tap the board to stop" : piece.name)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule())
                    .offset(y: -26)
                    .allowsHitTesting(false)
            }
        }
        .hoverEffect(.highlight)
        .onHover { hovering in
            if hovering {
                hoveredPieceID = piece.id
            } else if hoveredPieceID == piece.id {
                hoveredPieceID = nil
            }
        }
        .gesture(TapGesture(count: 2).onEnded {
            store.selectedPieceID = piece.id
            onOpenEditor(piece)
        }, including: mask)
        .gesture(TapGesture(count: 1).onEnded {
            store.selectedPieceID = piece.id
        }, including: mask)
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named("canvas"))
                .onChanged { value in
                    if draggingPieceID != piece.id {
                        draggingPieceID = piece.id
                        store.selectedPieceID = piece.id
                        let orig = CGPoint(x: piece.x, y: piece.y)
                        dragStartOrigin = orig
                        lastSnappedOrigin = orig
                        lightHaptic.prepare()
                    }
                    guard let start = dragStartOrigin,
                          let idx = store.board.pieces.firstIndex(where: { $0.id == piece.id }) else { return }
                    let rawX = start.x + value.translation.width / store.board.zoom
                    let rawY = start.y + value.translation.height / store.board.zoom
                    let snapped = CGPoint(x: store.snap(rawX), y: store.snap(rawY))
                    if store.board.snapToGrid, snapped != lastSnappedOrigin {
                        lightHaptic.impactOccurred(intensity: 0.65)
                        lastSnappedOrigin = snapped
                    }
                    store.board.pieces[idx].x = snapped.x
                    store.board.pieces[idx].y = snapped.y
                }
                .onEnded { _ in
                    if let start = dragStartOrigin,
                       let current = store.board.pieces.first(where: { $0.id == piece.id }) {
                        store.commitMove(id: piece.id, from: start, to: CGPoint(x: current.x, y: current.y), undoManager: undoManager)
                    }
                    draggingPieceID = nil
                    dragStartOrigin = nil
                    lastSnappedOrigin = nil
                }
        , including: mask)
        .contextMenu {
            Button {
                renamingPieceID = piece.id
                renameText = piece.name
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button {
                store.duplicatePiece(id: piece.id, undoManager: undoManager)
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            Button {
                store.bringToFront(id: piece.id, undoManager: undoManager)
            } label: {
                Label("Bring to Front", systemImage: "square.3.layers.3d.top.filled")
            }
            Button {
                onOpenEditor(piece)
            } label: {
                Label("Edit Code", systemImage: "chevron.left.forwardslash.chevron.right")
            }
            Divider()
            Button(role: .destructive) {
                store.deletePiece(id: piece.id, undoManager: undoManager)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(piece.name)
        .accessibilityIdentifier("board-piece")
        .position(x: centerX, y: centerY)
    }

    // MARK: - 44pt+ Corner Resize Handles

    private func selectionHandlesOverlay(for piece: BoardPiece) -> some View {
        let zoom = store.board.zoom
        let left = piece.x * zoom + store.board.offsetX
        let top = piece.y * zoom + store.board.offsetY
        let right = left + piece.w * zoom
        let bottom = top + piece.h * zoom

        return ZStack {
            ForEach(ResizeCorner.allCases, id: \.self) { corner in
                let pt: CGPoint = {
                    switch corner {
                    case .topLeft: return CGPoint(x: left, y: top)
                    case .topRight: return CGPoint(x: right, y: top)
                    case .bottomLeft: return CGPoint(x: left, y: bottom)
                    case .bottomRight: return CGPoint(x: right, y: bottom)
                    }
                }()
                ZStack {
                    Circle()
                        .fill(Color(uiColor: .systemBackground))
                        .frame(width: 16, height: 16)
                        .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
                    Circle()
                        .strokeBorder(Color.accentColor, lineWidth: 2.5)
                        .frame(width: 16, height: 16)
                }
                .frame(width: 48, height: 48) // >= 44pt comfortable touch target
                .contentShape(Rectangle())
                .hoverEffect(.lift)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Resize \(corner.rawValue)")
                .accessibilityIdentifier("resize-handle-\(corner.rawValue)")
                .position(pt)
                .gesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
                        .onChanged { value in
                            if resizingPieceID != piece.id {
                                resizingPieceID = piece.id
                                let rect = CGRect(x: piece.x, y: piece.y, width: piece.w, height: piece.h)
                                resizeStartRect = rect
                                lastSnappedRect = rect
                                lightHaptic.prepare()
                            }
                            guard let start = resizeStartRect,
                                  let idx = store.board.pieces.firstIndex(where: { $0.id == piece.id }) else { return }
                            let dx = value.translation.width / store.board.zoom
                            let dy = value.translation.height / store.board.zoom
                            let minW: CGFloat = 64
                            let minH: CGFloat = 48

                            var newX = start.minX
                            var newY = start.minY
                            var newW = start.width
                            var newH = start.height

                            switch corner {
                            case .bottomRight:
                                newW = max(minW, store.snap(start.width + dx))
                                newH = max(minH, store.snap(start.height + dy))
                            case .bottomLeft:
                                let targetLeft = min(start.maxX - minW, store.snap(start.minX + dx))
                                newX = targetLeft
                                newW = start.maxX - targetLeft
                                newH = max(minH, store.snap(start.height + dy))
                            case .topRight:
                                newW = max(minW, store.snap(start.width + dx))
                                let targetTop = min(start.maxY - minH, store.snap(start.minY + dy))
                                newY = targetTop
                                newH = start.maxY - targetTop
                            case .topLeft:
                                let targetLeft = min(start.maxX - minW, store.snap(start.minX + dx))
                                let targetTop = min(start.maxY - minH, store.snap(start.minY + dy))
                                newX = targetLeft
                                newW = start.maxX - targetLeft
                                newY = targetTop
                                newH = start.maxY - targetTop
                            }

                            let nextRect = CGRect(x: newX, y: newY, width: newW, height: newH)
                            if store.board.snapToGrid, nextRect != lastSnappedRect {
                                lightHaptic.impactOccurred(intensity: 0.55)
                                lastSnappedRect = nextRect
                            }
                            store.board.pieces[idx].x = newX
                            store.board.pieces[idx].y = newY
                            store.board.pieces[idx].w = newW
                            store.board.pieces[idx].h = newH
                        }
                        .onEnded { _ in
                            if let start = resizeStartRect,
                               let cur = store.board.pieces.first(where: { $0.id == piece.id }) {
                                let end = CGRect(x: cur.x, y: cur.y, width: cur.w, height: cur.h)
                                store.commitResize(id: piece.id, from: start, to: end, undoManager: undoManager)
                            }
                            resizingPieceID = nil
                            resizeStartRect = nil
                            lastSnappedRect = nil
                        }
                )
            }
        }
    }

    // MARK: - Zoom Helper

    private func applyZoom(factor: CGFloat, around focal: CGPoint) {
        let oldZoom = store.board.zoom
        let newZoom = min(max(oldZoom * factor, 0.2), 4.0)
        guard abs(newZoom - oldZoom) > 0.0001 else { return }
        let worldX = (focal.x - store.board.offsetX) / oldZoom
        let worldY = (focal.y - store.board.offsetY) / oldZoom
        store.board.zoom = newZoom
        store.board.offsetX = focal.x - worldX * newZoom
        store.board.offsetY = focal.y - worldY * newZoom
    }

    private var emptyBoardHint: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.on.square.dashed")
                .font(.system(size: 38))
                .foregroundStyle(.secondary)
            Text("Drag a component from the sidebar")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text("Pinch to zoom · Drag empty space to pan · Double-tap a piece to edit")
                .font(.subheadline)
                .foregroundStyle(.tertiary)
        }
        .padding(24)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
