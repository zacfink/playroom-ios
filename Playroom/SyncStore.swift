import Foundation
import Combine
import Security
import CoreGraphics

// MARK: - Keychain (service: playroom.scout)

enum Keychain {
    private static let baseQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "playroom.scout"
    ]

    static func read() -> String? {
        var out: AnyObject?
        var query = baseQuery
        query[kSecReturnData as String] = true
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String) {
        SecItemDelete(baseQuery as CFDictionary)
        guard !value.isEmpty else { return }
        var add = baseQuery
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}

// MARK: - Sync Metadata

private struct SyncMeta: Codable {
    var knownRemoteMtimes: [String: Double] = [:]
    var deletedLocally: [String: Double] = [:]
}

private struct RemoteComponentEntry: Codable {
    let name: String
    let mtime: Double
}

private struct PutComponentResponse: Codable {
    let ok: Bool
    let name: String
    let mtime: Double
}

// MARK: - Bundled Shelf Decoding

private struct BundledShelfFile: Codable {
    let name: String?
    let sections: [BundledSection]?
}

private struct BundledSection: Codable {
    let id: String
    let title: String?
    let css: String?
    let items: [BundledItem]?
}

private struct BundledItem: Codable {
    let id: String
    let name: String
    let w: Double?
    let h: Double?
    let html: String
}

// MARK: - PlayroomStore

@MainActor
final class PlayroomStore: ObservableObject {
    // Settings
    @Published var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: "playroom.server") }
    }
    @Published var token: String {
        didSet { Keychain.write(token) }
    }
    @Published var autoSortEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoSortEnabled, forKey: "playroom.autosort")
            rebuildSections()
        }
    }

    // Sync state
    @Published var syncStatus: String = "Offline"
    @Published var isOnline: Bool = false
    @Published var lastSyncDate: Date? = nil
    private var isSyncing: Bool = false
    private var syncTimerTask: Task<Void, Never>? = nil

    // Content
    @Published var sections: [ShelfSection] = []
    @Published var customCollections: [SmartCollection] = []
    @Published var board: BoardState = BoardState()
    @Published var selectedPieceID: UUID? = nil {
        didSet { if selectedPieceID != playingPieceID { playingPieceID = nil } }
    }
    /// The piece that takes touches itself (buttons, inputs) instead of being dragged.
    @Published var playingPieceID: UUID? = nil

    // Internal storage
    private var bundledSections: [ShelfSection] = []
    private var folderSections: [ShelfSection] = []
    private var syncMeta: SyncMeta = SyncMeta()
    private var saveBoardTask: Task<Void, Never>? = nil

    private let fm = FileManager.default
    private let docsURL: URL
    private let componentsDir: URL
    private let boardFileURL: URL
    private let collectionsFileURL: URL
    private let syncMetaFileURL: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.docsURL = docs
        self.componentsDir = docs.appendingPathComponent("components", isDirectory: true)
        self.boardFileURL = docs.appendingPathComponent("board.json")
        self.collectionsFileURL = docs.appendingPathComponent("collections.json")
        self.syncMetaFileURL = docs.appendingPathComponent("sync-meta.json")

        self.serverURL = UserDefaults.standard.string(forKey: "playroom.server") ?? ""
        self.token = Keychain.read() ?? UserDefaults.standard.string(forKey: "scoutToken") ?? ""
        if UserDefaults.standard.object(forKey: "playroom.autosort") == nil {
            self.autoSortEnabled = true
        } else {
            self.autoSortEnabled = UserDefaults.standard.bool(forKey: "playroom.autosort")
        }

        try? fm.createDirectory(at: componentsDir, withIntermediateDirectories: true)
        loadSyncMeta()
        loadBoard()
        loadCollections()
        loadBundledShelves()
        seedBundledComponentsIfEmpty()
        reloadFolderSections()
        rebuildSections()
    }

    // MARK: - Computed

    var autoCollections: [SmartCollection] {
        PlayroomClassifier.autoCollections(from: sections)
    }

    var selectedPiece: BoardPiece? {
        guard let id = selectedPieceID else { return nil }
        return board.pieces.first(where: { $0.id == id })
    }

    func component(sectionId: String, itemId: String) -> ComponentItem? {
        sections.first(where: { $0.id == sectionId })?.items.first(where: { $0.id == itemId })
    }

    func items(in collection: SmartCollection) -> [ComponentItem] {
        PlayroomClassifier.items(in: collection, from: sections)
    }

    // MARK: - Local Persistence

    private func loadBoard() {
        guard let data = try? Data(contentsOf: boardFileURL),
              let decoded = try? JSONDecoder().decode(BoardState.self, from: data) else { return }
        board = decoded
    }

    func saveBoardSoon() {
        saveBoardTask?.cancel()
        let snapshot = board
        let url = boardFileURL
        saveBoardTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func loadCollections() {
        guard let data = try? Data(contentsOf: collectionsFileURL),
              let decoded = try? JSONDecoder().decode([SmartCollection].self, from: data) else { return }
        customCollections = decoded
    }

    func saveCollections() {
        if let data = try? JSONEncoder().encode(customCollections) {
            try? data.write(to: collectionsFileURL, options: .atomic)
        }
    }

    private func loadSyncMeta() {
        guard let data = try? Data(contentsOf: syncMetaFileURL),
              let decoded = try? JSONDecoder().decode(SyncMeta.self, from: data) else { return }
        syncMeta = decoded
    }

    private func saveSyncMeta() {
        if let data = try? JSONEncoder().encode(syncMeta) {
            try? data.write(to: syncMetaFileURL, options: .atomic)
        }
    }

    // MARK: - Bundled Shelves & Seed Components

    private func loadBundledShelves() {
        guard let url = Bundle.main.url(forResource: "shelves", withExtension: "json", subdirectory: "Web"),
              let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode([String: BundledShelfFile].self, from: data) else {
            bundledSections = []
            return
        }
        var out: [ShelfSection] = []
        for key in dict.keys.sorted() {
            guard let file = dict[key], let secs = file.sections else { continue }
            for sec in secs {
                let title = String((sec.title ?? file.name ?? key).prefix(60))
                let css = sec.css ?? ""
                let items: [ComponentItem] = (sec.items ?? []).map { it in
                    ComponentItem(
                        id: it.id,
                        name: String(it.name.prefix(60)),
                        w: CGFloat(max(40, it.w ?? 320)),
                        h: CGFloat(max(32, it.h ?? 180)),
                        html: it.html,
                        css: css,
                        sectionId: sec.id,
                        sectionTitle: title,
                        file: nil,
                        isFolder: false,
                        mtime: nil
                    )
                }
                if !items.isEmpty {
                    out.append(ShelfSection(id: sec.id, title: title, css: css, isFolder: false, dir: nil, items: items))
                }
            }
        }
        bundledSections = out
    }

    private func seedBundledComponentsIfEmpty() {
        let existing = localComponentFiles()
        guard existing.isEmpty else { return }
        guard let url = Bundle.main.url(forResource: "bundled-components", withExtension: "json", subdirectory: "Web"),
              let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        for (rel, content) in dict {
            guard let dest = localFileURL(for: rel) else { continue }
            try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(content.utf8).write(to: dest, options: .atomic)
            // Oldest possible date, so the Mac's copy always wins the first sync (a starter file never overwrites real edits).
            try? fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: dest.path)
        }
    }

    // MARK: - Local Components Folder (mirrors mac/main.swift Folder enum)

    func localFileURL(for relPath: String) -> URL? {
        let parts = relPath.split(separator: "/").map(String.init)
        guard !parts.isEmpty,
              !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.hasPrefix(".") }),
              let last = parts.last, last.lowercased().hasSuffix(".html") else {
            return nil
        }
        let target = parts.reduce(componentsDir) { $0.appendingPathComponent($1) }.standardizedFileURL
        let root = componentsDir.standardizedFileURL
        guard target.path.hasPrefix(root.path + "/") else { return nil }
        return target
    }

    private func localComponentFiles() -> [(rel: String, url: URL, mtime: Double)] {
        guard let e = fm.enumerator(
            at: componentsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        let rootPath = componentsDir.standardizedFileURL.path + "/"
        var result: [(String, URL, Double)] = []
        for case let url as URL in e {
            guard url.pathExtension.lowercased() == "html" else { continue }
            let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard vals?.isRegularFile == true else { continue }
            let std = url.standardizedFileURL
            guard std.path.hasPrefix(rootPath) else { continue }
            let rel = String(std.path.dropFirst(rootPath.count))
            let mtime = vals?.contentModificationDate?.timeIntervalSince1970 ?? 0
            result.append((rel, std, mtime))
        }
        return result.sorted { $0.0 < $1.0 }
    }

    func reloadFolderSections() {
        var grouped: [String: (css: String, items: [ComponentItem])] = [:]
        for (rel, url, mtime) in localComponentFiles() {
            guard let raw = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let parsed = ComponentFileParser.parse(html: raw, file: rel, mtime: mtime)
            let key = parsed.dir
            let secId = "folder-" + (key.isEmpty ? "components" : key.lowercased().replacingOccurrences(of: "/", with: "-"))
            let secTitle = "Components" + (key.isEmpty ? "" : " · \(key)")
            let item = ComponentItem(
                id: PlayroomClassifier.slug(parsed.name),
                name: parsed.name,
                w: parsed.w,
                h: parsed.h,
                html: parsed.body,
                css: parsed.css,
                sectionId: secId,
                sectionTitle: secTitle,
                file: rel,
                isFolder: true,
                mtime: mtime
            )
            var entry = grouped[key] ?? (css: "", items: [])
            if !parsed.css.isEmpty { entry.css += parsed.css + "\n" }
            entry.items.append(item)
            grouped[key] = entry
        }
        folderSections = grouped.keys.sorted().map { key in
            let secId = "folder-" + (key.isEmpty ? "components" : key.lowercased().replacingOccurrences(of: "/", with: "-"))
            let secTitle = "Components" + (key.isEmpty ? "" : " · \(key)")
            let entry = grouped[key]!
            return ShelfSection(id: secId, title: secTitle, css: entry.css, isFolder: true, dir: key, items: entry.items)
        }
    }

    func rebuildSections() {
        let combined = folderSections + bundledSections
        sections = autoSortEnabled ? PlayroomClassifier.autoSort(combined) : combined
    }

    // MARK: - Component File CRUD (local + push to Scout)

    @discardableResult
    func saveComponentFile(relPath: String, body: String, css: String, w: CGFloat, h: CGFloat) -> ComponentItem? {
        guard let dest = localFileURL(for: relPath) else { return nil }
        let content = ComponentFileParser.serialize(body: body, css: css, w: w, h: h)
        try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(content.utf8).write(to: dest, options: .atomic)
        syncMeta.deletedLocally.removeValue(forKey: relPath)
        saveSyncMeta()
        reloadFolderSections()
        rebuildSections()

        // Update any board pieces referencing this file
        for idx in board.pieces.indices where board.pieces[idx].file == relPath {
            board.pieces[idx].html = body
            board.pieces[idx].css = css
        }
        saveBoardSoon()

        Task { await pushComponent(relPath: relPath, content: content) }
        return folderSections.flatMap(\.items).first(where: { $0.file == relPath })
    }

    func createNewComponent(name: String, folder: String = "", w: CGFloat = 320, h: CGFloat = 180, html: String? = nil, css: String? = nil) -> ComponentItem? {
        let cleanSlug = PlayroomClassifier.slug(name).isEmpty ? "component-\(Int(Date().timeIntervalSince1970))" : PlayroomClassifier.slug(name)
        let prefix = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        var rel = (prefix.isEmpty ? "" : "\(prefix)/") + "\(cleanSlug).html"
        var n = 2
        while let u = localFileURL(for: rel), fm.fileExists(atPath: u.path) {
            rel = (prefix.isEmpty ? "" : "\(prefix)/") + "\(cleanSlug)-\(n).html"
            n += 1
        }
        let defaultCss = css ?? """
        .card {
          width: 100%; height: 100%; padding: 20px; border-radius: 18px;
          background: #17181d; color: #f4f5f7;
          display: flex; flex-direction: column; justify-content: space-between;
          border: 1px solid rgba(255,255,255,0.09);
        }
        .card h3 { margin: 0; font-size: 18px; font-weight: 600; }
        .card p { margin: 6px 0 0; font-size: 13px; color: #9ea4b0; }
        """
        let defaultBody = html ?? """
        <div class="card">
          <div>
            <h3>\(name)</h3>
            <p>Double-tap to edit HTML & CSS.</p>
          </div>
        </div>
        """
        return saveComponentFile(relPath: rel, body: defaultBody, css: defaultCss, w: w, h: h)
    }

    func deleteComponentFile(relPath: String) {
        guard let dest = localFileURL(for: relPath) else { return }
        try? fm.removeItem(at: dest)
        syncMeta.deletedLocally[relPath] = Date().timeIntervalSince1970
        syncMeta.knownRemoteMtimes.removeValue(forKey: relPath)
        saveSyncMeta()
        reloadFolderSections()
        rebuildSections()
        Task { await deleteRemoteComponent(relPath: relPath) }
    }

    // MARK: - Sync Loop (foreground + every 10s, last-write-wins by mtime)

    func startSyncLoop() {
        syncTimerTask?.cancel()
        syncTimerTask = Task {
            await syncNow()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { break }
                await syncNow()
            }
        }
    }

    func stopSyncLoop() {
        syncTimerTask?.cancel()
        syncTimerTask = nil
    }

    func syncNow() async {
        guard !isSyncing else { return }
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            syncStatus = "No token"
            isOnline = false
            return
        }
        guard let listURL = URL(string: serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/components") else {
            syncStatus = "Bad URL"
            isOnline = false
            return
        }

        isSyncing = true
        defer { isSyncing = false }

        var req = URLRequest(url: listURL, timeoutInterval: 5)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                syncStatus = code == 401 ? "Bad token" : "Offline"
                isOnline = false
                return
            }
            let remoteList = try JSONDecoder().decode([RemoteComponentEntry].self, from: data)
            let remoteByName = Dictionary(uniqueKeysWithValues: remoteList.map { ($0.name, $0.mtime) })
            let localByName = Dictionary(uniqueKeysWithValues: localComponentFiles().map { ($0.rel, $0) })

            var changed = false
            let tolerance = 0.5

            // 1. Handle remote files
            for (name, remoteMtime) in remoteByName {
                if let deletedAt = syncMeta.deletedLocally[name] {
                    if remoteMtime <= deletedAt + tolerance {
                        // Local delete is newer -> delete on remote
                        await deleteRemoteComponent(relPath: name)
                        continue
                    } else {
                        // Remote was recreated/edited more recently -> resurrect
                        syncMeta.deletedLocally.removeValue(forKey: name)
                    }
                }
                if let local = localByName[name] {
                    if remoteMtime > local.mtime + tolerance {
                        if await pullComponent(relPath: name, expectedMtime: remoteMtime) { changed = true }
                    } else if local.mtime > remoteMtime + tolerance {
                        if let raw = try? String(contentsOf: local.url, encoding: .utf8) {
                            await pushComponent(relPath: name, content: raw)
                        }
                    } else {
                        syncMeta.knownRemoteMtimes[name] = remoteMtime
                    }
                } else {
                    // Only on remote -> pull
                    if await pullComponent(relPath: name, expectedMtime: remoteMtime) { changed = true }
                }
            }

            // 2. Handle local-only files
            for (name, local) in localByName where remoteByName[name] == nil {
                if syncMeta.knownRemoteMtimes[name] != nil {
                    // Was previously synced and disappeared on Mac -> remove locally
                    try? fm.removeItem(at: local.url)
                    syncMeta.knownRemoteMtimes.removeValue(forKey: name)
                    changed = true
                } else {
                    // Created locally offline -> push to Mac
                    if let raw = try? String(contentsOf: local.url, encoding: .utf8) {
                        await pushComponent(relPath: name, content: raw)
                    }
                }
            }

            // Prune tombstones that are gone from remote
            for name in Array(syncMeta.deletedLocally.keys) where remoteByName[name] == nil {
                syncMeta.deletedLocally.removeValue(forKey: name)
            }

            saveSyncMeta()
            if changed {
                reloadFolderSections()
                rebuildSections()
            }
            isOnline = true
            lastSyncDate = Date()
            syncStatus = "Synced"
        } catch {
            isOnline = false
            syncStatus = "Offline"
        }
    }

    private func componentEndpointURL(relPath: String) -> URL? {
        let base = serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encoded = relPath.split(separator: "/").map {
            String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0)
        }.joined(separator: "/")
        return URL(string: "\(base)/components/\(encoded)")
    }

    private func pullComponent(relPath: String, expectedMtime: Double) async -> Bool {
        guard let url = componentEndpointURL(relPath: relPath),
              let dest = localFileURL(for: relPath) else { return false }
        var req = URLRequest(url: url, timeoutInterval: 6)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return false }
        try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try data.write(to: dest, options: .atomic)
            let mtime = Double(http.value(forHTTPHeaderField: "X-Mtime") ?? "") ?? expectedMtime
            try? fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: mtime)], ofItemAtPath: dest.path)
            syncMeta.knownRemoteMtimes[relPath] = mtime
            return true
        } catch {
            return false
        }
    }

    private func pushComponent(relPath: String, content: String) async {
        guard !token.isEmpty, let url = componentEndpointURL(relPath: relPath) else { return }
        var req = URLRequest(url: url, timeoutInterval: 6)
        req.httpMethod = "PUT"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("text/html; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(content.utf8)
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let res = try? JSONDecoder().decode(PutComponentResponse.self, from: data) else { return }
        if let dest = localFileURL(for: relPath) {
            try? fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: res.mtime)], ofItemAtPath: dest.path)
        }
        syncMeta.knownRemoteMtimes[relPath] = res.mtime
        saveSyncMeta()
    }

    private func deleteRemoteComponent(relPath: String) async {
        guard !token.isEmpty, let url = componentEndpointURL(relPath: relPath) else { return }
        var req = URLRequest(url: url, timeoutInterval: 6)
        req.httpMethod = "DELETE"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        _ = try? await URLSession.shared.data(for: req)
    }

    // MARK: - Board Mutations (with UndoManager support)

    func snap(_ value: CGFloat) -> CGFloat {
        guard board.snapToGrid, board.gridSize > 1 else { return value }
        return (value / board.gridSize).rounded() * board.gridSize
    }

    private func nextZIndex() -> Double {
        (board.pieces.map(\.zIndex).max() ?? 0) + 1
    }

    @discardableResult
    func addPiece(from item: ComponentItem, at worldPoint: CGPoint, undoManager: UndoManager?) -> BoardPiece {
        let x = snap(worldPoint.x - item.w / 2)
        let y = snap(worldPoint.y - item.h / 2)
        let piece = BoardPiece(
            id: UUID(),
            name: item.name,
            html: item.html,
            css: item.css,
            sectionId: item.sectionId,
            file: item.file,
            x: x, y: y, w: item.w, h: item.h,
            zIndex: nextZIndex()
        )
        insertPiece(piece, undoManager: undoManager, actionName: "Add \(piece.name)")
        return piece
    }

    private func insertPiece(_ piece: BoardPiece, undoManager: UndoManager?, actionName: String) {
        board.pieces.append(piece)
        selectedPieceID = piece.id
        saveBoardSoon()
        undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.removePiece(id: piece.id, undoManager: undoManager, actionName: actionName)
            }
        }
        undoManager?.setActionName(actionName)
    }

    private func removePiece(id: UUID, undoManager: UndoManager?, actionName: String) {
        guard let idx = board.pieces.firstIndex(where: { $0.id == id }) else { return }
        let removed = board.pieces.remove(at: idx)
        if selectedPieceID == id { selectedPieceID = nil }
        saveBoardSoon()
        undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.insertPiece(removed, undoManager: undoManager, actionName: actionName)
            }
        }
        undoManager?.setActionName(actionName)
    }

    func deletePiece(id: UUID, undoManager: UndoManager?) {
        let name = board.pieces.first(where: { $0.id == id })?.name ?? "Piece"
        removePiece(id: id, undoManager: undoManager, actionName: "Delete \(name)")
    }

    func commitMove(id: UUID, from oldOrigin: CGPoint, to newOrigin: CGPoint, undoManager: UndoManager?) {
        guard oldOrigin != newOrigin,
              let idx = board.pieces.firstIndex(where: { $0.id == id }) else { return }
        board.pieces[idx].x = newOrigin.x
        board.pieces[idx].y = newOrigin.y
        saveBoardSoon()
        undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.commitMove(id: id, from: newOrigin, to: oldOrigin, undoManager: undoManager)
            }
        }
        undoManager?.setActionName("Move Piece")
    }

    func commitResize(id: UUID, from oldRect: CGRect, to newRect: CGRect, undoManager: UndoManager?) {
        guard oldRect != newRect,
              let idx = board.pieces.firstIndex(where: { $0.id == id }) else { return }
        board.pieces[idx].x = newRect.origin.x
        board.pieces[idx].y = newRect.origin.y
        board.pieces[idx].w = newRect.width
        board.pieces[idx].h = newRect.height
        saveBoardSoon()
        undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.commitResize(id: id, from: newRect, to: oldRect, undoManager: undoManager)
            }
        }
        undoManager?.setActionName("Resize Piece")
    }

    func renamePiece(id: UUID, to newName: String, undoManager: UndoManager?) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = board.pieces.firstIndex(where: { $0.id == id }) else { return }
        let oldName = board.pieces[idx].name
        guard oldName != trimmed else { return }
        board.pieces[idx].name = trimmed
        saveBoardSoon()
        undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.renamePiece(id: id, to: oldName, undoManager: undoManager)
            }
        }
        undoManager?.setActionName("Rename Piece")
    }

    func duplicatePiece(id: UUID, undoManager: UndoManager?) {
        guard let original = board.pieces.first(where: { $0.id == id }) else { return }
        var copy = original
        copy.id = UUID()
        copy.x = snap(original.x + 24)
        copy.y = snap(original.y + 24)
        copy.zIndex = nextZIndex()
        insertPiece(copy, undoManager: undoManager, actionName: "Duplicate \(original.name)")
    }

    func bringToFront(id: UUID, undoManager: UndoManager?) {
        guard let idx = board.pieces.firstIndex(where: { $0.id == id }) else { return }
        let oldZ = board.pieces[idx].zIndex
        let newZ = nextZIndex()
        setZIndex(id: id, from: oldZ, to: newZ, undoManager: undoManager)
    }

    private func setZIndex(id: UUID, from oldZ: Double, to newZ: Double, undoManager: UndoManager?) {
        guard let idx = board.pieces.firstIndex(where: { $0.id == id }) else { return }
        board.pieces[idx].zIndex = newZ
        saveBoardSoon()
        undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.setZIndex(id: id, from: newZ, to: oldZ, undoManager: undoManager)
            }
        }
        undoManager?.setActionName("Bring to Front")
    }

    func updatePieceContent(id: UUID, name: String, html: String, css: String, w: CGFloat, h: CGFloat, undoManager: UndoManager?) {
        guard let idx = board.pieces.firstIndex(where: { $0.id == id }) else { return }
        let old = board.pieces[idx]
        var updated = old
        updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? old.name : name
        updated.html = html
        updated.css = css
        updated.w = max(48, w)
        updated.h = max(36, h)
        applyPieceSnapshot(id: id, from: old, to: updated, undoManager: undoManager)
        if let rel = updated.file {
            saveComponentFile(relPath: rel, body: updated.html, css: updated.css, w: updated.w, h: updated.h)
        }
    }

    private func applyPieceSnapshot(id: UUID, from old: BoardPiece, to new: BoardPiece, undoManager: UndoManager?) {
        guard let idx = board.pieces.firstIndex(where: { $0.id == id }) else { return }
        board.pieces[idx] = new
        saveBoardSoon()
        undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.applyPieceSnapshot(id: id, from: new, to: old, undoManager: undoManager)
            }
        }
        undoManager?.setActionName("Edit Piece")
    }

    func clearBoard(undoManager: UndoManager?) {
        guard !board.pieces.isEmpty else { return }
        let previous = board.pieces
        replaceAllPieces(from: previous, to: [], undoManager: undoManager)
    }

    private func replaceAllPieces(from old: [BoardPiece], to new: [BoardPiece], undoManager: UndoManager?) {
        board.pieces = new
        selectedPieceID = nil
        saveBoardSoon()
        undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.replaceAllPieces(from: new, to: old, undoManager: undoManager)
            }
        }
        undoManager?.setActionName("Clear Board")
    }

    func fitCanvas(viewportSize: CGSize) {
        guard !board.pieces.isEmpty else {
            board.zoom = 1.0
            board.offsetX = 120
            board.offsetY = 100
            saveBoardSoon()
            return
        }
        let minX = board.pieces.map(\.x).min() ?? 0
        let minY = board.pieces.map(\.y).min() ?? 0
        let maxX = board.pieces.map { $0.x + $0.w }.max() ?? 400
        let maxY = board.pieces.map { $0.y + $0.h }.max() ?? 300
        let pad: CGFloat = 80
        let contentW = max(100, maxX - minX)
        let contentH = max(100, maxY - minY)
        let availW = max(200, viewportSize.width - pad * 2)
        let availH = max(200, viewportSize.height - pad * 2)
        let z = min(max(min(availW / contentW, availH / contentH), 0.25), 1.5)
        board.zoom = z
        board.offsetX = (viewportSize.width - contentW * z) / 2 - minX * z
        board.offsetY = (viewportSize.height - contentH * z) / 2 - minY * z
        saveBoardSoon()
    }

    // MARK: - Custom Collections

    func createCollection(name: String, query: String) -> SmartCollection {
        let c = SmartCollection(
            id: "col-\(UUID().uuidString.prefix(8))",
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Collection \(customCollections.count + 1)" : name,
            query: query
        )
        customCollections.append(c)
        saveCollections()
        return c
    }

    func deleteCollection(id: String) {
        customCollections.removeAll { $0.id == id }
        saveCollections()
    }
}
