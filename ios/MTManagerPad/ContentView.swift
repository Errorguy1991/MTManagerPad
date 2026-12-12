import SwiftUI

enum ActiveSheet: Identifiable {
    case textEditor(URL)
    case hexViewer(URL)
    case zipBrowser(URL, destination: URL)
    case sqliteViewer(URL)
    case properties(FileEntry)
    case importPicker(destination: URL)

    var id: String {
        switch self {
        case .textEditor(let u): return "txt-\(u.path)"
        case .hexViewer(let u): return "hex-\(u.path)"
        case .zipBrowser(let u, _): return "zip-\(u.path)"
        case .sqliteViewer(let u): return "db-\(u.path)"
        case .properties(let e): return "prop-\(e.url.path)"
        case .importPicker(let d): return "imp-\(d.path)"
        }
    }
}

struct ContentView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @StateObject private var controller = DualPaneController()

    @State private var activeSheet: ActiveSheet?
    @State private var showNewFolderPrompt = false
    @State private var showNewFilePrompt = false
    @State private var showRenamePrompt = false
    @State private var showZipPrompt = false
    @State private var promptInput = ""
    @State private var renameTarget: URL?

    private let teal = Color(red: 0, green: 150/255, blue: 136/255)
    private let bgDark = Color(red: 18/255, green: 20/255, blue: 25/255)

    var body: some View {
        VStack(spacing: 0) {
            // Top MT Manager Teal Header
            topHeaderBar

            // Dual Pane Body
            if sizeClass == .regular {
                HStack(spacing: 1) {
                    PaneView(
                        pane: controller.leftPane,
                        side: .left,
                        isActive: controller.activeSide == .left,
                        teal: teal,
                        onActivate: { controller.activeSide = .left },
                        onOpenEntry: { openEntry($0, from: .left) },
                        onProperties: { activeSheet = .properties($0) },
                        onOpenHex: { activeSheet = .hexViewer($0.url) }
                    )
                    Rectangle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 1)
                    PaneView(
                        pane: controller.rightPane,
                        side: .right,
                        isActive: controller.activeSide == .right,
                        teal: teal,
                        onActivate: { controller.activeSide = .right },
                        onOpenEntry: { openEntry($0, from: .right) },
                        onProperties: { activeSheet = .properties($0) },
                        onOpenHex: { activeSheet = .hexViewer($0.url) }
                    )
                }
            } else {
                // iPhone: Switch between Left & Right panes
                VStack(spacing: 0) {
                    Picker("Pane", selection: $controller.activeSide) {
                        Text("Left: \(controller.leftPane.currentURL.lastPathComponent)").tag(PaneSide.left)
                        Text("Right: \(controller.rightPane.currentURL.lastPathComponent)").tag(PaneSide.right)
                    }
                    .pickerStyle(.segmented)
                    .padding(8)
                    .background(bgDark)

                    if controller.activeSide == .left {
                        PaneView(
                            pane: controller.leftPane,
                            side: .left,
                            isActive: true,
                            teal: teal,
                            onActivate: {},
                            onOpenEntry: { openEntry($0, from: .left) },
                            onProperties: { activeSheet = .properties($0) },
                            onOpenHex: { activeSheet = .hexViewer($0.url) }
                        )
                    } else {
                        PaneView(
                            pane: controller.rightPane,
                            side: .right,
                            isActive: true,
                            teal: teal,
                            onActivate: {},
                            onOpenEntry: { openEntry($0, from: .right) },
                            onProperties: { activeSheet = .properties($0) },
                            onOpenHex: { activeSheet = .hexViewer($0.url) }
                        )
                    }
                }
            }

            // Bottom MT Manager Action Bar
            bottomActionBar
        }
        .background(bgDark)
        .overlay(alignment: .bottom) {
            if let msg = controller.toastMessage {
                Text(msg)
                    .font(.caption.bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Color.black.opacity(0.85), in: Capsule())
                    .padding(.bottom, 68)
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .textEditor(let url):
                TextEditorSheet(fileURL: url)
            case .hexViewer(let url):
                HexViewerSheet(fileURL: url)
            case .zipBrowser(let url, let dst):
                ZipBrowserSheet(archiveURL: url, extractDestination: dst) { count in
                    controller.targetPane.reload()
                    controller.showToast("Extracted \(count) file(s)")
                }
            case .sqliteViewer(let url):
                SQLiteViewerSheet(dbURL: url)
            case .properties(let entry):
                FilePropertiesSheet(entry: entry) {
                    activeSheet = .hexViewer(entry.url)
                }
            case .importPicker(let dst):
                DocumentImporter(destinationFolder: dst) { count in
                    controller.activePane.reload()
                    controller.showToast("Imported \(count) file(s)")
                }
            }
        }
        .alert("New Folder", isPresented: $showNewFolderPrompt) {
            TextField("Folder name", text: $promptInput)
            Button("Cancel", role: .cancel) {}
            Button("Create") { controller.createFolder(name: promptInput) }
        }
        .alert("New File", isPresented: $showNewFilePrompt) {
            TextField("File name (e.g. notes.txt)", text: $promptInput)
            Button("Cancel", role: .cancel) {}
            Button("Create") { controller.createFile(name: promptInput) }
        }
        .alert("Rename", isPresented: $showRenamePrompt) {
            TextField("New name", text: $promptInput)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                if let target = renameTarget {
                    controller.renameItem(target, to: promptInput)
                }
            }
        }
        .alert("Compress to ZIP", isPresented: $showZipPrompt) {
            TextField("Archive name (e.g. bundle.zip)", text: $promptInput)
            Button("Cancel", role: .cancel) {}
            Button("Create ZIP") { controller.compressSelectedToOpposite(archiveName: promptInput) }
        }
    }

    private var topHeaderBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.split.2x1.fill")
                .font(.title3)
            Text("MT Manager")
                .font(.headline.bold())

            Spacer()

            Menu {
                ForEach(controller.bookmarks, id: \.self) { url in
                    Button(url.lastPathComponent) {
                        controller.activePane.navigate(to: url)
                    }
                }
            } label: {
                Label("Bookmarks", systemImage: "bookmark.fill")
                    .font(.caption.bold())
            }

            Button {
                activeSheet = .importPicker(destination: controller.activePane.currentURL)
            } label: {
                Label("Import", systemImage: "square.and.arrow.down")
                    .font(.caption.bold())
            }

            Button {
                controller.showToast(controller.comparePanesSummary())
            } label: {
                Label("Compare", systemImage: "arrow.left.arrow.right")
                    .font(.caption.bold())
            }
        }
        .foregroundColor(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(teal)
    }

    private var bottomActionBar: some View {
        let hasSelection = !controller.activePane.selectedURLs.isEmpty
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                actionButton("Copy →", icon: "doc.on.doc", enabled: hasSelection) {
                    controller.copySelectedToOpposite()
                }
                actionButton("Move →", icon: "arrow.right.doc.on.clipboard", enabled: hasSelection) {
                    controller.moveSelectedToOpposite()
                }
                actionButton("ZIP", icon: "doc.zipper", enabled: hasSelection) {
                    promptInput = "archive.zip"
                    showZipPrompt = true
                }
                actionButton("Rename", icon: "pencil", enabled: controller.activePane.selectedURLs.count == 1) {
                    if let first = controller.activePane.selectedURLs.first {
                        renameTarget = first
                        promptInput = first.lastPathComponent
                        showRenamePrompt = true
                    }
                }
                actionButton("New Folder", icon: "folder.badge.plus", enabled: true) {
                    promptInput = ""
                    showNewFolderPrompt = true
                }
                actionButton("New File", icon: "doc.badge.plus", enabled: true) {
                    promptInput = ""
                    showNewFilePrompt = true
                }
                actionButton("Delete", icon: "trash", enabled: hasSelection) {
                    controller.deleteSelected()
                }
                actionButton("Select All", icon: "checklist", enabled: true) {
                    controller.activePane.selectAll()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(Color(red: 24/255, green: 27/255, blue: 33/255))
    }

    private func actionButton(_ title: String, icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                Text(title)
                    .font(.caption2)
            }
            .foregroundColor(enabled ? .white : .white.opacity(0.3))
            .frame(minWidth: 62)
        }
        .disabled(!enabled)
    }

    private func openEntry(_ entry: FileEntry, from side: PaneSide) {
        controller.activeSide = side
        if entry.isDirectory {
            controller.activePane.navigate(to: entry.url)
        } else if entry.isArchive {
            activeSheet = .zipBrowser(entry.url, destination: controller.targetPane.currentURL)
        } else if entry.isSQLite {
            activeSheet = .sqliteViewer(entry.url)
        } else if entry.size > 2_000_000 {
            activeSheet = .hexViewer(entry.url)
        } else {
            activeSheet = .textEditor(entry.url)
        }
    }
}

struct PaneView: View {
    @ObservedObject var pane: PaneState
    let side: PaneSide
    let isActive: Bool
    let teal: Color
    let onActivate: () -> Void
    let onOpenEntry: (FileEntry) -> Void
    let onProperties: (FileEntry) -> Void
    let onOpenHex: (FileEntry) -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Path + Sort Bar
            HStack(spacing: 8) {
                Button {
                    onActivate()
                    pane.goUp()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .foregroundColor(teal)
                }

                Text(pane.currentURL.lastPathComponent)
                    .font(.caption.bold())
                    .foregroundColor(.white)
                    .lineLimit(1)

                Spacer()

                Menu {
                    Picker("Sort", selection: $pane.sortMode) {
                        ForEach(SortMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    Toggle("Ascending", isOn: $pane.ascending)
                    Toggle("Show Hidden", isOn: $pane.showHidden)
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.75))
                }
                .onChange(of: pane.sortMode) { _ in pane.reload() }
                .onChange(of: pane.ascending) { _ in pane.reload() }
                .onChange(of: pane.showHidden) { _ in pane.reload() }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(isActive ? teal.opacity(0.22) : Color(red: 24/255, green: 27/255, blue: 32/255))

            // Filter bar
            TextField("Filter in \(pane.currentURL.lastPathComponent)...", text: $pane.searchQuery)
                .font(.caption)
                .padding(7)
                .background(Color.white.opacity(0.06))
                .foregroundColor(.white)
                .onChange(of: pane.searchQuery) { _ in pane.reload() }

            // File List
            List(pane.entries) { entry in
                let selected = pane.selectedURLs.contains(entry.url)
                HStack(spacing: 10) {
                    Button {
                        onActivate()
                        pane.toggleSelection(entry.url)
                    } label: {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(selected ? teal : .white.opacity(0.3))
                    }
                    .buttonStyle(.plain)

                    Image(systemName: entry.iconName)
                        .foregroundColor(entry.isDirectory ? teal : .white.opacity(0.75))
                        .frame(width: 22)

                    Button {
                        onOpenEntry(entry)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name)
                                .font(.subheadline)
                                .foregroundColor(.white)
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                Text(entry.formattedSize)
                                if let d = entry.modifiedDate {
                                    Text("· \(d.formatted(date: .abbreviated, time: .shortened))")
                                }
                            }
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.5))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(selected ? teal.opacity(0.15) : Color(red: 18/255, green: 20/255, blue: 25/255))
                .contextMenu {
                    Button("Properties & Hashes") { onProperties(entry) }
                    if !entry.isDirectory {
                        Button("Open in Hex Viewer") { onOpenHex(entry) }
                    }
                }
            }
            .listStyle(.plain)
            .refreshable { pane.reload() }
        }
        .contentShape(Rectangle())
        .onTapGesture { onActivate() }
    }
}
