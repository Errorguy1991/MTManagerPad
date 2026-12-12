import Foundation
import Network
import SwiftUI

@MainActor
final class RemoteManagerServer: ObservableObject {
    @Published var isRunning = false
    @Published var serverURLText = "Stopped"

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.mtmanagerpad.remotemanager", qos: .userInitiated)
    private var rootFolder: URL?

    func toggle(folder: URL) {
        if isRunning {
            stop()
        } else {
            start(folder: folder)
        }
    }

    func start(folder: URL) {
        stop()
        rootFolder = folder
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let port = NWEndpoint.Port(rawValue: 8080) ?? .any
            let newListener = try NWListener(using: params, on: port)
            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self = self else { return }
                    if case .ready = state, let p = newListener.port?.rawValue {
                        self.isRunning = true
                        let ip = Self.localWiFiIP() ?? "127.0.0.1"
                        self.serverURLText = "http://\(ip):\(p)/"
                    }
                }
            }
            newListener.newConnectionHandler = { [weak self] conn in
                self?.handle(conn, root: folder)
            }
            self.listener = newListener
            newListener.start(queue: queue)
        } catch {
            serverURLText = "Error: \(error.localizedDescription)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
        serverURLText = "Stopped"
    }

    nonisolated private func handle(_ conn: NWConnection, root: URL) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self = self, let data = data else {
                conn.cancel()
                return
            }
            let req = String(data: data, encoding: .utf8) ?? ""
            let first = req.components(separatedBy: "\r\n").first ?? ""
            let parts = first.components(separatedBy: " ")
            let rawPath = parts.count > 1 ? parts[1] : "/"
            let decoded = (rawPath.components(separatedBy: "?").first ?? "/").removingPercentEncoding ?? "/"

            let responseData = self.buildResponse(root: root, path: decoded)
            conn.send(content: responseData, completion: .contentProcessed { _ in conn.cancel() })
        }
    }

    nonisolated private func buildResponse(root: URL, path: String) -> Data {
        let rel = path == "/" ? "" : String(path.dropFirst())
        if rel.contains("..") {
            return http(status: "403 Forbidden", type: "text/plain", body: Data("Forbidden".utf8))
        }
        let target = rel.isEmpty ? root : root.appendingPathComponent(rel)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir) else {
            return http(status: "404 Not Found", type: "text/plain", body: Data("Not Found".utf8))
        }

        if !isDir.boolValue, let fileData = try? Data(contentsOf: target) {
            return http(status: "200 OK", type: "application/octet-stream", body: fileData)
        }

        let items = (try? FileManager.default.contentsOfDirectory(at: target, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey])) ?? []
        var html = "<html><head><meta name='viewport' content='width=device-width,initial-scale=1'><title>MT Manager Remote</title>"
        html += "<style>body{font-family:-apple-system,sans-serif;background:#212121;color:#fff;padding:20px}a{color:#2196F3;text-decoration:none;display:block;padding:8px 0;border-bottom:1px solid #333}</style></head><body>"
        html += "<h2>MT Manager Remote: \(target.lastPathComponent)</h2>"
        if !rel.isEmpty { html += "<a href='../'>.. (Parent)</a>" }
        for u in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let d = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let suffix = d ? "/" : ""
            let name = u.lastPathComponent + suffix
            let href = (rel.isEmpty ? "" : "/" + rel) + "/" + u.lastPathComponent + suffix
            html += "<a href='\(href)'>\(d ? "📁" : "📄") \(name)</a>"
        }
        html += "</body></html>"
        return http(status: "200 OK", type: "text/html; charset=utf-8", body: Data(html.utf8))
    }

    nonisolated private func http(status: String, type: String, body: Data) -> Data {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var d = Data(header.utf8)
        d.append(body)
        return d
    }

    static func localWiFiIP() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddr) == 0, let first = ifaddr {
            for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
                let flags = Int32(ptr.pointee.ifa_flags)
                let addr = ptr.pointee.ifa_addr.pointee
                if (flags & (IFF_UP|IFF_RUNNING|IFF_LOOPBACK)) == (IFF_UP|IFF_RUNNING),
                   addr.sa_family == UInt8(AF_INET) {
                    let name = String(cString: ptr.pointee.ifa_name)
                    if name == "en0" {
                        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        if getnameinfo(ptr.pointee.ifa_addr, socklen_t(addr.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                            address = String(cString: hostname)
                        }
                    }
                }
            }
            freeifaddrs(ifaddr)
        }
        return address
    }
}

struct RemoteManagerSheet: View {
    let folder: URL
    @StateObject private var server = RemoteManagerServer()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: server.isRunning ? "wifi" : "wifi.slash")
                    .font(.system(size: 54))
                    .foregroundColor(server.isRunning ? Color(red: 33/255, green: 150/255, blue: 243/255) : .secondary)

                Text(server.isRunning ? "Remote Manager Running" : "Remote Manager Stopped")
                    .font(.title3.bold())

                Text(server.serverURLText)
                    .font(.headline.monospaced())
                    .padding()
                    .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))

                Text("Serving folder: \(folder.lastPathComponent)\nOpen the URL above on any PC or phone on the same Wi-Fi to browse and download files.")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundColor(.secondary)
                    .padding(.horizontal)

                Button(server.isRunning ? "Stop Service" : "Start Service") {
                    server.toggle(folder: folder)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 33/255, green: 150/255, blue: 243/255))
            }
            .padding()
            .navigationTitle("Remote Manager")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") {
                        server.stop()
                        dismiss()
                    }
                }
            }
        }
    }
}
