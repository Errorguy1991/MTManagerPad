import SwiftUI
import CryptoKit

struct TerminalSheet: View {
    let initialURL: URL
    let onFilesChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var cwd: URL
    @State private var input = ""
    @State private var outputLines: [String] = [
        "MT Manager Terminal Simulator (iPadOS Sandbox)",
        "Type 'help' for available commands."
    ]

    init(initialURL: URL, onFilesChanged: @escaping () -> Void) {
        self.initialURL = initialURL
        self.onFilesChanged = onFilesChanged
        _cwd = State(initialValue: initialURL)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(outputLines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.green)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(12)
                }
                .background(Color.black)

                HStack(spacing: 8) {
                    Text("\(cwd.lastPathComponent) $")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(red: 33/255, green: 150/255, blue: 243/255))
                    TextField("Enter command...", text: $input)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(.white)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit { runCommand() }
                    Button("Run") { runCommand() }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(red: 33/255, green: 150/255, blue: 243/255))
                }
                .padding(10)
                .background(Color(red: 30/255, green: 30/255, blue: 30/255))
            }
            .navigationTitle("Terminal Simulator")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } }
            }
        }
    }

    private func runCommand() {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        outputLines.append("$ \(raw)")
        input = ""

        let parts = raw.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        let cmd = parts[0].lowercased()
        let arg1 = parts.count > 1 ? parts[1] : nil
        let arg2 = parts.count > 2 ? parts[2] : nil
        let fm = FileManager.default

        switch cmd {
        case "help":
            outputLines.append("Commands: pwd, ls, cd <dir>, cat <file>, touch <file>, mkdir <dir>, cp <src> <dst>, mv <src> <dst>, rm <name>, sha256 <file>, md5 <file>, zip <out.zip> <src>, unzip <file.zip>, clear")
        case "clear":
            outputLines.removeAll()
        case "pwd":
            outputLines.append(cwd.path)
        case "ls", "ll":
            let items = (try? fm.contentsOfDirectory(at: cwd, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey])) ?? []
            if items.isEmpty {
                outputLines.append("(empty)")
            } else {
                for u in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    outputLines.append((isDir ? "[DIR]  " : "[FILE] ") + u.lastPathComponent)
                }
            }
        case "cd":
            guard let target = arg1 else { break }
            let next = target == ".." ? cwd.deletingLastPathComponent() : cwd.appendingPathComponent(target)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: next.path, isDirectory: &isDir), isDir.boolValue {
                cwd = next
            } else {
                outputLines.append("cd: no such directory: \(target)")
            }
        case "cat":
            guard let name = arg1 else { break }
            let u = cwd.appendingPathComponent(name)
            if let d = try? Data(contentsOf: u), let s = String(data: d.prefix(16384), encoding: .utf8) {
                outputLines.append(s)
            } else {
                outputLines.append("cat: cannot read \(name)")
            }
        case "touch":
            guard let name = arg1 else { break }
            fm.createFile(atPath: cwd.appendingPathComponent(name).path, contents: Data())
            onFilesChanged()
        case "mkdir":
            guard let name = arg1 else { break }
            try? fm.createDirectory(at: cwd.appendingPathComponent(name), withIntermediateDirectories: true)
            onFilesChanged()
        case "cp":
            guard let s = arg1, let d = arg2 else { break }
            try? fm.copyItem(at: cwd.appendingPathComponent(s), to: cwd.appendingPathComponent(d))
            onFilesChanged()
        case "mv":
            guard let s = arg1, let d = arg2 else { break }
            try? fm.moveItem(at: cwd.appendingPathComponent(s), to: cwd.appendingPathComponent(d))
            onFilesChanged()
        case "rm":
            guard let name = arg1 else { break }
            try? fm.removeItem(at: cwd.appendingPathComponent(name))
            onFilesChanged()
        case "sha256":
            guard let name = arg1, let d = try? Data(contentsOf: cwd.appendingPathComponent(name)) else { break }
            outputLines.append(SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined())
        case "md5":
            guard let name = arg1, let d = try? Data(contentsOf: cwd.appendingPathComponent(name)) else { break }
            outputLines.append(Insecure.MD5.hash(data: d).map { String(format: "%02x", $0) }.joined())
        case "zip":
            guard let outName = arg1, let srcName = arg2 else { break }
            try? ZipEngine.createZip(from: [cwd.appendingPathComponent(srcName)], to: cwd.appendingPathComponent(outName))
            onFilesChanged()
        case "unzip":
            guard let name = arg1 else { break }
            let src = cwd.appendingPathComponent(name)
            let dst = cwd.appendingPathComponent(src.deletingPathExtension().lastPathComponent)
            let count = (try? ZipEngine.extractAll(from: src, to: dst)) ?? 0
            outputLines.append("Extracted \(count) file(s)")
            onFilesChanged()
        default:
            outputLines.append("Unknown command '\(cmd)'. Type 'help'.")
        }
    }
}
