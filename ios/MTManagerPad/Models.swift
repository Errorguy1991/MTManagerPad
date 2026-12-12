import Foundation

enum PaneSide: String {
    case left = "Left"
    case right = "Right"

    var opposite: PaneSide { self == .left ? .right : .left }
}

enum SortMode: String, CaseIterable, Identifiable {
    case name = "Name"
    case size = "Size"
    case date = "Date"
    case kind = "Type"

    var id: String { rawValue }
}

struct FileEntry: Identifiable, Hashable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let size: Int64
    let modifiedDate: Date?
    let isHidden: Bool

    var id: URL { url }

    var ext: String {
        url.pathExtension.lowercased()
    }

    var isArchive: Bool {
        ["zip", "ipa", "apk", "jar", "aar"].contains(ext)
    }

    var isSQLite: Bool {
        ["db", "sqlite", "sqlite3"].contains(ext)
    }

    var isImage: Bool {
        ["png", "jpg", "jpeg", "gif", "webp", "heic", "bmp"].contains(ext)
    }

    var formattedSize: String {
        if isDirectory { return "Folder" }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var iconName: String {
        if isDirectory { return "folder.fill" }
        if isArchive { return "doc.zipper" }
        if isSQLite { return "cylinder.split.1x2.fill" }
        if isImage { return "photo.fill" }
        switch ext {
        case "swift", "js", "ts", "py", "go", "kt", "java", "c", "cpp", "h", "html", "css":
            return "chevron.left.forwardslash.chevron.right"
        case "json", "xml", "plist", "yml", "yaml", "toml":
            return "curlybraces"
        case "txt", "md", "log", "csv":
            return "doc.text.fill"
        case "pdf":
            return "doc.richtext.fill"
        case "mp4", "mov", "mkv", "m4v":
            return "film.fill"
        case "mp3", "m4a", "wav", "flac":
            return "music.note"
        default:
            return "doc.fill"
        }
    }
}

struct ZipEntry: Identifiable, Hashable {
    let id = UUID()
    let path: String
    let compressionMethod: UInt16
    let compressedSize: UInt32
    let uncompressedSize: UInt32
    let localHeaderOffset: UInt32
    let isDirectory: Bool
}
