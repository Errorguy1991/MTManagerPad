import Foundation
import CryptoKit

@MainActor
final class PaneState: ObservableObject {
    @Published var currentURL: URL
    @Published var entries: [FileEntry] = []
    @Published var selectedURLs: Set<URL> = []
    @Published var sortMode: SortMode = .name
    @Published var ascending: Bool = true
    @Published var showHidden: Bool = true
    @Published var searchQuery: String = ""
    @Published var history: [URL] = []

    let containerRoot: URL

    init(initialURL: URL, containerRoot: URL) {
        self.currentURL = initialURL
        self.containerRoot = containerRoot
        self.history = [initialURL]
        reload()
    }

    var canGoUp: Bool {
        let parent = currentURL.deletingLastPathComponent()
        if currentURL.path == containerRoot.path { return false }
        if parent.path == currentURL.path { return false }
        // Allow going up inside containerRoot or any mounted security-scoped folder
        return FileManager.default.isReadableFile(atPath: parent.path)
    }

    func navigate(to url: URL) {
        currentURL = url
        selectedURLs.removeAll()
        if history.last != url {
            history.append(url)
        }
        reload()
    }

    func goUp() {
        let parent = currentURL.deletingLastPathComponent()
        if parent.path != currentURL.path, FileManager.default.isReadableFile(atPath: parent.path) {
            navigate(to: parent)
        }
    }

    func reload() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isHiddenKey]
        guard let urls = try? fm.contentsOfDirectory(at: currentURL, includingPropertiesForKeys: keys, options: []) else {
            entries = []
            return
        }

        var list: [FileEntry] = urls.compactMap { u in
            let vals = try? u.resourceValues(forKeys: Set(keys))
            let isHidden = vals?.isHidden ?? u.lastPathComponent.hasPrefix(".")
            if !showHidden && isHidden { return nil }
            let name = u.lastPathComponent
            if !searchQuery.isEmpty && !name.localizedCaseInsensitiveContains(searchQuery) { return nil }
            return FileEntry(
                url: u,
                name: name,
                isDirectory: vals?.isDirectory ?? false,
                size: Int64(vals?.fileSize ?? 0),
                modifiedDate: vals?.contentModificationDate,
                isHidden: isHidden
            )
        }

        list.sort { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            let cmp: Bool
            switch sortMode {
            case .name: cmp = a.name.localizedStandardCompare(b.name) == .orderedAscending
            case .size: cmp = a.size < b.size
            case .date: cmp = (a.modifiedDate ?? .distantPast) < (b.modifiedDate ?? .distantPast)
            case .kind: cmp = a.ext < b.ext
            }
            return ascending ? cmp : !cmp
        }
        entries = list
    }

    func toggleSelection(_ url: URL) {
        if selectedURLs.contains(url) {
            selectedURLs.remove(url)
        } else {
            selectedURLs.insert(url)
        }
    }

    func selectAll() {
        if selectedURLs.count == entries.count {
            selectedURLs.removeAll()
        } else {
            selectedURLs = Set(entries.map(\.url))
        }
    }
}

@MainActor
final class DualPaneController: ObservableObject {
    @Published var leftPane: PaneState
    @Published var rightPane: PaneState
    @Published var activeSide: PaneSide = .left
    @Published var bookmarks: [URL] = []
    @Published var mountedFolders: [URL] = []
    @Published var toastMessage: String?

    let containerRoot: URL
    let documentsURL: URL
    let libraryURL: URL
    let cachesURL: URL
    let tmpURL: URL

    private let mountBookmarksKey = "mt_mounted_folder_bookmarks_v1"

    init() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let lib = fm.urls(for: .libraryDirectory, in: .userDomainMask).first!
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let tmp = fm.temporaryDirectory
        let root = docs.deletingLastPathComponent()

        self.containerRoot = root
        self.documentsURL = docs
        self.libraryURL = lib
        self.cachesURL = caches
        self.tmpURL = tmp

        let workspace = docs.appendingPathComponent("Workspace")
        if !fm.fileExists(atPath: workspace.path) {
            try? fm.createDirectory(at: workspace, withIntermediateDirectories: true)
            let readme = workspace.appendingPathComponent("README.txt")
            try? Data("MT Manager iPadOS Workspace\nTap ☰ Drawer -> Mount iPad Folder to browse On My iPad, iCloud Drive, Downloads, or USB drives in both panes.".utf8).write(to: readme)
        }

        // Start Left at App Container Root (shows Documents, Library, tmp) and Right at Documents
        self.leftPane = PaneState(initialURL: root, containerRoot: root)
        self.rightPane = PaneState(initialURL: docs, containerRoot: root)
        self.bookmarks = [root, docs, workspace, lib, caches, tmp]
        restoreMountedFolders()
    }

    var activePane: PaneState { activeSide == .left ? leftPane : rightPane }
    var targetPane: PaneState { activeSide == .left ? rightPane : leftPane }

    // MARK: - Security-Scoped Folder Mounting (On My iPad / iCloud Drive / USB)
    func mountFolder(_ url: URL) {
        _ = url.startAccessingSecurityScopedResource()
        if !mountedFolders.contains(url) {
            mountedFolders.append(url)
            saveMountedFolders()
        }
        activePane.navigate(to: url)
        showToast("Mounted '\(url.lastPathComponent)'")
    }

    private func saveMountedFolders() {
        let dataList: [Data] = mountedFolders.compactMap { url in
            try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        UserDefaults.standard.set(dataList, forKey: mountBookmarksKey)
    }

    private func restoreMountedFolders() {
        guard let dataList = UserDefaults.standard.array(forKey: mountBookmarksKey) as? [Data] else { return }
        for data in dataList {
            var isStale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) {
                _ = url.startAccessingSecurityScopedResource()
                if !mountedFolders.contains(url) {
                    mountedFolders.append(url)
                }
            }
        }
    }

    // MARK: - Single & Batch File Operations
    func copyItems(_ urls: [URL]) {
        let fm = FileManager.default
        var count = 0
        for src in urls {
            let dst = targetPane.currentURL.appendingPathComponent(src.lastPathComponent)
            try? fm.removeItem(at: dst)
            if (try? fm.copyItem(at: src, to: dst)) != nil { count += 1 }
        }
        activePane.selectedURLs.removeAll()
        targetPane.reload()
        showToast("Copied \(count) item(s) to \(activeSide.opposite.rawValue)")
    }

    func moveItems(_ urls: [URL]) {
        let fm = FileManager.default
        var count = 0
        for src in urls {
            let dst = targetPane.currentURL.appendingPathComponent(src.lastPathComponent)
            try? fm.removeItem(at: dst)
            if (try? fm.moveItem(at: src, to: dst)) != nil { count += 1 }
        }
        activePane.selectedURLs.removeAll()
        activePane.reload()
        targetPane.reload()
        showToast("Moved \(count) item(s) to \(activeSide.opposite.rawValue)")
    }

    func deleteItems(_ urls: [URL]) {
        let fm = FileManager.default
        var count = 0
        for url in urls {
            if (try? fm.removeItem(at: url)) != nil { count += 1 }
        }
        activePane.selectedURLs.removeAll()
        activePane.reload()
        showToast("Deleted \(count) item(s)")
    }

    func copySelectedToOpposite() { copyItems(Array(activePane.selectedURLs)) }
    func moveSelectedToOpposite() { moveItems(Array(activePane.selectedURLs)) }
    func deleteSelected() { deleteItems(Array(activePane.selectedURLs)) }

    func createFolder(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let dst = activePane.currentURL.appendingPathComponent(trimmed)
        try? FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
        activePane.reload()
        showToast("Created folder '\(trimmed)'")
    }

    func createFile(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let dst = activePane.currentURL.appendingPathComponent(trimmed)
        FileManager.default.createFile(atPath: dst.path, contents: Data())
        activePane.reload()
        showToast("Created file '\(trimmed)'")
    }

    func renameItem(_ url: URL, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let dst = url.deletingLastPathComponent().appendingPathComponent(trimmed)
        try? FileManager.default.moveItem(at: url, to: dst)
        activePane.selectedURLs.removeAll()
        activePane.reload()
        showToast("Renamed to '\(trimmed)'")
    }

    func batchRename(urls: [URL], find: String, replace: String, prefix: String, suffix: String) {
        let fm = FileManager.default
        var count = 0
        for url in urls {
            var name = url.lastPathComponent
            if !find.isEmpty {
                name = name.replacingOccurrences(of: find, with: replace)
            }
            name = prefix + name + suffix
            let dst = url.deletingLastPathComponent().appendingPathComponent(name)
            if dst != url, (try? fm.moveItem(at: url, to: dst)) != nil {
                count += 1
            }
        }
        activePane.selectedURLs.removeAll()
        activePane.reload()
        showToast("Batch renamed \(count) item(s)")
    }

    func compressToOpposite(sources: [URL], archiveName: String) {
        guard !sources.isEmpty else { return }
        let name = archiveName.hasSuffix(".zip") ? archiveName : archiveName + ".zip"
        let out = targetPane.currentURL.appendingPathComponent(name)
        do {
            try ZipEngine.createZip(from: sources, to: out)
            targetPane.reload()
            showToast("Created \(name)")
        } catch {
            showToast("ZIP failed: \(error.localizedDescription)")
        }
    }

    func addBookmark(_ url: URL) {
        if !bookmarks.contains(url) {
            bookmarks.append(url)
            showToast("Bookmarked '\(url.lastPathComponent)'")
        }
    }

    func comparePanesSummary() -> String {
        let leftNames = Set(leftPane.entries.map(\.name))
        let rightNames = Set(rightPane.entries.map(\.name))
        let onlyLeft = leftNames.subtracting(rightNames).count
        let onlyRight = rightNames.subtracting(leftNames).count
        let both = leftNames.intersection(rightNames).count
        return "Common: \(both) | Only Left: \(onlyLeft) | Only Right: \(onlyRight)"
    }

    static func computeHashes(for url: URL) -> (md5: String, sha1: String, sha256: String) {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return ("-", "-", "-")
        }
        let md5 = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let sha1 = Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let sha256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return (md5, sha1, sha256)
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if toastMessage == msg {
                toastMessage = nil
            }
        }
    }
}
