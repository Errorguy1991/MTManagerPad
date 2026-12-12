import Foundation
import Network
import SwiftUI

enum NetworkProtocolType: String, Codable, CaseIterable, Identifiable {
    case ftp = "FTP"
    case webdav = "WebDAV"
    var id: String { rawValue }
    var defaultPort: Int { self == .ftp ? 21 : 443 }
}

struct NetworkAccount: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var proto: NetworkProtocolType
    var host: String
    var port: Int
    var username: String
    var password: String
    var basePath: String = "/"
}

struct RemoteEntry: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let path: String
    let isDirectory: Bool
    let sizeText: String
}

@MainActor
final class NetworkStorageStore: ObservableObject {
    @Published var accounts: [NetworkAccount] = []
    private let key = "mt_network_accounts_v1"

    init() { load() }

    func add(_ account: NetworkAccount) {
        accounts.append(account)
        save()
    }

    func remove(at offsets: IndexSet) {
        accounts.remove(atOffsets: offsets)
        save()
    }

    private func load() {
        guard let d = UserDefaults.standard.data(forKey: key),
              let arr = try? JSONDecoder().decode([NetworkAccount].self, from: d) else { return }
        accounts = arr
    }

    private func save() {
        if let d = try? JSONEncoder().encode(accounts) {
            UserDefaults.standard.set(d, forKey: key)
        }
    }
}

// MARK: - Pure Swift FTP Client (NWConnection + PASV)
enum FTPClient {
    static func list(account: NetworkAccount, path: String) async throws -> [RemoteEntry] {
        let conn = try await connectAndAuth(account: account)
        defer { conn.cancel() }

        _ = try await sendCommand(conn, "TYPE I")
        let target = path.isEmpty ? "/" : path
        _ = try await sendCommand(conn, "CWD \(target)")
        let pasvResp = try await sendCommand(conn, "PASV")
        let (dataHost, dataPort) = try parsePASV(pasvResp, fallbackHost: account.host)
        let dataConn = try await openConnection(host: dataHost, port: dataPort)
        defer { dataConn.cancel() }

        _ = try await sendCommand(conn, "LIST")
        let rawData = try await readAll(dataConn)
        _ = try? await readResponse(conn)

        let text = String(data: rawData, encoding: .utf8) ?? String(data: rawData, encoding: .ascii) ?? ""
        return parseUnixList(text, parentPath: target)
    }

    static func download(account: NetworkAccount, remotePath: String, to localURL: URL) async throws {
        let conn = try await connectAndAuth(account: account)
        defer { conn.cancel() }

        _ = try await sendCommand(conn, "TYPE I")
        let pasvResp = try await sendCommand(conn, "PASV")
        let (dataHost, dataPort) = try parsePASV(pasvResp, fallbackHost: account.host)
        let dataConn = try await openConnection(host: dataHost, port: dataPort)
        defer { dataConn.cancel() }

        let resp = try await sendCommand(conn, "RETR \(remotePath)")
        guard resp.hasPrefix("1") || resp.hasPrefix("2") else {
            throw NSError(domain: "FTP", code: 2, userInfo: [NSLocalizedDescriptionKey: resp])
        }
        let bytes = try await readAll(dataConn)
        try bytes.write(to: localURL)
    }

    static func upload(account: NetworkAccount, localURL: URL, to remotePath: String) async throws {
        let bytes = try Data(contentsOf: localURL)
        let conn = try await connectAndAuth(account: account)
        defer { conn.cancel() }

        _ = try await sendCommand(conn, "TYPE I")
        let pasvResp = try await sendCommand(conn, "PASV")
        let (dataHost, dataPort) = try parsePASV(pasvResp, fallbackHost: account.host)
        let dataConn = try await openConnection(host: dataHost, port: dataPort)

        let resp = try await sendCommand(conn, "STOR \(remotePath)")
        guard resp.hasPrefix("1") || resp.hasPrefix("2") else {
            dataConn.cancel()
            throw NSError(domain: "FTP", code: 3, userInfo: [NSLocalizedDescriptionKey: resp])
        }
        try await sendData(dataConn, data: bytes)
        dataConn.cancel()
        _ = try? await readResponse(conn)
    }

    static func delete(account: NetworkAccount, remotePath: String, isDir: Bool) async throws {
        let conn = try await connectAndAuth(account: account)
        defer { conn.cancel() }
        let cmd = isDir ? "RMD \(remotePath)" : "DELE \(remotePath)"
        let resp = try await sendCommand(conn, cmd)
        guard resp.hasPrefix("2") else {
            throw NSError(domain: "FTP", code: 4, userInfo: [NSLocalizedDescriptionKey: resp])
        }
    }

    static func mkdir(account: NetworkAccount, remotePath: String) async throws {
        let conn = try await connectAndAuth(account: account)
        defer { conn.cancel() }
        let resp = try await sendCommand(conn, "MKD \(remotePath)")
        guard resp.hasPrefix("2") else {
            throw NSError(domain: "FTP", code: 5, userInfo: [NSLocalizedDescriptionKey: resp])
        }
    }

    private static func connectAndAuth(account: NetworkAccount) async throws -> NWConnection {
        let conn = try await openConnection(host: account.host, port: account.port)
        _ = try await readResponse(conn)
        let user = account.username.isEmpty ? "anonymous" : account.username
        let uResp = try await sendCommand(conn, "USER \(user)")
        if uResp.hasPrefix("331") {
            let pResp = try await sendCommand(conn, "PASS \(account.password)")
            guard pResp.hasPrefix("230") || pResp.hasPrefix("2") else {
                conn.cancel()
                throw NSError(domain: "FTP", code: 1, userInfo: [NSLocalizedDescriptionKey: "Auth failed: \(pResp)"])
            }
        }
        return conn
    }

    private static func openConnection(host: String, port: Int) async throws -> NWConnection {
        let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) ?? NWEndpoint.Port(rawValue: 21)!
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        return try await withCheckedThrowingContinuation { cont in
            var resumed = false
            conn.stateUpdateHandler = { (state: NWConnection.State) in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    cont.resume(returning: conn)
                case .failed(let err):
                    resumed = true
                    cont.resume(throwing: err)
                default: break
                }
            }
            conn.start(queue: .global(qos: .userInitiated))
        }
    }

    private static func sendCommand(_ conn: NWConnection, _ cmd: String) async throws -> String {
        try await sendData(conn, data: Data("\(cmd)\r\n".utf8))
        return try await readResponse(conn)
    }

    private static func sendData(_ conn: NWConnection, data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: data, completion: .contentProcessed { err in
                if let err = err { cont.resume(throwing: err) } else { cont.resume() }
            })
        }
    }

    private static func readResponse(_ conn: NWConnection) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, err in
                if let err = err { cont.resume(throwing: err); return }
                let str = String(data: data ?? Data(), encoding: .utf8) ?? ""
                cont.resume(returning: str.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }

    private static func readAll(_ conn: NWConnection) async throws -> Data {
        var acc = Data()
        while true {
            let chunk: (Data?, Bool) = try await withCheckedThrowingContinuation { cont in
                conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, err in
                    if let err = err { cont.resume(throwing: err) } else { cont.resume(returning: (data, isComplete)) }
                }
            }
            if let d = chunk.0, !d.isEmpty { acc.append(d) }
            if chunk.1 || chunk.0 == nil || chunk.0?.isEmpty == true { break }
        }
        return acc
    }

    private static func parsePASV(_ resp: String, fallbackHost: String) throws -> (String, Int) {
        guard let start = resp.firstIndex(of: "("), let end = resp.firstIndex(of: ")") else {
            throw NSError(domain: "FTP", code: 6, userInfo: [NSLocalizedDescriptionKey: "Invalid PASV: \(resp)"])
        }
        let inner = resp[resp.index(after: start)..<end]
        let parts = inner.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 6 else {
            throw NSError(domain: "FTP", code: 7, userInfo: [NSLocalizedDescriptionKey: "Invalid PASV tuple"])
        }
        let port = (parts[4] << 8) + parts[5]
        return (fallbackHost, port)
    }

    private static func parseUnixList(_ text: String, parentPath: String) -> [RemoteEntry] {
        let base = parentPath.hasSuffix("/") ? parentPath : parentPath + "/"
        var items: [RemoteEntry] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            let cols = trimmed.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: true)
            guard cols.count >= 9 else { continue }
            let perms = String(cols[0])
            let size = Int64(cols[4]) ?? 0
            let name = String(cols[8])
            if name == "." || name == ".." { continue }
            let isDir = perms.hasPrefix("d")
            items.append(RemoteEntry(
                name: name,
                path: base + name,
                isDirectory: isDir,
                sizeText: isDir ? "Folder" : ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
            ))
        }
        return items.sorted { ($0.isDirectory ? 0 : 1, $0.name) < ($1.isDirectory ? 0 : 1, $1.name) }
    }
}

// MARK: - WebDAV Client
enum WebDAVClient {
    static func baseURL(for account: NetworkAccount, path: String) -> URL? {
        let scheme = account.port == 443 ? "https" : "http"
        let clean = path.hasPrefix("/") ? path : "/" + path
        return URL(string: "\(scheme)://\(account.host):\(account.port)\(clean)")
    }

    private static func authHeader(for account: NetworkAccount) -> String? {
        guard !account.username.isEmpty else { return nil }
        let raw = "\(account.username):\(account.password)"
        return "Basic " + Data(raw.utf8).base64EncodedString()
    }

    static func list(account: NetworkAccount, path: String) async throws -> [RemoteEntry] {
        guard let url = baseURL(for: account, path: path) else { return [] }
        var req = URLRequest(url: url)
        req.httpMethod = "PROPFIND"
        req.setValue("1", forHTTPHeaderField: "Depth")
        if let auth = authHeader(for: account) { req.setValue(auth, forHTTPHeaderField: "Authorization") }
        let (data, _) = try await URLSession.shared.data(for: req)
        let xml = String(data: data, encoding: .utf8) ?? ""
        // Simple href extraction
        var entries: [RemoteEntry] = []
        let pattern = "<(?:D:|d:|)href>([^<]+)</(?:D:|d:|)href>"
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let matches = regex.matches(in: xml, range: NSRange(xml.startIndex..., in: xml))
            for m in matches.dropFirst() {
                if let r = Range(m.range(at: 1), in: xml) {
                    let href = String(xml[r]).removingPercentEncoding ?? String(xml[r])
                    let isDir = href.hasSuffix("/")
                    let name = URL(fileURLWithPath: href).lastPathComponent
                    if !name.isEmpty {
                        entries.append(RemoteEntry(name: name, path: href, isDirectory: isDir, sizeText: isDir ? "Folder" : "File"))
                    }
                }
            }
        }
        return entries
    }

    static func download(account: NetworkAccount, remotePath: String, to localURL: URL) async throws {
        guard let url = baseURL(for: account, path: remotePath) else { return }
        var req = URLRequest(url: url)
        if let auth = authHeader(for: account) { req.setValue(auth, forHTTPHeaderField: "Authorization") }
        let (data, _) = try await URLSession.shared.data(for: req)
        try data.write(to: localURL)
    }

    static func upload(account: NetworkAccount, localURL: URL, to remotePath: String) async throws {
        guard let url = baseURL(for: account, path: remotePath) else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.httpBody = try Data(contentsOf: localURL)
        if let auth = authHeader(for: account) { req.setValue(auth, forHTTPHeaderField: "Authorization") }
        _ = try await URLSession.shared.data(for: req)
    }
}

// MARK: - Network Storage Browser Sheet
struct NetworkBrowserSheet: View {
    let account: NetworkAccount
    let localFolder: URL
    let onLocalUpdated: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var currentPath: String
    @State private var entries: [RemoteEntry] = []
    @State private var isLoading = true
    @State private var statusText: String?

    init(account: NetworkAccount, localFolder: URL, onLocalUpdated: @escaping () -> Void) {
        self.account = account
        self.localFolder = localFolder
        self.onLocalUpdated = onLocalUpdated
        _currentPath = State(initialValue: account.basePath.isEmpty ? "/" : account.basePath)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let status = statusText {
                    Text(status)
                        .font(.caption)
                        .foregroundColor(Color(red: 33/255, green: 150/255, blue: 243/255))
                        .padding(8)
                }
                if isLoading {
                    Spacer()
                    ProgressView("Connecting to \(account.host)...")
                    Spacer()
                } else {
                    List {
                        if currentPath != "/" {
                            Button(".. (Parent)") {
                                let parent = (currentPath as NSString).deletingLastPathComponent
                                currentPath = parent.isEmpty ? "/" : parent
                                Task { await load() }
                            }
                        }
                        ForEach(entries) { entry in
                            HStack {
                                Image(systemName: entry.isDirectory ? "folder.fill" : "doc.fill")
                                    .foregroundColor(entry.isDirectory ? Color(red: 33/255, green: 150/255, blue: 243/255) : .secondary)
                                VStack(alignment: .leading) {
                                    Text(entry.name).font(.subheadline)
                                    Text(entry.sizeText).font(.caption2).foregroundColor(.secondary)
                                }
                                Spacer()
                                if !entry.isDirectory {
                                    Button("Download") {
                                        Task { await download(entry) }
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if entry.isDirectory {
                                    currentPath = entry.path
                                    Task { await load() }
                                }
                            }
                            .contextMenu {
                                if !entry.isDirectory {
                                    Button("Download to Active Pane") { Task { await download(entry) } }
                                }
                                if account.proto == .ftp {
                                    Button("Delete", role: .destructive) { Task { await deleteRemote(entry) } }
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("\(account.proto.rawValue): \(account.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        statusText = nil
        do {
            if account.proto == .ftp {
                entries = try await FTPClient.list(account: account, path: currentPath)
            } else {
                entries = try await WebDAVClient.list(account: account, path: currentPath)
            }
        } catch {
            statusText = "Error: \(error.localizedDescription)"
        }
        isLoading = false
    }

    private func download(_ entry: RemoteEntry) async {
        let dst = localFolder.appendingPathComponent(entry.name)
        do {
            if account.proto == .ftp {
                try await FTPClient.download(account: account, remotePath: entry.path, to: dst)
            } else {
                try await WebDAVClient.download(account: account, remotePath: entry.path, to: dst)
            }
            onLocalUpdated()
            statusText = "Downloaded '\(entry.name)'"
        } catch {
            statusText = "Download error: \(error.localizedDescription)"
        }
    }

    private func deleteRemote(_ entry: RemoteEntry) async {
        do {
            try await FTPClient.delete(account: account, remotePath: entry.path, isDir: entry.isDirectory)
            await load()
        } catch {
            statusText = "Delete error: \(error.localizedDescription)"
        }
    }
}

// MARK: - Add Network Storage Sheet
struct AddNetworkStorageSheet: View {
    let onSave: (NetworkAccount) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var proto: NetworkProtocolType = .ftp
    @State private var host = ""
    @State private var port = "21"
    @State private var username = ""
    @State private var password = ""
    @State private var basePath = "/"

    var body: some View {
        NavigationStack {
            Form {
                Picker("Protocol", selection: $proto) {
                    ForEach(NetworkProtocolType.allCases) { p in Text(p.rawValue).tag(p) }
                }
                .onChange(of: proto) { p in port = String(p.defaultPort) }

                TextField("Display Name (e.g. Home NAS)", text: $name)
                TextField("Host / IP (e.g. 192.168.1.10)", text: $host)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                TextField("Port", text: $port)
                    .keyboardType(.numberPad)
                TextField("Username", text: $username)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                SecureField("Password", text: $password)
                TextField("Remote Path", text: $basePath)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
            .navigationTitle("Add Network Storage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        let acc = NetworkAccount(
                            name: name.isEmpty ? host : name,
                            proto: proto,
                            host: host.trimmingCharacters(in: .whitespacesAndNewlines),
                            port: Int(port) ?? proto.defaultPort,
                            username: username,
                            password: password,
                            basePath: basePath.isEmpty ? "/" : basePath
                        )
                        onSave(acc)
                        dismiss()
                    }
                    .disabled(host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .fontWeight(.bold)
                }
            }
        }
    }
}
