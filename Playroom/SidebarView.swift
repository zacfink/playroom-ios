import SwiftUI

struct SidebarView: View {
    @ObservedObject var store: PlayroomStore
    @Environment(\.undoManager) private var undoManager

    let onAddToBoard: (ComponentItem) -> Void
    let onEditComponent: (ComponentItem) -> Void

    @State private var searchText: String = ""
    @State private var selectedCollectionID: String? = nil
    @State private var showingNewCollection: Bool = false
    @State private var newCollectionName: String = ""
    @State private var newCollectionQuery: String = ""

    private var activeCollection: SmartCollection? {
        guard let id = selectedCollectionID else { return nil }
        return store.autoCollections.first(where: { $0.id == id })
            ?? store.customCollections.first(where: { $0.id == id })
    }

    private var filteredSections: [ShelfSection] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.sections }
        return store.sections.compactMap { sec in
            let matches = sec.items.filter {
                $0.name.lowercased().contains(q)
                || sec.title.lowercased().contains(q)
                || PlayroomClassifier.kind(of: $0).lowercased().contains(q)
            }
            guard !matches.isEmpty else { return nil }
            var copy = sec
            copy.items = matches
            return copy
        }
    }

    var body: some View {
        List {
            // 1. Collections
            Section {
                if let col = activeCollection {
                    collectionDetailHeader(col)
                    let items = filteredCollectionItems(col)
                    if items.isEmpty {
                        Text("No matching components")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 10)], spacing: 10) {
                            ForEach(items) { item in
                                componentCard(item)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } else {
                    ForEach(store.autoCollections) { col in
                        collectionRow(col)
                    }
                    ForEach(store.customCollections) { col in
                        collectionRow(col)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    store.deleteCollection(id: col.id)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                    }
                    Button {
                        newCollectionName = ""
                        newCollectionQuery = ""
                        showingNewCollection = true
                    } label: {
                        Label("New Collection", systemImage: "plus.circle")
                            .frame(minHeight: 44, alignment: .leading)
                    }
                }
            } header: {
                HStack {
                    Text("Collections")
                    Spacer()
                    if activeCollection != nil {
                        Button("All") { selectedCollectionID = nil }
                            .font(.caption.weight(.semibold))
                    }
                }
            }

            // 2. Shelves & Component Thumbnails
            ForEach(filteredSections) { section in
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 10)], spacing: 10) {
                        ForEach(section.items) { item in
                            componentCard(item)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    HStack(spacing: 6) {
                        if section.isFolder {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(.tint)
                        }
                        Text(section.title)
                        Spacer()
                        Text("\(section.items.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Playroom")
        .searchable(text: $searchText, placement: .sidebar, prompt: "Search components")
        .alert("New Collection", isPresented: $showingNewCollection) {
            TextField("Name", text: $newCollectionName)
            TextField("Filter words (e.g. card, brain)", text: $newCollectionQuery)
            Button("Create") {
                let col = store.createCollection(name: newCollectionName, query: newCollectionQuery)
                selectedCollectionID = col.id
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Smart collections gather components whose name, shelf or kind matches your words.")
        }
    }

    private func collectionRow(_ col: SmartCollection) -> some View {
        Button {
            selectedCollectionID = col.id
        } label: {
            HStack {
                Image(systemName: col.isAuto ? (col.autoType == "kind" ? "square.grid.2x2" : "folder") : "sparkles")
                    .foregroundStyle(col.isAuto ? .secondary : Color.accentColor)
                    .frame(width: 22)
                Text(col.name)
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(store.items(in: col).count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func collectionDetailHeader(_ col: SmartCollection) -> some View {
        HStack {
            Button {
                selectedCollectionID = nil
            } label: {
                Label("Back", systemImage: "chevron.left")
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            Spacer()
            Text(col.name)
                .font(.headline)
            Spacer()
            if !col.isAuto {
                Button(role: .destructive) {
                    store.deleteCollection(id: col.id)
                    selectedCollectionID = nil
                } label: {
                    Image(systemName: "trash")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func filteredCollectionItems(_ col: SmartCollection) -> [ComponentItem] {
        let items = store.items(in: col)
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return items }
        return items.filter { $0.name.lowercased().contains(q) || $0.sectionTitle.lowercased().contains(q) }
    }

    private func componentCard(_ item: ComponentItem) -> some View {
        let payload = ComponentDragPayload(sectionId: item.sectionId, itemId: item.id).encodedString
        return Button {
            onAddToBoard(item)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                ComponentThumbnailView(item: item)
                Text(item.name)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                Text("\(Int(item.w))×\(Int(item.h))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(6)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.name)
        .accessibilityIdentifier("sidebar-item-\(item.id)")
        .hoverEffect(.highlight)
        .draggable(payload) {
            VStack(spacing: 4) {
                ComponentThumbnailView(item: item)
                    .frame(width: 140)
                Text(item.name)
                    .font(.caption.weight(.semibold))
            }
            .padding(8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .contextMenu {
            Button {
                onAddToBoard(item)
            } label: {
                Label("Add to Board", systemImage: "plus.rectangle.on.rectangle")
            }
            Button {
                onEditComponent(item)
            } label: {
                Label("Edit Code", systemImage: "chevron.left.forwardslash.chevron.right")
            }
            if let file = item.file {
                Divider()
                Button(role: .destructive) {
                    store.deleteComponentFile(relPath: file)
                } label: {
                    Label("Delete Component", systemImage: "trash")
                }
            }
        }
    }
}
