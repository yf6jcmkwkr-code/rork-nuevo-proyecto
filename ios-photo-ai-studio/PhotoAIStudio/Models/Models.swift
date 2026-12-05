import Foundation
import SwiftData

@Model
final class Project {
    var id: UUID = UUID()
    var name: String = ""
    var createdAt: Date = Date()
    @Relationship(deleteRule: .nullify, inverse: \PhotoAsset.project)
    var photos: [PhotoAsset] = []

    init(name: String) {
        self.name = name
    }
}

@Model
final class PhotoAsset {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var originalFile: String = ""
    var thumbFile: String?
    var pixelWidth: Int = 0
    var pixelHeight: Int = 0
    var isFavorite: Bool = false
    var selectedVersionID: UUID?
    var project: Project?
    @Relationship(deleteRule: .cascade, inverse: \PhotoVersion.asset)
    var versions: [PhotoVersion] = []

    init(originalFile: String, thumbFile: String?, width: Int, height: Int) {
        self.originalFile = originalFile
        self.thumbFile = thumbFile
        self.pixelWidth = width
        self.pixelHeight = height
    }

    var sortedVersions: [PhotoVersion] { versions.sorted { $0.createdAt < $1.createdAt } }

    var selectedVersion: PhotoVersion? {
        guard let selectedVersionID else { return nil }
        return versions.first { $0.id == selectedVersionID }
    }

    var displayThumb: String? { selectedVersion?.thumbFile ?? thumbFile }
}

@Model
final class PhotoVersion {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var file: String = ""
    var thumbFile: String?
    var module: String = ""
    var summary: String = ""
    var engineName: String = ""
    var engineVersion: String = ""
    var profileVersion: Int?
    var durationMs: Int = 0
    var warnings: String = ""
    var instruction: String = ""
    var asset: PhotoAsset?

    init(file: String, thumbFile: String?, module: String, summary: String, engineName: String, engineVersion: String, profileVersion: Int?, durationMs: Int, warnings: String, instruction: String) {
        self.file = file
        self.thumbFile = thumbFile
        self.module = module
        self.summary = summary
        self.engineName = engineName
        self.engineVersion = engineVersion
        self.profileVersion = profileVersion
        self.durationMs = durationMs
        self.warnings = warnings
        self.instruction = instruction
    }
}

@Model
final class MasterProfile {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var version: Int = 1
    var confirmedAt: Date?
    var lastAnalyzedAt: Date?
    var distinctiveNotes: String = ""
    @Relationship(deleteRule: .cascade, inverse: \ReferencePhoto.profile)
    var references: [ReferencePhoto] = []
    @Relationship(deleteRule: .cascade, inverse: \ProfileTrait.profile)
    var traits: [ProfileTrait] = []

    init() {}

    var sortedReferences: [ReferencePhoto] { references.sorted { $0.addedAt < $1.addedAt } }
    var sortedTraits: [ProfileTrait] { traits.sorted { $0.sortIndex < $1.sortIndex } }
}

@Model
final class ReferencePhoto {
    var id: UUID = UUID()
    var addedAt: Date = Date()
    var file: String = ""
    var thumbFile: String?
    var analyzed: Bool = false
    var measurementsData: Data?
    var profile: MasterProfile?

    init(file: String, thumbFile: String?) {
        self.file = file
        self.thumbFile = thumbFile
    }

    var measurements: ReferenceMeasurements? {
        guard let measurementsData else { return nil }
        return try? JSONDecoder().decode(ReferenceMeasurements.self, from: measurementsData)
    }
}

enum TraitStatus: String, Codable, CaseIterable {
    case observed, estimated, undetermined

    var label: String {
        switch self {
        case .observed: "Observado"
        case .estimated: "Estimado por IA"
        case .undetermined: "No determinable"
        }
    }
}

enum TraitCategory: String, Codable, CaseIterable {
    case face, hair, body, coverage

    var label: String {
        switch self {
        case .face: "Rostro"
        case .hair: "Cabello"
        case .body: "Cuerpo"
        case .coverage: "Cobertura de referencias"
        }
    }

    var icon: String {
        switch self {
        case .face: "face.smiling"
        case .hair: "comb"
        case .body: "figure.stand"
        case .coverage: "camera.aperture"
        }
    }
}

@Model
final class ProfileTrait {
    var id: UUID = UUID()
    var key: String = ""
    var categoryRaw: String = TraitCategory.face.rawValue
    var name: String = ""
    var value: String = ""
    var detail: String = ""
    var statusRaw: String = TraitStatus.undetermined.rawValue
    var userValue: String?
    var confirmed: Bool = false
    var sortIndex: Int = 0
    var profile: MasterProfile?

    init(key: String, category: TraitCategory, name: String, value: String, detail: String, status: TraitStatus, sortIndex: Int) {
        self.key = key
        self.categoryRaw = category.rawValue
        self.name = name
        self.value = value
        self.detail = detail
        self.statusRaw = status.rawValue
        self.sortIndex = sortIndex
    }

    var category: TraitCategory { TraitCategory(rawValue: categoryRaw) ?? .face }
    var status: TraitStatus { TraitStatus(rawValue: statusRaw) ?? .undetermined }
    var displayValue: String { userValue ?? value }
}
