import SwiftUI

@main
struct PlayroomApp: App {
    @StateObject private var store = PlayroomStore()

    var body: some Scene {
        WindowGroup {
            RootView(store: store)
        }
    }
}

struct RootView: View {
    @ObservedObject var store: PlayroomStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.undoManager) private var undoManager

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var viewportSize: CGSize = CGSize(width: 900, height: 700)
    @State private var editorTarget: EditorSheet.Target? = nil
    @State private var showingDrift: Bool = false
    @State private var showingInspector: Bool = true
    @State private var showingSettings: Bool = false
    @State private var showingNewComponentAlert: Bool = false
    @State private var newComponentName: String = ""

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(
                store: store,
                onAddToBoard: { item in
                    let centerWorld = CGPoint(
                        x: (viewportSize.width / 2 - store.board.offsetX) / store.board.zoom,
                        y: (viewportSize.height / 2 - store.board.offsetY) / store.board.zoom
                    )
                    store.addPiece(from: item, at: centerWorld, undoManager: undoManager)
                },
                onEditComponent: { item in
                    editorTarget = .component(item)
                }
            )
            .navigationSplitViewColumnWidth(min: 270, ideal: 310, max: 380)
        } detail: {
            CanvasView(
                store: store,
                viewportSize: $viewportSize,
                onOpenEditor: { piece in
                    editorTarget = .piece(piece)
                }
            )
            .navigationTitle("Board")
            .navigationBarTitleDisplayMode(.inline)
            .inspector(isPresented: $showingInspector) {
                InspectorPanel(store: store)
                    .inspectorColumnWidth(min: 280, ideal: 320, max: 400)
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button {
                        undoManager?.undo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .disabled(!(undoManager?.canUndo ?? false))
                    .accessibilityLabel("Undo")
                    .accessibilityIdentifier("undo-button")

                    Button {
                        undoManager?.redo()
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .disabled(!(undoManager?.canRedo ?? false))
                    .accessibilityLabel("Redo")
                    .accessibilityIdentifier("redo-button")
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showingInspector.toggle()
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Style")
                    Button {
                        store.board.snapToGrid.toggle()
                        store.saveBoardSoon()
                    } label: {
                        Image(systemName: store.board.snapToGrid ? "grid" : "grid.circle")
                            .foregroundStyle(store.board.snapToGrid ? Color.accentColor : Color.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Toggle Grid Snap")

                    Menu {
                        Button {
                            zoomBy(1.25)
                        } label: {
                            Label("Zoom In", systemImage: "plus.magnifyingglass")
                        }
                        Button {
                            zoomBy(0.8)
                        } label: {
                            Label("Zoom Out", systemImage: "minus.magnifyingglass")
                        }
                        Button {
                            store.board.zoom = 1.0
                            store.saveBoardSoon()
                        } label: {
                            Label("Actual Size (100%)", systemImage: "1.magnifyingglass")
                        }
                        Button {
                            store.fitCanvas(viewportSize: viewportSize)
                        } label: {
                            Label("Fit to Screen", systemImage: "arrow.up.left.and.arrow.down.right")
                        }
                        if !store.board.pieces.isEmpty {
                            Divider()
                            Button(role: .destructive) {
                                store.clearBoard(undoManager: undoManager)
                            } label: {
                                Label("Clear Board", systemImage: "trash")
                            }
                        }
                    } label: {
                        Text("\(Int(round(store.board.zoom * 100)))%")
                            .font(.subheadline.monospacedDigit().weight(.medium))
                            .frame(minWidth: 52, minHeight: 44)
                    }
                    .accessibilityIdentifier("zoom-menu")

                    Button {
                        newComponentName = ""
                        showingNewComponentAlert = true
                    } label: {
                        Image(systemName: "plus")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("New Component")

                    Button {
                        showingDrift = true
                    } label: {
                        Image(systemName: "swatchpalette")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Drift Report")

                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: store.isOnline ? "dot.radiowaves.left.and.right" : "gearshape")
                            .foregroundStyle(store.isOnline ? .green : .primary)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Settings")
                }
            }
        }
        .background(
            SnapshotRendererHost()
                .frame(width: 1, height: 1)
                .opacity(0.001)
                .allowsHitTesting(false)
        )
        .fullScreenCover(item: $editorTarget) { target in
            EditorSheet(
                target: target,
                onSavePiece: { id, name, html, css, w, h in
                    store.updatePieceContent(id: id, name: name, html: html, css: css, w: w, h: h, undoManager: undoManager)
                },
                onSaveComponentFile: { rel, html, css, w, h in
                    store.saveComponentFile(relPath: rel, body: html, css: css, w: w, h: h)
                },
                onCreateComponent: { name, html, css, w, h in
                    _ = store.createNewComponent(name: name, w: w, h: h, html: html, css: css)
                }
            )
        }
        .sheet(isPresented: $showingDrift) {
            DriftReportSheet(sections: store.sections)
        }
        .sheet(isPresented: $showingSettings) {
            SettingsSheet(store: store)
        }
        .alert("New Component", isPresented: $showingNewComponentAlert) {
            TextField("Component name", text: $newComponentName)
            Button("Create") {
                let title = newComponentName.trimmingCharacters(in: .whitespacesAndNewlines)
                if let item = store.createNewComponent(name: title.isEmpty ? "Untitled Card" : title) {
                    editorTarget = .component(item)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Creates a synced .html component in Playroom's components folder.")
        }
        .onAppear {
            store.startSyncLoop()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.startSyncLoop()
            } else if phase == .background {
                store.stopSyncLoop()
            }
        }
    }

    private func zoomBy(_ factor: CGFloat) {
        let oldZoom = store.board.zoom
        let newZoom = min(max(oldZoom * factor, 0.2), 4.0)
        let cx = viewportSize.width / 2
        let cy = viewportSize.height / 2
        let wx = (cx - store.board.offsetX) / oldZoom
        let wy = (cy - store.board.offsetY) / oldZoom
        store.board.zoom = newZoom
        store.board.offsetX = cx - wx * newZoom
        store.board.offsetY = cy - wy * newZoom
        store.saveBoardSoon()
    }
}
