import Foundation
import CryptoKit

@MainActor
final class PaneState: ObservableObject {
    @Published var currentURL: URL
    @Published var entries: [FileEntry] = []
    @Published var selectedURLs: Set<URL> = []
    @Published var sortMode: SortMode = .name
    @Published var ascending: Bool = true
    @Published var showHidden: Bool = false
    @Published var searchQuery: String = ""
    @Published var history: [URL] = []

    init(initialURL: URL) {
        self.currentURL = initialURL
        self.history = [initialURL]
        reload()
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
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let parent = currentURL.deletingLastPathComponent()
        if parent.path.count >= docs.deletingLastPathComponent().path.count {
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
    @Published var toastMessage: String?

    init() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first!
        // Create a welcome sample folder on first launch
        let workspace = docs.appendingPathComponent("Workspace")
        if !fm.fileExists(atPath: workspace.path) {
            try? fm.createDirectory(at: workspace, withIntermediateDirectories: true)
            let readme = workspace.appendingPathComponent("README.txt")
            try? Data("MTManagerPad Dual-Pane Workspace\nTap any file to edit Text/Code, Hex, ZIP/IPA/APK, or SQLite.".utf8).write(to: readme)
        }
        self.leftPane = PaneState(initialURL: docs)
        self.rightPane = PaneState(initialURL: caches)
        self.bookmarks = [docs, workspace, caches]
    }

    var activePane: PaneState { activeSide == .left ? leftPane : rightPane }
    var targetPane: PaneState { activeSide == .left ? rightPane : leftPane }

    func copySelectedToOpposite() {
        let fm = FileManager.default
        var count = 0
        for src in activePane.selectedURLs {
            let dst = targetPane.currentURL.appendingPathComponent(src.lastPathComponent)
            try? fm.removeItem(at: dst)
            if (try? fm.copyItem(at: src, to: dst)) != nil {
                count += 1
            }
        }
        activePane.selectedURLs.removeAll()
        targetPane.reload()
        showToast("Copied \(count) item(s) to \(activeSide.opposite.rawValue) pane")
    }

    func moveSelectedToOpposite() {
        let fm = FileManager.default
        var count = 0
        for src in activePane.selectedURLs {
            let dst = targetPane.currentURL.appendingPathComponent(src.lastPathComponent)
            try? fm.removeItem(at: dst)
            if (try? fm.moveItem(at: src, to: dst)) != nil {
                count += 1
            }
        }
        activePane.selectedURLs.removeAll()
        activePane.reload()
        targetPane.reload()
        showToast("Moved \(count) item(s) to \(activeSide.opposite.rawValue) pane")
    }

    func deleteSelected() {
        let fm = FileManager.default
        var count = 0
        for url in activePane.selectedURLs {
            if (try? fm.removeItem(at: url)) != nil {
                count += 1
            }
        }
        activePane.selectedURLs.removeAll()
        activePane.reload()
        showToast("Deleted \(count) item(s)")
    }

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

    func compressSelectedToOpposite(archiveName: String) {
        let sources = Array(activePane.selectedURLs)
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

    func comparePanesSummary() -> String {
        let leftNames = Set(leftPane.entries.map(\.name))
        let rightNames = Set(rightPane.entries.map(\.name))
        let onlyLeft = leftNames.subtracting(rightNames).sorted()
        let onlyRight = rightNames.subtracting(leftNames).sorted()
        let both = leftNames.intersection(rightNames).sorted()
        return "Common: \(both.count) | Only Left: \(onlyLeft.count) | Only Right: \(onlyRight.count)"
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
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if toastMessage == msg {
                toastMessage = nil
            }
        }
    }
}
