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
    case addNetwork
    case networkBrowser(NetworkAccount, localFolder: URL)
    case remoteManager(URL)
    case terminal(URL)
    case preferences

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
        case .addNetwork: return "addnet"
        case .networkBrowser(let a, _): return "net-\(a.id)"
        case .remoteManager(let u): return "rm-\(u.path)"
        case .terminal(let u): return "term-\(u.path)"
        case .preferences: return "prefs"
        }
    }
}

struct ContentView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("mt_theme_mode") private var themeModeRaw: String = AppThemeMode.dark.rawValue
    @StateObject private var controller = DualPaneController()
    @StateObject private var networkStore = NetworkStorageStore()

    @State private var activeSheet: ActiveSheet?
    @State private var showDrawer = false
    @State private var showNewFolderPrompt = false
    @State private var showNewFilePrompt = false
    @State private var showRenamePrompt = false
    @State private var showZipPrompt = false
    @State private var promptInput = ""
    @State private var renameTarget: URL?
    @State private var zipTargets: [URL] = []

    // Exact MT Manager Charcoal + Material Blue palette
    private let accentBlue = Color(red: 33/255, green: 150/255, blue: 243/255)
    private var bgSurface: Color {
        colorScheme == .dark ? Color(red: 33/255, green: 33/255, blue: 33/255) : Color(UIColor.systemBackground)
    }
    private var barSurface: Color {
        colorScheme == .dark ? Color(red: 43/255, green: 43/255, blue: 43/255) : Color(UIColor.secondarySystemBackground)
    }

    var body: some View {
        ZStack(alignment: .leading) {
            VStack(spacing: 0) {
                topHeaderBar

                if sizeClass == .regular {
                    HStack(spacing: 1) {
                        paneComponent(for: .left, pane: controller.leftPane, isActive: controller.activeSide == .left)
                        Rectangle().fill(Color.secondary.opacity(0.25)).frame(width: 1)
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
                        .background(bgSurface)

                        if controller.activeSide == .left {
                            paneComponent(for: .left, pane: controller.leftPane, isActive: true)
                        } else {
                            paneComponent(for: .right, pane: controller.rightPane, isActive: true)
                        }
                    }
                }

                bottomActionBar
            }
            .background(bgSurface)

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
            case .addNetwork:
                AddNetworkStorageSheet { acc in
                    networkStore.add(acc)
                    controller.showToast("Added \(acc.proto.rawValue): \(acc.name)")
                }
            case .networkBrowser(let acc, let localFolder):
                NetworkBrowserSheet(account: acc, localFolder: localFolder) {
                    controller.activePane.reload()
                }
            case .remoteManager(let folder):
                RemoteManagerSheet(folder: folder)
            case .terminal(let folder):
                TerminalSheet(initialURL: folder) {
                    controller.activePane.reload()
                }
            case .preferences:
                PreferencesSheet(
                    themeModeRaw: $themeModeRaw,
                    showHidden: Binding(
                        get: { controller.activePane.showHidden },
                        set: {
                            controller.leftPane.showHidden = $0
                            controller.rightPane.showHidden = $0
                        }
                    )
                ) {
                    controller.leftPane.reload()
                    controller.rightPane.reload()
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
            Button("Create ZIP") { controller.compressToOpposite(sources: zipTargets, archiveName: promptInput) }
        }
    }

    private func paneComponent(for side: PaneSide, pane: PaneState, isActive: Bool) -> some View {
        PaneView(
            pane: pane,
            side: side,
            isActive: isActive,
            accent: accentBlue,
            bgSurface: bgSurface,
            barSurface: barSurface,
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
                Label("Add Storage", systemImage: "folder.badge.plus")
                    .font(.caption.bold())
            }

            Button {
                activeSheet = .recursiveSearch(controller.activePane.currentURL)
            } label: {
                Label("Search", systemImage: "magnifyingglass")
                    .font(.caption.bold())
            }

            Button {
                activeSheet = .remoteManager(controller.activePane.currentURL)
            } label: {
                Label("Remote", systemImage: "wifi")
                    .font(.caption.bold())
            }
        }
        .foregroundColor(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(red: 43/255, green: 43/255, blue: 43/255))
    }

    private var drawerSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "square.split.2x1.fill")
                        .font(.title2)
                        .foregroundColor(accentBlue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("MT Manager")
                            .font(.headline.bold())
                        Text("iPadOS & iOS Edition")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }
                Toggle("Theme follows system", isOn: Binding(
                    get: { themeModeRaw == AppThemeMode.system.rawValue },
                    set: { themeModeRaw = $0 ? AppThemeMode.system.rawValue : AppThemeMode.dark.rawValue }
                ))
                .font(.caption)
                .tint(accentBlue)
            }
            .padding(16)
            .background(barSurface)

            List {
                Section("Network") {
                    Button {
                        showDrawer = false
                        activeSheet = .addNetwork
                    } label: {
                        Label("Add network storage (FTP / WebDAV)", systemImage: "plus.circle.fill")
                            .foregroundColor(accentBlue)
                    }
                    ForEach(networkStore.accounts) { acc in
                        Button {
                            showDrawer = false
                            activeSheet = .networkBrowser(acc, localFolder: controller.activePane.currentURL)
                        } label: {
                            Label("\(acc.name) (\(acc.proto.rawValue))", systemImage: "server.rack")
                        }
                    }
                    .onDelete { networkStore.remove(at: $0) }
                }

                Section("Local & External Storage") {
                    Button {
                        showDrawer = false
                        activeSheet = .mountFolder
                    } label: {
                        Label("Add local storage (Files / iCloud / USB)", systemImage: "plus")
                            .foregroundColor(accentBlue)
                    }
                    ForEach(controller.mountedFolders, id: \.self) { url in
                        drawerNav(url.lastPathComponent, icon: "externaldrive.fill", url: url)
                    }
                    drawerNav("App Root", icon: "internaldrive", url: controller.containerRoot)
                    drawerNav("Documents", icon: "folder.fill", url: controller.documentsURL)
                    drawerNav("Library", icon: "books.vertical.fill", url: controller.libraryURL)
                    drawerNav("Caches", icon: "tray.full.fill", url: controller.cachesURL)
                    drawerNav("Temp", icon: "clock.fill", url: controller.tmpURL)
                }

                Section("Tools") {
                    Button {
                        showDrawer = false
                        activeSheet = .remoteManager(controller.activePane.currentURL)
                    } label: {
                        Label("Remote Manager (Wi-Fi Server)", systemImage: "wifi")
                    }
                    Button {
                        showDrawer = false
                        let sel = Array(controller.activePane.selectedURLs)
                        if sel.isEmpty {
                            controller.showToast("Select file(s) first for Quick Transfer")
                        } else {
                            activeSheet = .share(sel)
                        }
                    } label: {
                        Label("Quick transfer (AirDrop / Share)", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    Button {
                        showDrawer = false
                        promptInput = "untitled.txt"
                        showNewFilePrompt = true
                    } label: {
                        Label("Text Editor", systemImage: "doc.text")
                    }
                    Button {
                        showDrawer = false
                        activeSheet = .terminal(controller.activePane.currentURL)
                    } label: {
                        Label("Terminal Simulator", systemImage: "terminal.fill")
                    }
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
                    Button {
                        showDrawer = false
                        activeSheet = .preferences
                    } label: {
                        Label("Preferences", systemImage: "gearshape.fill")
                    }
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
            }
            .listStyle(.insetGrouped)
        }
        .frame(width: 310)
        .background(bgSurface)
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
        .background(barSurface)
    }

    private func actionButton(_ title: String, icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 16))
                Text(title).font(.caption2)
            }
            .foregroundColor(enabled ? .primary : .secondary.opacity(0.4))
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

struct PreferencesSheet: View {
    @Binding var themeModeRaw: String
    @Binding var showHidden: Bool
    let onApply: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Picker("Theme", selection: $themeModeRaw) {
                    ForEach(AppThemeMode.allCases) { m in Text(m.rawValue).tag(m.rawValue) }
                }
                Toggle("Show Hidden Files", isOn: $showHidden)
            }
            .navigationTitle("Preferences")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        onApply()
                        dismiss()
                    }.fontWeight(.bold)
                }
            }
        }
    }
}

struct PaneView: View {
    @ObservedObject var pane: PaneState
    let side: PaneSide
    let isActive: Bool
    let accent: Color
    let bgSurface: Color
    let barSurface: Color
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
            HStack(spacing: 8) {
                Button {
                    onActivate()
                    pane.goUp()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .foregroundColor(pane.canGoUp ? accent : .secondary.opacity(0.3))
                }
                .disabled(!pane.canGoUp)

                Text(pane.currentURL.path)
                    .font(.caption.monospaced())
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
                }
                .onChange(of: pane.sortMode) { _ in pane.reload() }
                .onChange(of: pane.ascending) { _ in pane.reload() }
                .onChange(of: pane.showHidden) { _ in pane.reload() }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(isActive ? accent.opacity(0.18) : barSurface)

            TextField("Filter in \(pane.currentURL.lastPathComponent)...", text: $pane.searchQuery)
                .font(.caption)
                .padding(7)
                .background(Color.secondary.opacity(0.08))
                .onChange(of: pane.searchQuery) { _ in pane.reload() }

            List {
                if pane.canGoUp {
                    Button {
                        onActivate()
                        pane.goUp()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.turn.up.left")
                                .foregroundColor(accent)
                                .frame(width: 22)
                            Text(".. (Parent Folder)")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                        }
                    }
                    .listRowBackground(bgSurface)
                }

                ForEach(pane.entries) { entry in
                    let selected = pane.selectedURLs.contains(entry.url)
                    HStack(spacing: 10) {
                        Button {
                            onActivate()
                            pane.toggleSelection(entry.url)
                        } label: {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(selected ? accent : .secondary.opacity(0.4))
                        }
                        .buttonStyle(.plain)

                        Image(systemName: entry.iconName)
                            .foregroundColor(entry.isDirectory ? accent : .secondary)
                            .frame(width: 22)

                        Button {
                            onOpenEntry(entry)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.subheadline)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(entry.formattedSize)
                                    if let d = entry.modifiedDate {
                                        Text("· \(d.formatted(date: .abbreviated, time: .shortened))")
                                    }
                                }
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                    .listRowBackground(selected ? accent.opacity(0.14) : bgSurface)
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
                        Button { onShare(entry) } label: { Label("Share / Quick Transfer", systemImage: "square.and.arrow.up") }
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
