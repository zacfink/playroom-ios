import SwiftUI
import UIKit

// The "play" half of Playroom: restyle the selected piece live (colours, type, shape, effects), shuffle, randomize.
// A look lives on the board piece only; the component file is never touched.

struct PieceLook: Codable, Equatable {
    var font = ""            // "" = the component's own
    var scale = 1.0
    var weight = 0.0         // 0 = own
    var tracking = 0.0       // em
    var lineHeight = 0.0     // 0 = own
    var align = ""
    var upper = false
    var radius = -1.0        // -1 = own
    var padding = -1.0
    var border = 0.0
    var shadow = ""
    var opacity = 1.0
    var blur = 0.0
    var colors: [String: String] = [:]   // original hex (lowercased) -> replacement

    var css: String {
        var text: [String] = [], box: [String] = [], root: [String] = []
        if !font.isEmpty { text.append("font-family:\(font)") }
        if weight > 0 { text.append("font-weight:\(Int(weight))") }
        if tracking != 0 { text.append("letter-spacing:\(String(format: "%.3f", tracking))em") }
        if lineHeight > 0 { text.append("line-height:\(String(format: "%.2f", lineHeight))") }
        if !align.isEmpty { text.append("text-align:\(align)") }
        if upper { text.append("text-transform:uppercase") }
        if radius >= 0 { box.append("border-radius:\(Int(radius))px") }
        if padding >= 0 { box.append("padding:\(Int(padding))px") }
        if border > 0 { box.append("border:\(Int(border))px solid currentColor") }
        if let s = Self.shadows.first(where: { $0.0 == shadow }), !shadow.isEmpty { box.append("box-shadow:\(s.1)") }
        if scale != 1 { root.append("zoom:\(String(format: "%.2f", scale))") }
        if opacity < 1 { root.append("opacity:\(String(format: "%.2f", opacity))") }
        if blur > 0 { root.append("filter:blur(\(String(format: "%.1f", blur))px)") }
        func rule(_ sel: String, _ d: [String]) -> String { d.isEmpty ? "" : "\(sel){\(d.map { $0 + " !important" }.joined(separator: ";"))}\n" }
        return rule(".pr-root,.pr-root *", text) + rule(".pr-root > *", box) + rule(".pr-root", root)
    }

    /// Swap colours via placeholders, so a→b then b→c never chains.
    func recolor(_ s: String) -> String {
        guard !colors.isEmpty else { return s }
        var out = s
        let pairs = Array(colors)
        for (i, p) in pairs.enumerated() {
            out = out.replacingOccurrences(of: p.key, with: "\u{1}\(i)\u{1}", options: .caseInsensitive)
        }
        for (i, p) in pairs.enumerated() { out = out.replacingOccurrences(of: "\u{1}\(i)\u{1}", with: p.value) }
        return out
    }

    static let fonts: [(String, String)] = [
        ("Own", ""), ("System", "-apple-system,system-ui"), ("Rounded", "ui-rounded,system-ui"), ("Serif", "ui-serif,Georgia,serif"),
        ("Mono", "ui-monospace,Menlo,monospace"), ("Avenir Next", "'Avenir Next'"), ("Futura", "Futura"), ("Didot", "Didot"),
        ("Georgia", "Georgia"), ("Typewriter", "'American Typewriter'"), ("Marker", "'Marker Felt'"),
    ]
    static let shadows: [(String, String)] = [
        ("", ""), ("none", "none"), ("soft", "0 1px 2px rgba(0,0,0,.08),0 8px 24px rgba(0,0,0,.14)"),
        ("lift", "0 30px 70px -20px rgba(0,0,0,.6)"), ("glow", "0 0 0 1px rgba(143,139,255,.45),0 0 46px rgba(255,122,217,.5)"),
        ("hard", "6px 6px 0 #0a0a0a"),
    ]
    // Same palettes as the web Playroom.
    static let palettes: [(String, [String])] = [
        ("Site", ["#0a0a0a", "#ffffff", "#f5f6f7", "#5a5f66", "#e3e5e8", "#3a35ff", "#6f6bff", "#0b0c0e", "#14161a", "#f2f3f5"]),
        ("Rainbow", ["#8f8bff", "#ff7ad9", "#ffb86b"]),
        ("Brain", ["#ff8a3d", "#e2621b", "#5fd38d", "#ffb547", "#7ee0b0", "#8cc4ff", "#c3a6ff", "#ff8a7a", "#0e0d0c", "#171513", "#efeae3"]),
        ("Scout D", ["#d4d7dc", "#ffb86b", "#9aa0a8", "#6b717a", "#242830", "#c9c6ff", "#3a3550"]),
        ("Letter-dot", ["#ff4f38", "#2f855a", "#ffc363", "#f49b24", "#1a1204"]),
    ]
}

extension BoardPiece {
    /// Hex colours the component uses (ponytail: hex only; rgb()/hsl() colours aren't offered as swatches).
    var hexColors: [String] {
        let re = try! NSRegularExpression(pattern: "#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{3})(?![0-9a-zA-Z])")
        let s = css + html
        var seen: [String] = []
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            let h = String(s[Range(m.range, in: s)!]).lowercased()
            if !seen.contains(h) { seen.append(h) }
        }
        return Array(seen.prefix(12))
    }
    var styledHTML: String { look?.recolor(html) ?? html }
    var styledCSS: String { (look?.recolor(css) ?? css) + "\n" + (look?.css ?? "") }
}

extension PlayroomStore {
    func setLook(id: UUID, _ new: PieceLook?, undo old: PieceLook??, undoManager: UndoManager?) {
        guard let i = board.pieces.firstIndex(where: { $0.id == id }) else { return }
        let before = old ?? board.pieces[i].look
        board.pieces[i].look = new
        saveBoardSoon()
        guard let undoManager, before != new else { return }
        undoManager.registerUndo(withTarget: self) { $0.setLook(id: id, before, undo: nil, undoManager: undoManager) }
        undoManager.setActionName("Style")
    }
}

extension Color {
    init(hex: String) {
        var h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        let v = UInt64(h, radix: 16) ?? 0
        self.init(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
    var hex: String {
        let c = UIColor(self).resolvedColor(with: .current)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02x%02x%02x", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }
}

struct InspectorPanel: View {
    @ObservedObject var store: PlayroomStore
    @Environment(\.undoManager) private var undoManager
    @State private var dragStart: PieceLook?? = nil   // look before a slider drag, for one undo step per drag

    var body: some View {
        if let piece = store.selectedPiece {
            Form { content(piece) }
                .navigationTitle(piece.name)
        } else {
            ContentUnavailableView("Nothing selected", systemImage: "hand.tap", description: Text("Tap a piece on the board to play with it."))
        }
    }

    private func look(_ p: BoardPiece) -> PieceLook { p.look ?? PieceLook() }

    private func set(_ p: BoardPiece, _ change: (inout PieceLook) -> Void) {
        var l = look(p); change(&l)
        store.setLook(id: p.id, l == PieceLook() ? nil : l, undo: nil, undoManager: undoManager)
    }

    /// Slider binding: live while dragging, one undo step when let go.
    private func slider(_ p: BoardPiece, _ title: String, _ kp: WritableKeyPath<PieceLook, Double>, _ range: ClosedRange<Double>,
                        step: Double, fmt: @escaping (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(title); Spacer(); Text(fmt(look(p)[keyPath: kp])).foregroundStyle(.secondary).monospacedDigit() }
            Slider(value: Binding(get: { look(p)[keyPath: kp] }, set: { v in
                var l = look(p); l[keyPath: kp] = v
                store.setLook(id: p.id, l, undo: nil, undoManager: nil)
            }), in: range, step: step) { editing in
                if editing { dragStart = .some(p.look) }
                else if let start = dragStart {
                    store.setLook(id: p.id, store.selectedPiece?.look, undo: start, undoManager: undoManager)
                    dragStart = nil
                }
            }
        }
        .frame(minHeight: 44)
    }

    @ViewBuilder private func content(_ p: BoardPiece) -> some View {
        let l = look(p)
        Section {
            Button {
                store.playingPieceID = store.playingPieceID == p.id ? nil : p.id
            } label: {
                Label(store.playingPieceID == p.id ? "Stop playing" : "Play with it (tap its buttons, type in it)",
                      systemImage: store.playingPieceID == p.id ? "stop.fill" : "play.fill")
            }
            HStack {
                Button { shuffle(p) } label: { Label("Shuffle colours", systemImage: "shuffle") }
                Spacer()
                Button { randomize(p) } label: { Label("Randomize", systemImage: "dice") }
            }
            .buttonStyle(.bordered)
            if p.look != nil {
                Button("Reset to original", role: .destructive) { store.setLook(id: p.id, nil, undo: nil, undoManager: undoManager) }
            }
        }

        let originals = p.hexColors
        if !originals.isEmpty {
            Section("Colours") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 52))], spacing: 12) {
                    ForEach(originals, id: \.self) { o in
                        ColorPicker(selection: Binding(
                            get: { Color(hex: l.colors[o] ?? o) },
                            set: { c in set(p) { $0.colors[o] = c.hex == o ? nil : c.hex } }
                        ), supportsOpacity: false) { EmptyView() }
                        .labelsHidden()
                        .frame(width: 44, height: 44)
                    }
                }
                ForEach(PieceLook.palettes, id: \.0) { name, cs in
                    Button { apply(palette: cs, to: p) } label: {
                        HStack(spacing: 4) {
                            Text(name).foregroundStyle(.primary).frame(width: 80, alignment: .leading)
                            ForEach(cs.prefix(8), id: \.self) { Circle().fill(Color(hex: $0)).frame(width: 18, height: 18) }
                        }
                    }
                    .frame(minHeight: 36)
                }
            }
        }

        Section("Type") {
            Picker("Font", selection: Binding(get: { l.font }, set: { v in set(p) { $0.font = v } })) {
                ForEach(PieceLook.fonts, id: \.1) { Text($0.0).tag($0.1) }
            }
            slider(p, "Size", \.scale, 0.5...2, step: 0.05) { "\(Int($0 * 100))%" }
            slider(p, "Weight", \.weight, 0...900, step: 100) { $0 == 0 ? "Own" : "\(Int($0))" }
            slider(p, "Letter spacing", \.tracking, -0.1...0.4, step: 0.01) { String(format: "%.2f", $0) }
            slider(p, "Line height", \.lineHeight, 0...2.4, step: 0.05) { $0 == 0 ? "Own" : String(format: "%.2f", $0) }
            Picker("Align", selection: Binding(get: { l.align }, set: { v in set(p) { $0.align = v } })) {
                Text("Own").tag(""); Image(systemName: "text.alignleft").tag("left")
                Image(systemName: "text.aligncenter").tag("center"); Image(systemName: "text.alignright").tag("right")
            }
            .pickerStyle(.segmented)
            Toggle("Uppercase", isOn: Binding(get: { l.upper }, set: { v in set(p) { $0.upper = v } }))
        }

        Section("Shape") {
            slider(p, "Corners", \.radius, -1...48, step: 1) { $0 < 0 ? "Own" : "\(Int($0))" }
            slider(p, "Padding", \.padding, -1...64, step: 2) { $0 < 0 ? "Own" : "\(Int($0))" }
            slider(p, "Border", \.border, 0...8, step: 1) { "\(Int($0))" }
            Picker("Shadow", selection: Binding(get: { l.shadow }, set: { v in set(p) { $0.shadow = v } })) {
                ForEach(PieceLook.shadows, id: \.0) { Text($0.0.isEmpty ? "Own" : $0.0.capitalized).tag($0.0) }
            }
        }

        Section("Effects") {
            slider(p, "Opacity", \.opacity, 0.1...1, step: 0.05) { "\(Int($0 * 100))%" }
            slider(p, "Blur", \.blur, 0...12, step: 0.5) { String(format: "%.1f", $0) }
        }
    }

    private func apply(palette: [String], to p: BoardPiece) {
        set(p) { l in for (i, o) in p.hexColors.enumerated() { l.colors[o] = palette[i % palette.count] } }
    }

    private func shuffle(_ p: BoardPiece) {
        apply(palette: (PieceLook.palettes.randomElement()?.1 ?? []).shuffled(), to: p)
    }

    private func randomize(_ p: BoardPiece) {
        var l = PieceLook()
        let pal = (PieceLook.palettes.randomElement()?.1 ?? []).shuffled()
        for (i, o) in p.hexColors.enumerated() where !pal.isEmpty { l.colors[o] = pal[i % pal.count] }
        l.font = PieceLook.fonts.randomElement()!.1
        l.radius = [-1, 0, 6, 12, 20, 32].randomElement()!
        l.shadow = PieceLook.shadows.randomElement()!.0
        l.tracking = [0, 0, -0.02, 0.04, 0.12].randomElement()!
        l.upper = Int.random(in: 0..<4) == 0
        store.setLook(id: p.id, l, undo: nil, undoManager: undoManager)
    }
}
