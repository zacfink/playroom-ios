import SwiftUI

struct SettingsSheet: View {
    @ObservedObject var store: PlayroomStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Label(store.syncStatus, systemImage: store.isOnline ? "checkmark.circle.fill" : "wifi.slash")
                            .foregroundStyle(store.isOnline ? .green : .secondary)
                        Spacer()
                        if let last = store.lastSyncDate {
                            Text(last, style: .relative)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(minHeight: 44)

                    Button {
                        let pasted = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        store.token = pasted
                        UIPasteboard.general.string = "" // never leave key on clipboard
                        Task { await store.syncNow() }
                    } label: {
                        Label("Paste Scout Token", systemImage: "key.fill")
                            .frame(minHeight: 44, alignment: .leading)
                    }

                    Text(store.token.isEmpty
                         ? "No token saved. Copy your Scout token on the Mac, then tap Paste."
                         : "Token saved in Keychain (…\(store.token.suffix(4)))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Button {
                        Task { await store.syncNow() }
                    } label: {
                        Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                            .frame(minHeight: 44, alignment: .leading)
                    }
                } header: {
                    Text("Mac Sync")
                } footer: {
                    Text("Syncs ~/Projects/playroom/components over Tailscale on foreground and every 10 seconds. Last write wins by mtime. Board layout stays local to this iPad.")
                }

                Section("Scout Server") {
                    TextField("http://your-mac.local:8090", text: $store.serverURL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .frame(minHeight: 44)
                }

                Section("Canvas & Shelves") {
                    Toggle("Auto-sort shelves", isOn: $store.autoSortEnabled)
                        .frame(minHeight: 44)
                    Toggle("Snap to grid", isOn: Binding(
                        get: { store.board.snapToGrid },
                        set: { store.board.snapToGrid = $0; store.saveBoardSoon() }
                    ))
                    .frame(minHeight: 44)
                    Picker("Grid size", selection: Binding(
                        get: { Int(store.board.gridSize) },
                        set: { store.board.gridSize = CGFloat($0); store.saveBoardSoon() }
                    )) {
                        Text("8 pt").tag(8)
                        Text("16 pt").tag(16)
                        Text("24 pt").tag(24)
                    }
                    .frame(minHeight: 44)
                }
            }
            .navigationTitle("Playroom Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
    }
}
