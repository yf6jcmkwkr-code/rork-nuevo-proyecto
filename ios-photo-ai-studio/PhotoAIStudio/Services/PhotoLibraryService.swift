import Foundation
import SwiftData
import ImageIO

/// Imports photos, saves results as new versions and deletes on request. Originals are never modified.
enum PhotoLibraryService {

    static func importPhotos(_ datas: [Data], project: Project?, storage: UserStorage, context: ModelContext) async -> [PhotoAsset] {
        var assets: [PhotoAsset] = []
        for data in datas {
            let saved: (String, String?, Int, Int)? = await Task.detached(priority: .userInitiated) {
                guard let jpeg = UserStorage.normalizedJPEG(from: data),
                      let name = try? storage.writeNew(jpeg, folder: .originals, ext: "jpg") else { return nil }
                let url = storage.url(.originals, name)
                let thumb = storage.makeThumbnail(from: url)
                var w = 0, h = 0
                if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                   let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
                    w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
                    h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
                }
                return (name, thumb, w, h)
            }.value
            guard let (name, thumb, w, h) = saved else {
                Diagnostics.log("import_failed")
                continue
            }
            let asset = PhotoAsset(originalFile: name, thumbFile: thumb, width: w, height: h)
            asset.project = project
            context.insert(asset)
            assets.append(asset)
        }
        try? context.save()
        return assets
    }

    /// The file a new operation should start from: the selected version, or the original.
    static func workingSource(for asset: PhotoAsset, storage: UserStorage) -> URL {
        if let v = asset.selectedVersion { return storage.url(.versions, v.file) }
        return storage.url(.originals, asset.originalFile)
    }

    static func saveVersion(result: OperationResult, request: OperationRequest, summary: String, asset: PhotoAsset, storage: UserStorage, context: ModelContext) async -> PhotoVersion? {
        guard let data = result.jpegData else { return nil }
        let files: (String, String?)? = await Task.detached(priority: .userInitiated) {
            guard let name = try? storage.writeNew(data, folder: .versions, ext: "jpg") else { return nil }
            return (name, storage.makeThumbnail(from: storage.url(.versions, name)))
        }.value
        guard let (name, thumb) = files else { return nil }
        let version = PhotoVersion(
            file: name, thumbFile: thumb, module: request.module.title, summary: summary,
            engineName: result.engineName, engineVersion: result.engineVersion, profileVersion: request.profileVersion,
            durationMs: result.durationMs, warnings: result.warnings.joined(separator: "\n"), instruction: request.instruction
        )
        version.asset = asset
        context.insert(version)
        asset.selectedVersionID = version.id
        try? context.save()
        return version
    }

    static func deleteVersion(_ version: PhotoVersion, storage: UserStorage, context: ModelContext) {
        if let asset = version.asset, asset.selectedVersionID == version.id { asset.selectedVersionID = nil }
        storage.remove(.versions, version.file)
        storage.removeThumb(version.thumbFile)
        context.delete(version)
        try? context.save()
    }

    static func deleteAsset(_ asset: PhotoAsset, storage: UserStorage, context: ModelContext) {
        for v in asset.versions {
            storage.remove(.versions, v.file)
            storage.removeThumb(v.thumbFile)
        }
        storage.remove(.originals, asset.originalFile)
        storage.removeThumb(asset.thumbFile)
        context.delete(asset)
        try? context.save()
    }
}
