import Foundation
import Compression

enum ZipEngine {
    /// Parses the Central Directory of any ZIP/IPA/APK file without external dependencies.
    static func listEntries(at archiveURL: URL) throws -> [ZipEntry] {
        let data = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
        let count = data.count
        guard count >= 22 else { throw NSError(domain: "ZipEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid ZIP archive"]) }

        // Find End of Central Directory (PK\x05\x06) scanning backwards up to 64KB
        let minOffset = max(0, count - 65557)
        var eocdOffset: Int? = nil
        var idx = count - 22
        while idx >= minOffset {
            if data[idx] == 0x50 && data[idx + 1] == 0x4B && data[idx + 2] == 0x05 && data[idx + 3] == 0x06 {
                eocdOffset = idx
                break
            }
            idx -= 1
        }
        guard let eocd = eocdOffset else {
            throw NSError(domain: "ZipEngine", code: 2, userInfo: [NSLocalizedDescriptionKey: "Central directory not found"])
        }

        let totalEntries = Int(readUInt16(data, eocd + 10))
        let cdOffset = Int(readUInt32(data, eocd + 16))
        var cursor = cdOffset
        var entries: [ZipEntry] = []
        entries.reserveCapacity(totalEntries)

        for _ in 0..<totalEntries {
            guard cursor + 46 <= count else { break }
            guard data[cursor] == 0x50 && data[cursor + 1] == 0x4B && data[cursor + 2] == 0x01 && data[cursor + 3] == 0x02 else { break }

            let method = readUInt16(data, cursor + 10)
            let compSize = readUInt32(data, cursor + 20)
            let uncompSize = readUInt32(data, cursor + 24)
            let nameLen = Int(readUInt16(data, cursor + 28))
            let extraLen = Int(readUInt16(data, cursor + 30))
            let commentLen = Int(readUInt16(data, cursor + 32))
            let localOffset = readUInt32(data, cursor + 42)

            let nameStart = cursor + 46
            let nameEnd = min(count, nameStart + nameLen)
            let nameData = data.subdata(in: nameStart..<nameEnd)
            let path = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .ascii) ?? "entry"

            entries.append(ZipEntry(
                path: path,
                compressionMethod: method,
                compressedSize: compSize,
                uncompressedSize: uncompSize,
                localHeaderOffset: localOffset,
                isDirectory: path.hasSuffix("/")
            ))

            cursor = nameStart + nameLen + extraLen + commentLen
        }
        return entries
    }

    /// Reads raw decompressed bytes for a single entry inside a ZIP/IPA/APK.
    static func extractEntryData(from archiveURL: URL, entry: ZipEntry) throws -> Data {
        let data = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
        let lh = Int(entry.localHeaderOffset)
        guard lh + 30 <= data.count,
              data[lh] == 0x50 && data[lh + 1] == 0x4B && data[lh + 2] == 0x03 && data[lh + 3] == 0x04 else {
            throw NSError(domain: "ZipEngine", code: 3, userInfo: [NSLocalizedDescriptionKey: "Invalid local file header"])
        }
        let nameLen = Int(readUInt16(data, lh + 26))
        let extraLen = Int(readUInt16(data, lh + 28))
        let payloadStart = lh + 30 + nameLen + extraLen
        let payloadEnd = payloadStart + Int(entry.compressedSize)
        guard payloadEnd <= data.count else {
            throw NSError(domain: "ZipEngine", code: 4, userInfo: [NSLocalizedDescriptionKey: "Corrupt entry bounds"])
        }

        let payload = data.subdata(in: payloadStart..<payloadEnd)
        if entry.compressionMethod == 0 {
            return payload
        } else if entry.compressionMethod == 8 {
            return try inflateRawDeflate(payload, expectedSize: Int(entry.uncompressedSize))
        } else {
            throw NSError(domain: "ZipEngine", code: 5, userInfo: [NSLocalizedDescriptionKey: "Unsupported compression method \(entry.compressionMethod)"])
        }
    }

    /// Extracts all entries in a ZIP/IPA/APK into destinationFolder.
    static func extractAll(from archiveURL: URL, to destinationFolder: URL) throws -> Int {
        let entries = try listEntries(at: archiveURL)
        let fm = FileManager.default
        var extracted = 0
        for entry in entries {
            let safeRel = entry.path.replacingOccurrences(of: "..", with: "_")
            let target = destinationFolder.appendingPathComponent(safeRel)
            if entry.isDirectory {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
            } else {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                let bytes = try extractEntryData(from: archiveURL, entry: entry)
                try bytes.write(to: target)
                extracted += 1
            }
        }
        return extracted
    }

    /// Creates a standard stored/deflated ZIP archive from selected files/folders.
    static func createZip(from sources: [URL], to outputURL: URL) throws {
        let fm = FileManager.default
        var filesToPack: [(relPath: String, data: Data)] = []

        for src in sources {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: src.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let baseName = src.lastPathComponent
                if let enumerator = fm.enumerator(at: src, includingPropertiesForKeys: [.isRegularFileKey]) {
                    for case let fileURL as URL in enumerator {
                        let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey])
                        if vals?.isRegularFile == true {
                            let rel = baseName + "/" + fileURL.path.replacingOccurrences(of: src.path + "/", with: "")
                            if let d = try? Data(contentsOf: fileURL) {
                                filesToPack.append((rel, d))
                            }
                        }
                    }
                }
            } else if let d = try? Data(contentsOf: src) {
                filesToPack.append((src.lastPathComponent, d))
            }
        }

        var archive = Data()
        var centralDir = Data()

        for item in filesToPack {
            let nameData = Data(item.relPath.utf8)
            let crc = crc32(item.data)
            let localOffset = UInt32(archive.count)
            let rawSize = UInt32(item.data.count)

            // Local file header (method 0 = Store for maximum compatibility)
            archive.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])
            appendUInt16(&archive, 20)
            appendUInt16(&archive, 0)
            appendUInt16(&archive, 0) // Store
            appendUInt16(&archive, 0)
            appendUInt16(&archive, 0)
            appendUInt32(&archive, crc)
            appendUInt32(&archive, rawSize)
            appendUInt32(&archive, rawSize)
            appendUInt16(&archive, UInt16(nameData.count))
            appendUInt16(&archive, 0)
            archive.append(nameData)
            archive.append(item.data)

            // Central directory header
            centralDir.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])
            appendUInt16(&centralDir, 20)
            appendUInt16(&centralDir, 20)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt32(&centralDir, crc)
            appendUInt32(&centralDir, rawSize)
            appendUInt32(&centralDir, rawSize)
            appendUInt16(&centralDir, UInt16(nameData.count))
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt32(&centralDir, 0)
            appendUInt32(&centralDir, localOffset)
            centralDir.append(nameData)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDir.count)
        archive.append(centralDir)

        // End of central directory
        archive.append(contentsOf: [0x50, 0x4B, 0x05, 0x06])
        appendUInt16(&archive, 0)
        appendUInt16(&archive, 0)
        appendUInt16(&archive, UInt16(filesToPack.count))
        appendUInt16(&archive, UInt16(filesToPack.count))
        appendUInt32(&archive, cdSize)
        appendUInt32(&archive, cdOffset)
        appendUInt16(&archive, 0)

        try archive.write(to: outputURL)
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int) throws -> Data {
        let cap = max(expectedSize, compressed.count * 4, 4096)
        var out = Data(count: cap)
        let decodedSize = compressed.withUnsafeBytes { srcPtr -> Int in
            out.withUnsafeMutableBytes { dstPtr -> Int in
                guard let src = srcPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let dst = dstPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                return compression_decode_buffer(dst, cap, src, compressed.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard decodedSize > 0 || expectedSize == 0 else {
            throw NSError(domain: "ZipEngine", code: 6, userInfo: [NSLocalizedDescriptionKey: "Deflate decompression failed"])
        }
        out.count = decodedSize
        return out
    }

    private static func readUInt16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8) | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
    }

    private static func appendUInt16(_ data: inout Data, _ v: UInt16) {
        data.append(UInt8(v & 0xFF))
        data.append(UInt8((v >> 8) & 0xFF))
    }

    private static func appendUInt32(_ data: inout Data, _ v: UInt32) {
        data.append(UInt8(v & 0xFF))
        data.append(UInt8((v >> 8) & 0xFF))
        data.append(UInt8((v >> 16) & 0xFF))
        data.append(UInt8((v >> 24) & 0xFF))
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc >> 1) ^ ((crc & 1) != 0 ? 0xEDB88320 : 0)
            }
        }
        return ~crc
    }
}
