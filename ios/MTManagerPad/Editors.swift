import SwiftUI
import SQLite3
import UniformTypeIdentifiers

// MARK: - Text / Code Editor Sheet
struct TextEditorSheet: View {
    let fileURL: URL
    @Environment(\.dismiss) private var dismiss
    @State private var text: String = ""
    @State private var searchQuery: String = ""
    @State private var replaceQuery: String = ""
    @State private var showFind = false
    @State private var savedBadge = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if showFind {
                    HStack(spacing: 8) {
                        TextField("Find...", text: $searchQuery)
                            .textFieldStyle(.roundedBorder)
                        TextField("Replace...", text: $replaceQuery)
                            .textFieldStyle(.roundedBorder)
                        Button("Replace All") {
                            guard !searchQuery.isEmpty else { return }
                            text = text.replacingOccurrences(of: searchQuery, with: replaceQuery)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(red: 0, green: 150/255, blue: 136/255))
                    }
                    .padding(10)
                    .background(Color(red: 24/255, green: 27/255, blue: 32/255))
                }

                TextEditor(text: $text)
                    .font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .background(Color(red: 15/255, green: 17/255, blue: 21/255))
                    .foregroundColor(.white)
                    .padding(8)
            }
            .background(Color(red: 15/255, green: 17/255, blue: 21/255))
            .navigationTitle(fileURL.lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if savedBadge {
                        Text("Saved")
                            .font(.caption.bold())
                            .foregroundColor(.green)
                    }
                    Button {
                        showFind.toggle()
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    Button("Save") {
                        try? Data(text.utf8).write(to: fileURL)
                        savedBadge = true
                        Task {
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            savedBadge = false
                        }
                    }
                    .fontWeight(.bold)
                }
            }
        }
        .onAppear {
            if let d = try? Data(contentsOf: fileURL), let s = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .ascii) {
                text = s
            }
        }
    }
}

// MARK: - Hex Viewer Sheet
struct HexViewerSheet: View {
    let fileURL: URL
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [(offset: String, hex: String, ascii: String)] = []
    @State private var totalBytes: Int = 0

    var body: some View {
        NavigationStack {
            List {
                if totalBytes > 65536 {
                    Text("Showing first 64 KB of \(ByteCountFormatter.string(fromByteCount: Int64(totalBytes), countStyle: .file))")
                        .font(.caption)
                        .foregroundColor(.orange)
                        .listRowBackground(Color(red: 24/255, green: 27/255, blue: 32/255))
                }
                ForEach(rows, id: \.offset) { row in
                    HStack(spacing: 12) {
                        Text(row.offset)
                            .foregroundColor(Color(red: 38/255, green: 166/255, blue: 154/255))
                        Text(row.hex)
                            .foregroundColor(.white)
                        Spacer()
                        Text(row.ascii)
                            .foregroundColor(.white.opacity(0.65))
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .listRowBackground(Color(red: 15/255, green: 17/255, blue: 21/255))
                }
            }
            .listStyle(.plain)
            .background(Color(red: 15/255, green: 17/255, blue: 21/255))
            .navigationTitle("Hex: \(fileURL.lastPathComponent)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .onAppear { loadHex() }
    }

    private func loadHex() {
        guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else { return }
        totalBytes = data.count
        let limit = min(data.count, 65536)
        var built: [(String, String, String)] = []
        var offset = 0
        while offset < limit {
            let end = min(limit, offset + 16)
            let slice = data.subdata(in: offset..<end)
            let hexStr = slice.map { String(format: "%02X", $0) }.joined(separator: " ")
            let asciiStr = slice.map { b -> String in
                (b >= 32 && b <= 126) ? String(UnicodeScalar(b)) : "."
            }.joined()
            built.append((String(format: "%08X", offset), hexStr, asciiStr))
            offset += 16
        }
        rows = built
    }
}

// MARK: - ZIP / IPA / APK Archive Browser Sheet
struct ZipBrowserSheet: View {
    let archiveURL: URL
    let extractDestination: URL
    let onExtracted: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var entries: [ZipEntry] = []
    @State private var searchText: String = ""
    @State private var errorMsg: String?
    @State private var previewText: String?

    var filtered: [ZipEntry] {
        if searchText.isEmpty { return entries }
        return entries.filter { $0.path.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let err = errorMsg {
                    Text(err)
                        .foregroundColor(.red)
                        .padding()
                } else {
                    List(filtered) { entry in
                        Button {
                            if !entry.isDirectory {
                                if let d = try? ZipEngine.extractEntryData(from: archiveURL, entry: entry),
                                   let s = String(data: d.prefix(32768), encoding: .utf8) {
                                    previewText = s
                                } else {
                                    previewText = "[Binary entry: \(entry.uncompressedSize) bytes]"
                                }
                            }
                        } label: {
                            HStack {
                                Image(systemName: entry.isDirectory ? "folder.fill" : "doc.fill")
                                    .foregroundColor(entry.isDirectory ? Color(red: 38/255, green: 166/255, blue: 154/255) : .white.opacity(0.75))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.path)
                                        .font(.caption.monospaced())
                                        .foregroundColor(.white)
                                        .lineLimit(2)
                                    if !entry.isDirectory {
                                        Text("\(ByteCountFormatter.string(fromByteCount: Int64(entry.uncompressedSize), countStyle: .file)) (compressed: \(ByteCountFormatter.string(fromByteCount: Int64(entry.compressedSize), countStyle: .file)))")
                                            .font(.caption2)
                                            .foregroundColor(.white.opacity(0.55))
                                    }
                                }
                            }
                        }
                        .listRowBackground(Color(red: 18/255, green: 20/255, blue: 25/255))
                    }
                    .listStyle(.plain)
                }
            }
            .searchable(text: $searchText, prompt: "Filter archive entries")
            .background(Color(red: 18/255, green: 20/255, blue: 25/255))
            .navigationTitle("\(archiveURL.lastPathComponent) (\(entries.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Extract to Opposite") {
                        let folder = extractDestination.appendingPathComponent(archiveURL.deletingPathExtension().lastPathComponent)
                        let count = (try? ZipEngine.extractAll(from: archiveURL, to: folder)) ?? 0
                        onExtracted(count)
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
            .alert("Entry Preview", isPresented: Binding(get: { previewText != nil }, set: { if !$0 { previewText = nil } })) {
                Button("OK") { previewText = nil }
            } message: {
                Text(previewText ?? "")
            }
        }
        .onAppear {
            do {
                entries = try ZipEngine.listEntries(at: archiveURL)
            } catch {
                errorMsg = error.localizedDescription
            }
        }
    }
}

// MARK: - SQLite Database Viewer Sheet
struct SQLiteViewerSheet: View {
    let dbURL: URL
    @Environment(\.dismiss) private var dismiss
    @State private var tables: [String] = []
    @State private var selectedTable: String = ""
    @State private var rows: [[String]] = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !tables.isEmpty {
                    Picker("Table", selection: $selectedTable) {
                        ForEach(tables, id: \.self) { t in
                            Text(t).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(10)
                    .onChange(of: selectedTable) { newVal in
                        loadRows(table: newVal)
                    }
                }

                List(Array(rows.enumerated()), id: \.offset) { _, row in
                    Text(row.joined(separator: " | "))
                        .font(.caption.monospaced())
                        .foregroundColor(.white)
                        .listRowBackground(Color(red: 18/255, green: 20/255, blue: 25/255))
                }
                .listStyle(.plain)
            }
            .background(Color(red: 18/255, green: 20/255, blue: 25/255))
            .navigationTitle("SQLite: \(dbURL.lastPathComponent)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .onAppear { loadTables() }
    }

    private func loadTables() {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name;", -1, &stmt, nil) == SQLITE_OK {
            var found: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let c = sqlite3_column_text(stmt, 0) {
                    found.append(String(cString: c))
                }
            }
            tables = found
            if let first = found.first {
                selectedTable = first
                loadRows(table: first)
            }
        }
        sqlite3_finalize(stmt)
    }

    private func loadRows(table: String) {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return }
        defer { sqlite3_close(db) }
        let safeTable = table.replacingOccurrences(of: "\"", with: "")
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT * FROM \"\(safeTable)\" LIMIT 200;", -1, &stmt, nil) == SQLITE_OK {
            let colCount = sqlite3_column_count(stmt)
            var result: [[String]] = []
            var headers: [String] = []
            for i in 0..<colCount {
                headers.append(sqlite3_column_name(stmt, i).map { String(cString: $0) } ?? "col\(i)")
            }
            result.append(headers)
            while sqlite3_step(stmt) == SQLITE_ROW {
                var r: [String] = []
                for i in 0..<colCount {
                    if let c = sqlite3_column_text(stmt, i) {
                        r.append(String(cString: c))
                    } else {
                        r.append("NULL")
                    }
                }
                result.append(r)
            }
            rows = result
        }
        sqlite3_finalize(stmt)
    }
}

// MARK: - File Properties & Checksums Sheet
struct FilePropertiesSheet: View {
    let entry: FileEntry
    let onOpenHex: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var hashes: (md5: String, sha1: String, sha256: String) = ("Calculating...", "Calculating...", "Calculating...")

    var body: some View {
        NavigationStack {
            List {
                Section("Info") {
                    LabeledContent("Name", value: entry.name)
                    LabeledContent("Path", value: entry.url.path)
                    LabeledContent("Size", value: entry.formattedSize)
                    if let d = entry.modifiedDate {
                        LabeledContent("Modified", value: d.formatted())
                    }
                }
                if !entry.isDirectory {
                    Section("Checksums") {
                        LabeledContent("MD5", value: hashes.md5)
                        LabeledContent("SHA-1", value: hashes.sha1)
                        LabeledContent("SHA-256", value: hashes.sha256)
                    }
                    Section("Tools") {
                        Button("Open in Hex Viewer") {
                            dismiss()
                            onOpenHex()
                        }
                    }
                }
            }
            .navigationTitle("Properties")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .task {
            if !entry.isDirectory {
                let h = DualPaneController.computeHashes(for: entry.url)
                hashes = h
            }
        }
    }
}

// MARK: - iPadOS Files Importer
struct DocumentImporter: UIViewControllerRepresentable {
    let destinationFolder: URL
    let onImported: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(destinationFolder: destinationFolder, onImported: onImported) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let destinationFolder: URL
        let onImported: (Int) -> Void

        init(destinationFolder: URL, onImported: @escaping (Int) -> Void) {
            self.destinationFolder = destinationFolder
            self.onImported = onImported
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            let fm = FileManager.default
            var count = 0
            for src in urls {
                let dst = destinationFolder.appendingPathComponent(src.lastPathComponent)
                try? fm.removeItem(at: dst)
                if (try? fm.copyItem(at: src, to: dst)) != nil {
                    count += 1
                }
            }
            onImported(count)
        }
    }
}
