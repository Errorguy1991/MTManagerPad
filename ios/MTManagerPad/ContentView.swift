import SwiftUI
import UIKit

enum ActiveSheet: Identifiable {
    case textEditor(URL)
    case hexViewer(URL)
    case imagePreview(URL)
    case zipBrowser(URL, destination: URL)
    case sqliteViewer(URL)
    case properties(FileEntry)
    case importPicker(destination: URL)
    case mountFolder
    case batchRename([URL])
    case recursiveSearch(URL)
    case share([URL])

    var id: String {
        switch self {
        case .textEditor(let u): return "txt-\(u.path)"
        case .hexViewer(let u): return "hex-\(u.path)"
        case .imagePreview(let u): return "img-\(u.path)"
        case .zipBrowser(let u, _): return "zip-\(u.path)"
        case .sqliteViewer(let u): return "db-\(u.path)"
        case .properties(let e): return "prop-\(e.url.path)"
        case .importPicker(let d): return "imp-\(d.path)"
        case .mountFolder: return "mount"
        case .batchRename(let urls): return "batch-\(urls.count)"
        case .recursiveSearch(let u): return "search-\(u.path)"
        case .share(let urls): return "share-\(urls.count)"
        }
    }
}

struct ContentView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @StateObject private var controller = DualPaneController()

    @State private var activeSheet: ActiveSheet?
    @State private var showDrawer = false
    @State private var showNewFolderPrompt = false
    @State private var showNewFilePrompt = false
    @State private var showRenamePrompt = false
    @State private var showZipPrompt = false
    @State private var promptInput = ""
    @State private var renameTarget: URL?
    @State private var zipTargets: [URL] = []

    private let teal = Color(red: 0, green: 150/255, blue: 136/255)
    private let bgDark = Color(red: 18/255, green: 20/255, blue: 25/255)

    var body: some View {
        ZStack(alignment: .leading) {
            VStack(spacing: 0) {
                topHeaderBar

                if sizeClass == .regular {
                    HStack(spacing: 1) {
                        paneComponent(for: .left, pane: controller.leftPane, isActive: controller.activeSide == .left)
                        Rectangle().fill(Color.white.opacity(0.14)).frame(width: 1)
                        paneComponent(for: .right, pane: controller.rightPane, isActive: controller.activeSide == .right)
                    }
                } else {
                    VStack(spacing: 0) {
                        Picker("Pane", selection: $controller.activeSide) {
                            Text("Left: \(controller.leftPane.currentURL.lastPathComponent)").tag(PaneSide.left)
                            Text("Right: \(controller.rightPane.currentURL.lastPathComponent)").tag(PaneSide.right)
                        }
                        .pickerStyle(.segmented)
                        .padding(8)
                        .background(bgDark)

                        if controller.activeSide == .left {
                            paneComponent(for: .left, pane: controller.leftPane, isActive: true)
                        } else {
                            paneComponent(for: .right, pane: controller.rightPane, isActive: true)
                        }
                    }
                }

                bottomActionBar
            }
            .background(bgDark)

            if showDrawer {
                Color.black.opacity(0.55)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation { showDrawer = false } }

                drawerSidebar
                    .transition(.move(edge: .leading))
            }
        }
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
            case .imagePreview(let url):
                ImagePreviewSheet(fileURL: url)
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
            case .mountFolder:
                FolderMounter { url in
                    controller.mountFolder(url)
                }
            case .batchRename(let urls):
                BatchRenameSheet(urls: urls) { find, replace, prefix, suffix in
                    controller.batchRename(urls: urls, find: find, replace: replace, prefix: prefix, suffix: suffix)
                }
            case .recursiveSearch(let root):
                RecursiveSearchSheet(rootURL: root) { url in
                    controller.activePane.navigate(to: url.deletingLastPathComponent())
                }
            case .share(let urls):
                ShareSheet(items: urls)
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
            Button("Create ZIP") { controller.compressToOpposite(sources: zipTargets, archiveName: promptInput) }
        }
    }

    private func paneComponent(for side: PaneSide, pane: PaneState, isActive: Bool) -> some View {
        PaneView(
            pane: pane,
            side: side,
            isActive: isActive,
            teal: teal,
            onActivate: { controller.activeSide = side },
            onOpenEntry: { openEntry($0, from: side) },
            onCopy: { controller.activeSide = side; controller.copyItems([$0.url]) },
            onMove: { controller.activeSide = side; controller.moveItems([$0.url]) },
            onRename: {
                controller.activeSide = side
                renameTarget = $0.url
                promptInput = $0.name
                showRenamePrompt = true
            },
            onDelete: { controller.activeSide = side; controller.deleteItems([$0.url]) },
            onZip: {
                controller.activeSide = side
                zipTargets = [$0.url]
                promptInput = "\($0.name).zip"
                showZipPrompt = true
            },
            onExtract: {
                controller.activeSide = side
                let folder = controller.targetPane.currentURL.appendingPathComponent($0.url.deletingPathExtension().lastPathComponent)
                let count = (try? ZipEngine.extractAll(from: $0.url, to: folder)) ?? 0
                controller.targetPane.reload()
                controller.showToast("Extracted \(count) file(s)")
            },
            onOpenText: { activeSheet = .textEditor($0.url) },
            onOpenHex: { activeSheet = .hexViewer($0.url) },
            onOpenArchive: { activeSheet = .zipBrowser($0.url, destination: controller.targetPane.currentURL) },
            onOpenSQLite: { activeSheet = .sqliteViewer($0.url) },
            onPreviewImage: { activeSheet = .imagePreview($0.url) },
            onShare: { activeSheet = .share([$0.url]) },
            onCopyPath: {
                UIPasteboard.general.string = $0.url.path
                controller.showToast("Copied path")
            },
            onCopyName: {
                UIPasteboard.general.string = $0.name
                controller.showToast("Copied '\($0.name)'")
            },
            onProperties: { activeSheet = .properties($0) }
        )
    }

    private var topHeaderBar: some View {
        HStack(spacing: 14) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { showDrawer.toggle() }
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.title3.bold())
            }

            Text("MT Manager")
                .font(.headline.bold())

            Spacer()

            Button {
                activeSheet = .mountFolder
            } label: {
                Label("Mount Folder", systemImage: "folder.badge.plus")
                    .font(.caption.bold())
            }

            Button {
                activeSheet = .recursiveSearch(controller.activePane.currentURL)
            } label: {
                Label("Search", systemImage: "magnifyingglass")
                    .font(.caption.bold())
            }

            Button {
                activeSheet = .importPicker(destination: controller.activePane.currentURL)
            } label: {
                Label("Import", systemImage: "square.and.arrow.down")
                    .font(.caption.bold())
            }
        }
        .foregroundColor(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(teal)
    }

    private var drawerSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("MT Manager")
                    .font(.title3.bold())
                    .foregroundColor(.white)
                Text("iPadOS & iOS Dual-Pane")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.8))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(teal)

            List {
                Section("External Storage (Files / iCloud / USB)") {
                    Button {
                        showDrawer = false
                        activeSheet = .mountFolder
                    } label: {
                        Label("Mount iPad Folder...", systemImage: "externaldrive.badge.plus")
                    }
                    ForEach(controller.mountedFolders, id: \.self) { url in
                        Button {
                            showDrawer = false
                            controller.activePane.navigate(to: url)
                        } label: {
                            Label(url.lastPathComponent, systemImage: "externaldrive.fill")
                        }
                    }
                }

                Section("App Sandbox Locations") {
                    drawerNav("App Root", icon: "internaldrive", url: controller.containerRoot)
                    drawerNav("Documents", icon: "folder.fill", url: controller.documentsURL)
                    drawerNav("Library", icon: "books.vertical.fill", url: controller.libraryURL)
                    drawerNav("Caches", icon: "tray.full.fill", url: controller.cachesURL)
                    drawerNav("Temp", icon: "clock.fill", url: controller.tmpURL)
                }

                Section("Bookmarks") {
                    Button {
                        controller.addBookmark(controller.activePane.currentURL)
                    } label: {
                        Label("Bookmark Current Folder", systemImage: "bookmark.fill")
                    }
                    ForEach(controller.bookmarks, id: \.self) { url in
                        drawerNav(url.lastPathComponent, icon: "star.fill", url: url)
                    }
                }

                Section("Tools") {
                    Button {
                        showDrawer = false
                        activeSheet = .recursiveSearch(controller.activePane.currentURL)
                    } label: {
                        Label("Search Files & Content", systemImage: "magnifyingglass")
                    }
                    Button {
                        showDrawer = false
                        controller.showToast(controller.comparePanesSummary())
                    } label: {
                        Label("Compare Left & Right", systemImage: "arrow.left.arrow.right")
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
        .frame(width: 300)
        .background(bgDark)
    }

    private func drawerNav(_ title: String, icon: String, url: URL) -> some View {
        Button {
            showDrawer = false
            controller.activePane.navigate(to: url)
        } label: {
            Label(title, systemImage: icon)
        }
    }

    private var bottomActionBar: some View {
        let sel = Array(controller.activePane.selectedURLs)
        let hasSelection = !sel.isEmpty
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                actionButton("Copy →", icon: "doc.on.doc", enabled: hasSelection) {
                    controller.copySelectedToOpposite()
                }
                actionButton("Move →", icon: "arrow.right.doc.on.clipboard", enabled: hasSelection) {
                    controller.moveSelectedToOpposite()
                }
                actionButton("ZIP", icon: "doc.zipper", enabled: hasSelection) {
                    zipTargets = sel
                    promptInput = "archive.zip"
                    showZipPrompt = true
                }
                actionButton("Rename", icon: "pencil", enabled: sel.count == 1) {
                    if let first = sel.first {
                        renameTarget = first
                        promptInput = first.lastPathComponent
                        showRenamePrompt = true
                    }
                }
                actionButton("Batch", icon: "pencil.and.list.clipboard", enabled: sel.count >= 2) {
                    activeSheet = .batchRename(sel)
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
                Image(systemName: icon).font(.system(size: 16))
                Text(title).font(.caption2)
            }
            .foregroundColor(enabled ? .white : .white.opacity(0.3))
            .frame(minWidth: 58)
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
        } else if entry.isImage {
            activeSheet = .imagePreview(entry.url)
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
    let onCopy: (FileEntry) -> Void
    let onMove: (FileEntry) -> Void
    let onRename: (FileEntry) -> Void
    let onDelete: (FileEntry) -> Void
    let onZip: (FileEntry) -> Void
    let onExtract: (FileEntry) -> Void
    let onOpenText: (FileEntry) -> Void
    let onOpenHex: (FileEntry) -> Void
    let onOpenArchive: (FileEntry) -> Void
    let onOpenSQLite: (FileEntry) -> Void
    let onPreviewImage: (FileEntry) -> Void
    let onShare: (FileEntry) -> Void
    let onCopyPath: (FileEntry) -> Void
    let onCopyName: (FileEntry) -> Void
    let onProperties: (FileEntry) -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Path + Sort Bar
            HStack(spacing: 8) {
                Button {
                    onActivate()
                    pane.goUp()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .foregroundColor(pane.canGoUp ? teal : .white.opacity(0.25))
                }
                .disabled(!pane.canGoUp)

                Text(pane.currentURL.path)
                    .font(.caption.monospaced())
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .truncationMode(.head)

                Spacer()

                Menu {
                    Picker("Sort", selection: $pane.sortMode) {
                        ForEach(SortMode.allCases) { m in Text(m.rawValue).tag(m) }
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

            TextField("Filter in \(pane.currentURL.lastPathComponent)...", text: $pane.searchQuery)
                .font(.caption)
                .padding(7)
                .background(Color.white.opacity(0.06))
                .foregroundColor(.white)
                .onChange(of: pane.searchQuery) { _ in pane.reload() }

            List {
                // Classic MT Manager ".." parent directory row
                if pane.canGoUp {
                    Button {
                        onActivate()
                        pane.goUp()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.turn.up.left")
                                .foregroundColor(teal)
                                .frame(width: 22)
                            Text(".. (Parent Folder)")
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(.white.opacity(0.85))
                            Spacer()
                        }
                    }
                    .listRowBackground(Color(red: 18/255, green: 20/255, blue: 25/255))
                }

                ForEach(pane.entries) { entry in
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
                        Button { onCopy(entry) } label: { Label("Copy to Opposite", systemImage: "doc.on.doc") }
                        Button { onMove(entry) } label: { Label("Move to Opposite", systemImage: "arrow.right.doc.on.clipboard") }
                        Button { onRename(entry) } label: { Label("Rename", systemImage: "pencil") }
                        Button(role: .destructive) { onDelete(entry) } label: { Label("Delete", systemImage: "trash") }

                        Divider()

                        if !entry.isDirectory {
                            Button { onOpenText(entry) } label: { Label("Open in Text / Code Editor", systemImage: "doc.text") }
                            Button { onOpenHex(entry) } label: { Label("Open in Hex Viewer", systemImage: "number.square") }
                            if entry.isArchive {
                                Button { onOpenArchive(entry) } label: { Label("Browse Archive (ZIP/IPA/APK)", systemImage: "doc.zipper") }
                                Button { onExtract(entry) } label: { Label("Extract to Opposite Pane", systemImage: "arrow.up.bin") }
                            }
                            if entry.isSQLite {
                                Button { onOpenSQLite(entry) } label: { Label("Open in SQLite Viewer", systemImage: "cylinder.split.1x2") }
                            }
                            if entry.isImage {
                                Button { onPreviewImage(entry) } label: { Label("Preview Image", systemImage: "photo") }
                            }
                        }

                        Divider()

                        Button { onZip(entry) } label: { Label("Compress to ZIP", systemImage: "archivebox") }
                        Button { onShare(entry) } label: { Label("Share / Export", systemImage: "square.and.arrow.up") }
                        Button { onCopyPath(entry) } label: { Label("Copy Full Path", systemImage: "link") }
                        Button { onCopyName(entry) } label: { Label("Copy Name", systemImage: "textformat") }
                        Button { onProperties(entry) } label: { Label("Properties & Hashes", systemImage: "info.circle") }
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
