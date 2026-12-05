import Foundation
import ImageIO
import UniformTypeIdentifiers
import UIKit

/// Private, per-account file storage inside the app sandbox. Originals are written once and never overwritten.
nonisolated struct UserStorage: Sendable {
    let userID: UUID

    var root: URL {
        URL.applicationSupportDirectory
            .appending(path: "Accounts", directoryHint: .isDirectory)
            .appending(path: userID.uuidString, directoryHint: .isDirectory)
    }
    var originals: URL { root.appending(path: "Originals", directoryHint: .isDirectory) }
    var versions: URL { root.appending(path: "Versions", directoryHint: .isDirectory) }
    var references: URL { root.appending(path: "References", directoryHint: .isDirectory) }
    var thumbnails: URL { root.appending(path: "Thumbnails", directoryHint: .isDirectory) }
    var storeURL: URL { root.appending(path: "studio.store") }

    func prepare() {
        let fm = FileManager.default
        for dir in [root, originals, versions, references, thumbnails] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var rootURL = root
        try? rootURL.setResourceValues(values)
    }

    enum Folder: String { case originals, versions, references }

    func url(_ folder: Folder, _ name: String) -> URL {
        switch folder {
        case .originals: originals.appending(path: name)
        case .versions: versions.appending(path: name)
        case .references: references.appending(path: name)
        }
    }

    func thumbURL(_ name: String) -> URL { thumbnails.appending(path: name) }

    /// Writes new data under a fresh name. Never replaces an existing file.
    func writeNew(_ data: Data, folder: Folder, ext: String) throws -> String {
        prepare()
        let name = "\(UUID().uuidString).\(ext)"
        let target = url(folder, name)
        guard !FileManager.default.fileExists(atPath: target.path) else { throw CocoaError(.fileWriteFileExists) }
        try data.write(to: target, options: [.withoutOverwriting, .completeFileProtection])
        return name
    }

    func makeThumbnail(from source: URL, maxPixel: Int = 480) -> String? {
        guard let cg = Self.downsample(url: source, maxPixel: maxPixel),
              let data = UIImage(cgImage: cg).jpegData(compressionQuality: 0.82) else { return nil }
        let name = "\(UUID().uuidString).jpg"
        do {
            try data.write(to: thumbURL(name), options: [.completeFileProtection])
            return name
        } catch {
            Diagnostics.log("thumbnail_failed")
            return nil
        }
    }

    func remove(_ folder: Folder, _ name: String?) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: url(folder, name))
    }

    func removeThumb(_ name: String?) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: thumbURL(name))
    }

    func deleteEverything() {
        try? FileManager.default.removeItem(at: root)
    }

    func usedBytes() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    static func downsample(url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Normalises imported data to an oriented JPEG/HEIC-safe JPEG so every module reads the same pixels.
    static func normalizedJPEG(from data: Data, maxPixel: Int = 4096) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.95)
    }
}

/// Records errors and events without photos, names or personal data.
nonisolated enum Diagnostics {
    static func log(_ event: String, _ details: [String: String] = [:]) {
        #if DEBUG
        let pairs = details.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " ")
        print("[diag] \(event) \(pairs)")
        #endif
    }
}
