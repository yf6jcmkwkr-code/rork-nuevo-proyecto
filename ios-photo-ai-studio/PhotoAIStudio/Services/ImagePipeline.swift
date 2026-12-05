import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

nonisolated enum CropAspect: String, Codable, CaseIterable, Sendable, Identifiable {
    case original, square, portrait45, story916, landscape32

    var id: String { rawValue }
    var label: String {
        switch self {
        case .original: "Original"
        case .square: "1:1"
        case .portrait45: "4:5"
        case .story916: "9:16"
        case .landscape32: "3:2"
        }
    }
    var ratio: CGFloat? {
        switch self {
        case .original: nil
        case .square: 1
        case .portrait45: 4.0 / 5.0
        case .story916: 9.0 / 16.0
        case .landscape32: 3.0 / 2.0
        }
    }
}

/// Every editable parameter of the local professional editor.
nonisolated struct Adjustments: Codable, Equatable, Sendable {
    var exposure: Double = 0
    var contrast: Double = 0
    var highlights: Double = 0
    var shadows: Double = 0
    var saturation: Double = 0
    var vibrance: Double = 0
    var temperature: Double = 0
    var tint: Double = 0
    var sharpness: Double = 0
    var noiseReduction: Double = 0
    var editorialFinish: Double = 0
    var crop: CropAspect = .original
    var cropZoom: Double = 1
    var rotationQuarterTurns: Int = 0
    var autoEnhance: Bool = false
    /// Local edits limited to detected zones. Optional so older saved data still decodes.
    var zones: ZoneAdjustments? = nil

    /// Non-optional access for sliders; identity values are stored as nil.
    var z: ZoneAdjustments {
        get { zones ?? ZoneAdjustments() }
        set { zones = newValue.isIdentity ? nil : newValue }
    }

    var hasZoneEdits: Bool { !(zones?.isIdentity ?? true) }

    var isIdentity: Bool {
        var copy = self
        if !copy.hasZoneEdits { copy.zones = nil }
        return copy == Adjustments()
    }

    static let rescuePreset: Adjustments = {
        var a = Adjustments()
        a.noiseReduction = 0.6
        a.sharpness = 0.5
        a.autoEnhance = true
        return a
    }()

    var summary: String {
        var parts: [String] = []
        func add(_ name: String, _ v: Double) { if abs(v) > 0.005 { parts.append("\(name) \(v > 0 ? "+" : "")\(Int((v * 100).rounded()))") } }
        add("Exposición", exposure); add("Contraste", contrast); add("Luces", highlights); add("Sombras", shadows)
        add("Saturación", saturation); add("Intensidad", vibrance); add("Temperatura", temperature); add("Matiz", tint)
        add("Nitidez", sharpness); add("Ruido", noiseReduction); add("Acabado editorial", editorialFinish)
        if autoEnhance { parts.append("Mejora automática") }
        if crop != .original { parts.append("Recorte \(crop.label)") }
        if cropZoom > 1.01 { parts.append(String(format: "Zoom %.1fx", cropZoom)) }
        if rotationQuarterTurns % 4 != 0 { parts.append("Giro \(rotationQuarterTurns * 90)°") }
        parts.append(contentsOf: zones?.summaryParts ?? [])
        return parts.isEmpty ? "Sin cambios" : parts.joined(separator: " · ")
    }
}

/// Local Core Image pipeline. Pure function of (image, adjustments) so preview and export match.
nonisolated enum ImagePipeline {
    static let engineName = "Core Image (iOS nativo)"
    static let engineVersion = "iOS \(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)"
    static let context = CIContext(options: [.cacheIntermediates: false])

    static func render(_ input: CIImage, _ a: Adjustments, masks: ZoneMaskSet? = nil, highlight: Zone? = nil) -> CIImage {
        var img = input
        let extent = input.extent

        if a.autoEnhance {
            for filter in img.autoAdjustmentFilters(options: [.redEye: false]) {
                filter.setValue(img, forKey: kCIInputImageKey)
                if let out = filter.outputImage { img = out }
            }
        }
        if a.noiseReduction > 0 {
            let f = CIFilter.noiseReduction()
            f.inputImage = img
            f.noiseLevel = Float(0.01 + a.noiseReduction * 0.04)
            f.sharpness = 0.4
            img = f.outputImage ?? img
        }
        if a.exposure != 0 {
            let f = CIFilter.exposureAdjust(); f.inputImage = img; f.ev = Float(a.exposure * 1.5)
            img = f.outputImage ?? img
        }
        if a.highlights != 0 || a.shadows != 0 {
            let f = CIFilter.highlightShadowAdjust()
            f.inputImage = img
            f.highlightAmount = Float(1 - max(0, -a.highlights) * 0.8 + max(0, a.highlights) * 0.0)
            f.shadowAmount = Float(a.shadows * 0.9)
            img = f.outputImage ?? img
            if a.highlights > 0 {
                let e = CIFilter.toneCurve()
                e.inputImage = img
                e.point0 = CGPoint(x: 0, y: 0); e.point1 = CGPoint(x: 0.25, y: 0.25); e.point2 = CGPoint(x: 0.5, y: 0.5)
                e.point3 = CGPoint(x: 0.75, y: 0.75 + a.highlights * 0.12); e.point4 = CGPoint(x: 1, y: 1)
                img = e.outputImage ?? img
            }
        }
        if a.contrast != 0 || a.saturation != 0 {
            let f = CIFilter.colorControls()
            f.inputImage = img
            f.contrast = Float(1 + a.contrast * 0.5)
            f.saturation = Float(1 + a.saturation)
            f.brightness = 0
            img = f.outputImage ?? img
        }
        if a.vibrance != 0 {
            let f = CIFilter.vibrance(); f.inputImage = img; f.amount = Float(a.vibrance)
            img = f.outputImage ?? img
        }
        if a.temperature != 0 || a.tint != 0 {
            let f = CIFilter.temperatureAndTint()
            f.inputImage = img
            f.neutral = CIVector(x: 6500, y: 0)
            f.targetNeutral = CIVector(x: 6500 + a.temperature * 2500, y: a.tint * 60)
            img = f.outputImage ?? img
        }
        if a.editorialFinish > 0 {
            let t = a.editorialFinish
            let curve = CIFilter.toneCurve()
            curve.inputImage = img
            curve.point0 = CGPoint(x: 0, y: 0.04 * t)
            curve.point1 = CGPoint(x: 0.25, y: 0.25 + 0.02 * t)
            curve.point2 = CGPoint(x: 0.5, y: 0.52)
            curve.point3 = CGPoint(x: 0.75, y: 0.77)
            curve.point4 = CGPoint(x: 1, y: 1 - 0.03 * t)
            img = curve.outputImage ?? img
            let warm = CIFilter.temperatureAndTint()
            warm.inputImage = img
            warm.neutral = CIVector(x: 6500, y: 0)
            warm.targetNeutral = CIVector(x: 6500 + 500 * t, y: 6 * t)
            img = warm.outputImage ?? img
            let soft = CIFilter.colorControls()
            soft.inputImage = img
            soft.saturation = Float(1 - 0.1 * t)
            soft.contrast = Float(1 - 0.04 * t)
            img = soft.outputImage ?? img
        }
        if a.sharpness > 0 {
            let f = CIFilter.sharpenLuminance(); f.inputImage = img; f.sharpness = Float(a.sharpness * 0.9); f.radius = 1.5
            img = f.outputImage ?? img
        }

        img = img.cropped(to: extent)

        if let masks {
            if let zones = a.zones, !zones.isIdentity {
                img = ZoneRenderer.render(img, zones, masks: masks)
            }
            if let highlight {
                img = ZoneRenderer.highlight(img, zone: highlight, masks: masks)
            }
        }

        let turns = ((a.rotationQuarterTurns % 4) + 4) % 4
        if turns != 0 {
            let orientation: CGImagePropertyOrientation = turns == 1 ? .right : turns == 2 ? .down : .left
            img = img.oriented(orientation)
            img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
        }

        let box = img.extent
        var cropW = box.width, cropH = box.height
        if let ratio = a.crop.ratio {
            if box.width / box.height > ratio { cropW = box.height * ratio } else { cropH = box.width / ratio }
        }
        let zoom = max(1, a.cropZoom)
        cropW /= zoom; cropH /= zoom
        let rect = CGRect(x: box.midX - cropW / 2, y: box.midY - cropH / 2, width: cropW, height: cropH).integral
        img = img.cropped(to: rect)
        img = img.transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        return img
    }

    static func loadCI(url: URL, maxPixel: Int?) -> CIImage? {
        if let maxPixel {
            guard let cg = UserStorage.downsample(url: url, maxPixel: maxPixel) else { return nil }
            return CIImage(cgImage: cg)
        }
        return CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
    }

    static func cgImage(_ image: CIImage) -> CGImage? {
        context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    static func jpegData(_ image: CIImage) -> Data? {
        guard let cg = cgImage(image) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.94)
    }
}

// MARK: Common operation contract

nonisolated enum EditModule: String, Codable, Sendable, CaseIterable, Identifiable {
    case rescue, skin, face, hair, body, wardrobe, pro, framing, assistant

    var id: String { rawValue }
    var title: String {
        switch self {
        case .rescue: "Rescate inteligente"
        case .skin: "Piel y belleza"
        case .face: "Rostro"
        case .hair: "Cabello"
        case .body: "Cuerpo"
        case .wardrobe: "Vestuario"
        case .pro: "Edición pro"
        case .framing: "Encuadre"
        case .assistant: "Asistente IA"
        }
    }
    var icon: String {
        switch self {
        case .rescue: "sparkles"
        case .skin: "drop"
        case .face: "face.smiling"
        case .hair: "comb"
        case .body: "figure.stand"
        case .wardrobe: "hanger"
        case .pro: "slider.horizontal.3"
        case .framing: "crop"
        case .assistant: "wand.and.stars"
        }
    }
}

nonisolated struct OperationRequest: Sendable {
    let sourceURL: URL
    let projectID: UUID?
    let profileID: UUID?
    let profileVersion: Int?
    let module: EditModule
    let instruction: String
    let zone: String?
    let engineID: String
    let maxPixel: Int?
    let externalAuthorized: Bool
    let adjustments: Adjustments
}

nonisolated struct OperationResult: Sendable {
    enum Status: String, Sendable { case completed, failed, cancelled, blocked }
    let jpegData: Data?
    let status: Status
    let engineName: String
    let engineVersion: String
    let modifiedZones: [String]
    let warnings: [String]
    let durationMs: Int
    let errorMessage: String?
}

/// Executes an operation on the engine the request names. Only the local engine is available today.
nonisolated enum OperationRunner {
    static func execute(_ request: OperationRequest) async -> OperationResult {
        let start = Date()
        guard let engine = EngineRegistry.engine(id: request.engineID), engine.availability == .available else {
            return OperationResult(jpegData: nil, status: .blocked, engineName: request.engineID, engineVersion: "-", modifiedZones: [], warnings: [],
                                   durationMs: 0, errorMessage: "El motor seleccionado no está disponible.")
        }
        if engine.isExternal && !request.externalAuthorized {
            return OperationResult(jpegData: nil, status: .blocked, engineName: engine.name, engineVersion: engine.version, modifiedZones: [], warnings: [],
                                   durationMs: 0, errorMessage: "Falta tu autorización para procesamiento externo.")
        }
        let needsZones = request.adjustments.hasZoneEdits
        let processed: (Data?, ZoneMaskSet?) = await Task.detached(priority: .userInitiated) {
            guard let ci = ImagePipeline.loadCI(url: request.sourceURL, maxPixel: request.maxPixel) else { return (nil, nil) }
            let masks = needsZones ? ZoneMaskBuilder.build(url: request.sourceURL) : nil
            return (ImagePipeline.jpegData(ImagePipeline.render(ci, request.adjustments, masks: masks)), masks)
        }.value
        let (output, masks) = processed
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        guard let output else {
            Diagnostics.log("operation_failed", ["module": request.module.rawValue])
            return OperationResult(jpegData: nil, status: .failed, engineName: engine.name, engineVersion: engine.version, modifiedZones: [], warnings: [],
                                   durationMs: ms, errorMessage: "No se pudo procesar la imagen.")
        }
        var zonesTouched: [String] = []
        var warnings: [String] = []
        if let zones = request.adjustments.zones, !zones.isIdentity, let masks {
            for zone in zones.modifiedZones {
                if masks.has(zone) {
                    zonesTouched.append(zone.label + (masks.estimated.contains(zone) ? " (estimada)" : ""))
                } else {
                    warnings.append("\(zone.label): no detectada en esta foto, no se ha modificado.")
                }
            }
            warnings.append(contentsOf: masks.notes)
        }
        let globalChanged: Bool = {
            var g = request.adjustments
            g.zones = nil
            return !g.isIdentity
        }()
        if globalChanged || zonesTouched.isEmpty { zonesTouched.insert(request.zone ?? "Imagen completa", at: 0) }
        warnings.append("Ajustes fotográficos locales: no se ha generado ni inventado contenido.")
        return OperationResult(jpegData: output, status: .completed, engineName: engine.name, engineVersion: engine.version,
                               modifiedZones: zonesTouched, warnings: warnings, durationMs: ms, errorMessage: nil)
    }
}
