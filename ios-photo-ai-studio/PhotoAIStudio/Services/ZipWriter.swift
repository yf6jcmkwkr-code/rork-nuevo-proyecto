import Foundation

/// Minimal ZIP writer with no dependencies. Entries are stored uncompressed: every file we export
/// is already a compressed JPEG, so the bytes stay identical and the writer stays small and auditable.
nonisolated enum ZipWriter {
    struct Entry {
        let path: String
        let data: Data
    }

    static func write(_ entries: [Entry]) throws -> Data {
        var local = Data()
        var central = Data()
        var offsets: [UInt32] = []
        let (dosTime, dosDate) = dosTimestamp(Date())

        for entry in entries {
            let name = Data(entry.path.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)
            offsets.append(UInt32(local.count))

            var h = Data()
            h += le32(0x04034b50)          // local file header
            h += le16(20)                  // version needed
            h += le16(0x0800)              // UTF-8 names
            h += le16(0)                   // method: stored
            h += le16(dosTime)
            h += le16(dosDate)
            h += le32(crc)
            h += le32(size)                // compressed
            h += le32(size)                // uncompressed
            h += le16(UInt16(name.count))
            h += le16(0)                   // extra length
            local += h
            local += name
            local += entry.data

            var c = Data()
            c += le32(0x02014b50)          // central directory header
            c += le16(20)                  // version made by
            c += le16(20)                  // version needed
            c += le16(0x0800)
            c += le16(0)
            c += le16(dosTime)
            c += le16(dosDate)
            c += le32(crc)
            c += le32(size)
            c += le32(size)
            c += le16(UInt16(name.count))
            c += le16(0)                   // extra
            c += le16(0)                   // comment
            c += le16(0)                   // disk number
            c += le16(0)                   // internal attrs
            c += le32(0)                   // external attrs
            c += le32(offsets.last ?? 0)
            c += name
            central += c
        }

        var end = Data()
        end += le32(0x06054b50)            // end of central directory
        end += le16(0)
        end += le16(0)
        end += le16(UInt16(entries.count))
        end += le16(UInt16(entries.count))
        end += le32(UInt32(central.count))
        end += le32(UInt32(local.count))
        end += le16(0)
        return local + central + end
    }

    // MARK: Helpers

    private static func le16(_ v: UInt16) -> Data {
        withUnsafeBytes(of: v.littleEndian) { Data($0) }
    }

    private static func le32(_ v: UInt32) -> Data {
        withUnsafeBytes(of: v.littleEndian) { Data($0) }
    }

    private static func dosTimestamp(_ date: Date) -> (UInt16, UInt16) {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, min(2107, c.year ?? 1980))
        let d = UInt16((year - 1980) << 9 | (c.month ?? 1) << 5 | (c.day ?? 1))
        let t = UInt16((c.hour ?? 0) << 11 | (c.minute ?? 0) << 5 | (c.second ?? 0) / 2)
        return (t, d)
    }

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}
