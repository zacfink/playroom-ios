import SwiftUI
import WebKit

/// Full-screen code + live preview editor opened on double-tap of a board piece (or Edit Code from sidebar).
struct EditorSheet: View {
    enum Target: Identifiable {
        case piece(BoardPiece)
        case component(ComponentItem)

        var id: String {
            switch self {
            case .piece(let p): return "piece-\(p.id.uuidString)"
            case .component(let c): return "comp-\(c.compositeKey)"
            }
        }
    }

    let target: Target
    let onSavePiece: (UUID, String, String, String, CGFloat, CGFloat) -> Void
    let onSaveComponentFile: (String, String, String, CGFloat, CGFloat) -> Void
    let onCreateComponent: (String, String, String, CGFloat, CGFloat) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var hSize

    @State private var name: String
    @State private var html: String
    @State private var css: String
    @State private var widthText: String
    @State private var heightText: String
    @State private var darkBackdrop: Bool = true
    @State private var activeCodeTab: Int = 0 // 0 = HTML, 1 = CSS
    @State private var compactPane: Int = 0   // 0 = Preview, 1 = Code
    @State private var previewHTML: String
    @State private var previewCSS: String
    @State private var debounceTask: Task<Void, Never>? = nil

    private var linkedFile: String? {
        switch target {
        case .piece(let p): return p.file
        case .component(let c): return c.file
        }
    }

    init(target: Target,
         onSavePiece: @escaping (UUID, String, String, String, CGFloat, CGFloat) -> Void,
         onSaveComponentFile: @escaping (String, String, String, CGFloat, CGFloat) -> Void,
         onCreateComponent: @escaping (String, String, String, CGFloat, CGFloat) -> Void) {
        self.target = target
        self.onSavePiece = onSavePiece
        self.onSaveComponentFile = onSaveComponentFile
        self.onCreateComponent = onCreateComponent
        switch target {
        case .piece(let p):
            _name = State(initialValue: p.name)
            _html = State(initialValue: p.html)
            _css = State(initialValue: p.css)
            _widthText = State(initialValue: "\(Int(round(p.w)))")
            _heightText = State(initialValue: "\(Int(round(p.h)))")
            _previewHTML = State(initialValue: p.html)
            _previewCSS = State(initialValue: p.css)
        case .component(let c):
            _name = State(initialValue: c.name)
            _html = State(initialValue: c.html)
            _css = State(initialValue: c.css)
            _widthText = State(initialValue: "\(Int(round(c.w)))")
            _heightText = State(initialValue: "\(Int(round(c.h)))")
            _previewHTML = State(initialValue: c.html)
            _previewCSS = State(initialValue: c.css)
        }
    }

    private var parsedW: CGFloat { max(64, CGFloat(Double(widthText) ?? 320)) }
    private var parsedH: CGFloat { max(48, CGFloat(Double(heightText) ?? 200)) }

    var body: some View {
        NavigationStack {
            Group {
                if hSize == .regular {
                    HStack(spacing: 0) {
                        codePane
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Divider()
                        previewPane
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    VStack(spacing: 0) {
                        Picker("Pane", selection: $compactPane) {
                            Text("Preview").tag(0)
                            Text("Code").tag(1)
                        }
                        .pickerStyle(.segmented)
                        .padding()
                        if compactPane == 0 {
                            previewPane
                        } else {
                            codePane
                        }
                    }
                }
            }
            .navigationTitle(name.isEmpty ? "Component" : name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .frame(minWidth: 44, minHeight: 44)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if linkedFile == nil {
                        Button {
                            onCreateComponent(name.isEmpty ? "component" : name, html, css, parsedW, parsedH)
                            saveAndDismiss()
                        } label: {
                            Label("Save to Components", systemImage: "folder.badge.plus")
                        }
                        .frame(minHeight: 44)
                    }
                    Button("Save") {
                        saveAndDismiss()
                    }
                    .fontWeight(.semibold)
                    .frame(minWidth: 44, minHeight: 44)
                }
            }
            .onChange(of: html) { _, _ in schedulePreviewUpdate() }
            .onChange(of: css) { _, _ in schedulePreviewUpdate() }
        }
    }

    private var codePane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                HStack(spacing: 4) {
                    Text("W").font(.caption).foregroundStyle(.secondary)
                    TextField("320", text: $widthText)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 68)
                    Text("H").font(.caption).foregroundStyle(.secondary)
                    TextField("200", text: $heightText)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 68)
                }
            }
            .padding(12)

            Picker("Language", selection: $activeCodeTab) {
                Text("HTML").tag(0)
                Text("CSS").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            Divider()

            TextEditor(text: activeCodeTab == 0 ? $html : $css)
                .font(.system(.body, design: .monospaced))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .padding(8)
        }
        .background(Color(uiColor: .systemBackground))
    }

    private var previewPane: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Live Preview", systemImage: "eye")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if let file = linkedFile {
                    Label(file, systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button {
                    darkBackdrop.toggle()
                } label: {
                    Image(systemName: darkBackdrop ? "moon.fill" : "sun.max.fill")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)

            Divider()

            ZStack {
                (darkBackdrop ? Color(red: 0.08, green: 0.085, blue: 0.095) : Color(uiColor: .secondarySystemBackground))
                ScrollView([.horizontal, .vertical]) {
                    PieceWebView(html: previewHTML, css: previewCSS)
                        .frame(width: parsedW, height: parsedH)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(.secondary.opacity(0.3), lineWidth: 1)
                        )
                        .padding(32)
                }
            }
        }
    }

    private func schedulePreviewUpdate() {
        debounceTask?.cancel()
        let nextHTML = html
        let nextCSS = css
        debounceTask = Task {
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            previewHTML = nextHTML
            previewCSS = nextCSS
        }
    }

    private func saveAndDismiss() {
        switch target {
        case .piece(let p):
            onSavePiece(p.id, name, html, css, parsedW, parsedH)
        case .component(let c):
            if let file = c.file {
                onSaveComponentFile(file, html, css, parsedW, parsedH)
            } else {
                onCreateComponent(name.isEmpty ? c.name : name, html, css, parsedW, parsedH)
            }
        }
        dismiss()
    }
}
