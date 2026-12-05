import Foundation
import SwiftData

/// Owns the single Master Profile of the signed-in account. Every module reads it from here.
enum IdentityProfileService {

    static func profile(in context: ModelContext) -> MasterProfile {
        let descriptor = FetchDescriptor<MasterProfile>(sortBy: [SortDescriptor(\.createdAt)])
        if let existing = try? context.fetch(descriptor).first { return existing }
        let created = MasterProfile()
        context.insert(created)
        try? context.save()
        return created
    }

    static func addReferences(_ datas: [Data], to profile: MasterProfile, storage: UserStorage, context: ModelContext) async -> Int {
        var added = 0
        for data in datas {
            let result: (String, String?)? = await Task.detached(priority: .userInitiated) {
                guard let jpeg = UserStorage.normalizedJPEG(from: data),
                      let name = try? storage.writeNew(jpeg, folder: .references, ext: "jpg") else { return nil }
                let thumb = storage.makeThumbnail(from: storage.url(.references, name))
                return (name, thumb)
            }.value
            guard let (name, thumb) = result else { continue }
            let ref = ReferencePhoto(file: name, thumbFile: thumb)
            ref.profile = profile
            context.insert(ref)
            added += 1
        }
        profile.updatedAt = .now
        try? context.save()
        return added
    }

    static func removeReference(_ ref: ReferencePhoto, profile: MasterProfile, storage: UserStorage, context: ModelContext) {
        storage.remove(.references, ref.file)
        storage.removeThumb(ref.thumbFile)
        context.delete(ref)
        profile.updatedAt = .now
        try? context.save()
    }

    /// Analyses every reference not yet analysed, then rebuilds the trait list.
    static func needsAnalysis(_ ref: ReferencePhoto) -> Bool {
        !ref.analyzed || ref.measurements?.analyzerVersion != ReferenceMeasurements.currentAnalyzerVersion
    }

    static func analyze(profile: MasterProfile, force: Bool = false, storage: UserStorage, context: ModelContext, progress: @escaping (Double) -> Void) async {
        let pending = force ? profile.sortedReferences : profile.sortedReferences.filter(needsAnalysis)
        for (index, ref) in pending.enumerated() {
            let url = storage.url(.references, ref.file)
            let measurements = await Task.detached(priority: .userInitiated) {
                IdentityAnalyzer.analyze(url: url)
            }.value
            if let measurements, let data = try? JSONEncoder().encode(measurements) {
                ref.measurementsData = data
            }
            ref.analyzed = true
            progress(Double(index + 1) / Double(max(pending.count, 1)))
        }
        rebuildTraits(profile: profile, context: context)
        profile.lastAnalyzedAt = .now
        profile.version += 1
        profile.confirmedAt = nil
        profile.updatedAt = .now
        try? context.save()
    }

    static func confirm(profile: MasterProfile, context: ModelContext) {
        for trait in profile.traits { trait.confirmed = true }
        profile.confirmedAt = .now
        profile.version += 1
        profile.updatedAt = .now
        try? context.save()
    }

    static func deleteProfile(_ profile: MasterProfile, storage: UserStorage, context: ModelContext) {
        for ref in profile.references {
            storage.remove(.references, ref.file)
            storage.removeThumb(ref.thumbFile)
        }
        context.delete(profile)
        try? context.save()
    }

    // MARK: Completeness

    static func completeness(_ profile: MasterProfile) -> Double {
        let ms = profile.references.compactMap(\.measurements)
        let faces = ms.filter(\.hasFace)
        var score = min(Double(faces.count), 6) / 6 * 0.4
        let angles = Set(faces.compactMap(\.angle))
        score += Double(angles.count) * 0.1
        if ms.contains(where: \.bodyDetected) { score += 0.08 }
        if ms.contains(where: \.fullBody) { score += 0.07 }
        if profile.confirmedAt != nil { score += 0.15 }
        return min(score, 1)
    }

    // MARK: Trait synthesis

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private static func meanColor(_ colors: [RGB]) -> RGB? {
        guard !colors.isEmpty else { return nil }
        let n = Double(colors.count)
        return RGB(r: colors.map(\.r).reduce(0, +) / n, g: colors.map(\.g).reduce(0, +) / n, b: colors.map(\.b).reduce(0, +) / n)
    }

    private static func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    private struct Draft {
        let key: String
        let category: TraitCategory
        let name: String
        let value: String
        let detail: String
        let status: TraitStatus
    }

    static func rebuildTraits(profile: MasterProfile, context: ModelContext) {
        let ms = profile.references.compactMap(\.measurements)
        let faces = ms.filter(\.hasFace)
        let frontal = faces.filter { $0.angle == .frontal }
        let bodies = ms.filter(\.bodyDetected)
        var drafts: [Draft] = []

        func faceStatus(_ count: Int) -> TraitStatus { count >= 2 ? .observed : (count == 1 ? .estimated : .undetermined) }
        let undeterminedText = "Sin datos suficientes"

        // Face shape
        let ratios = frontal.compactMap(\.faceWidthToHeight)
        if let r = mean(ratios) {
            let shape = r < 0.74 ? "Alargado" : r < 0.82 ? "Ovalado" : r < 0.9 ? "Equilibrado, tendencia redondeada" : "Ancho o redondo"
            drafts.append(Draft(key: "faceShape", category: .face, name: "Forma y proporciones", value: shape,
                                detail: String(format: "Relación ancho/alto %.2f en %d foto(s) frontales.", r, ratios.count), status: faceStatus(ratios.count)))
        } else {
            drafts.append(Draft(key: "faceShape", category: .face, name: "Forma y proporciones", value: undeterminedText,
                                detail: "Añade una foto frontal con el rostro completo.", status: .undetermined))
        }

        // Eyes
        let spacing = frontal.compactMap(\.eyeSpacing), openness = faces.compactMap(\.eyeOpenness)
        if let s = mean(spacing) {
            let sep = s < 0.36 ? "juntos" : s > 0.42 ? "separados" : "separación media"
            let open = (mean(openness) ?? 0.3) < 0.28 ? "almendrados" : "abiertos"
            drafts.append(Draft(key: "eyes", category: .face, name: "Ojos y párpados", value: "Ojos \(open), \(sep)",
                                detail: String(format: "Distancia entre ojos %@ del ancho facial.", pct(s)), status: faceStatus(spacing.count)))
        } else {
            drafts.append(Draft(key: "eyes", category: .face, name: "Ojos y párpados", value: undeterminedText, detail: "", status: .undetermined))
        }

        // Brows
        let brows = faces.compactMap(\.browToEye)
        if let b = mean(brows) {
            drafts.append(Draft(key: "brows", category: .face, name: "Cejas", value: b > 0.11 ? "Cejas altas respecto al ojo" : "Cejas próximas al ojo",
                                detail: String(format: "Distancia ceja-ojo %@ de la altura facial. Grosor y arco no medidos.", pct(b)), status: brows.count >= 2 ? .estimated : .undetermined))
        }

        // Nose
        let noses = frontal.compactMap(\.noseWidth)
        if let n = mean(noses) {
            drafts.append(Draft(key: "nose", category: .face, name: "Nariz", value: n < 0.24 ? "Estrecha" : n > 0.3 ? "Ancha" : "Proporción media",
                                detail: "Anchura nasal \(pct(n)) del ancho facial. El perfil nasal necesita una foto de perfil.", status: faceStatus(noses.count)))
        } else {
            drafts.append(Draft(key: "nose", category: .face, name: "Nariz", value: undeterminedText, detail: "", status: .undetermined))
        }

        // Lips
        let mouths = frontal.compactMap(\.mouthWidth), full = faces.compactMap(\.lipFullness)
        if let w = mean(mouths) {
            let f = mean(full) ?? 0.3
            drafts.append(Draft(key: "lips", category: .face, name: "Labios y boca", value: "\(w > 0.42 ? "Boca amplia" : "Boca proporcionada"), labios \(f > 0.38 ? "carnosos" : f < 0.26 ? "finos" : "medios")",
                                detail: "Anchura de boca \(pct(w)) del ancho facial.", status: faceStatus(mouths.count)))
        } else {
            drafts.append(Draft(key: "lips", category: .face, name: "Labios y boca", value: undeterminedText, detail: "", status: .undetermined))
        }

        // Smile
        let smiles = faces.compactMap(\.smileCurve).filter { $0 > 0.06 }
        drafts.append(Draft(key: "smile", category: .face, name: "Sonrisa",
                            value: smiles.isEmpty ? "Sin sonrisa en las referencias" : "Sonrisa visible en \(smiles.count) foto(s)",
                            detail: "Se estima por la curvatura de las comisuras.", status: smiles.isEmpty ? .undetermined : .estimated))

        // Cheekbones
        drafts.append(Draft(key: "cheekbones", category: .face, name: "Pómulos", value: "No medible en 2D",
                            detail: "El volumen de los pómulos requiere un modelo 3D facial aún no integrado.", status: .undetermined))

        // Jaw
        let jaws = frontal.compactMap(\.jawRatio)
        if let j = mean(jaws) {
            drafts.append(Draft(key: "jaw", category: .face, name: "Mandíbula y mentón", value: j < 0.62 ? "Mandíbula estilizada, mentón definido" : j > 0.75 ? "Mandíbula marcada y ancha" : "Mandíbula equilibrada",
                                detail: "Anchura inferior \(pct(j)) del ancho facial.", status: jaws.count >= 2 ? .estimated : .undetermined))
        }

        // Asymmetry
        let asym = frontal.compactMap(\.asymmetry)
        if let a = mean(asym) {
            drafts.append(Draft(key: "asymmetry", category: .face, name: "Asimetrías naturales", value: a < 0.03 ? "Muy simétrico" : a < 0.07 ? "Asimetría leve natural" : "Asimetría marcada",
                                detail: "Diferencia lateral media \(pct(a)). Se conservará en todas las ediciones.", status: faceStatus(asym.count)))
        }

        drafts.append(Draft(key: "expressionLines", category: .face, name: "Líneas de expresión", value: "No determinable",
                            detail: "Requiere un modelo de análisis de piel aún no integrado.", status: .undetermined))

        // Skin
        let textures = faces.filter { ($0.captureQuality ?? 0) > 0.3 }.compactMap(\.skinTexture)
        if let t = mean(textures) {
            drafts.append(Draft(key: "skinTexture", category: .face, name: "Textura de piel", value: t > 0.045 ? "Textura visible y natural" : t > 0.025 ? "Textura fina" : "Textura muy suave en las fotos",
                                detail: String(format: "Energía de detalle %.3f. Depende de la nitidez de cada foto.", t), status: textures.count >= 2 ? .observed : .estimated))
        } else {
            drafts.append(Draft(key: "skinTexture", category: .face, name: "Textura de piel", value: undeterminedText, detail: "Necesita fotos nítidas y cercanas.", status: .undetermined))
        }
        if let skin = meanColor(faces.compactMap(\.skinColor)) {
            let depth = skin.luminance > 0.7 ? "Claro" : skin.luminance > 0.48 ? "Medio" : "Profundo"
            let under = skin.r - skin.b > 0.22 ? "subtono cálido" : skin.r - skin.b < 0.12 ? "subtono frío" : "subtono neutro"
            drafts.append(Draft(key: "skinTone", category: .face, name: "Tono de piel", value: "\(depth), \(under) · \(skin.hex)",
                                detail: "Media de las mejillas. Varía con la luz de cada foto.", status: faceStatus(faces.count)))
        }
        drafts.append(Draft(key: "distinctive", category: .face, name: "Rasgos distintivos", value: profile.distinctiveNotes.isEmpty ? "Añádelos tú" : profile.distinctiveNotes,
                            detail: "Lunares, pecas o cicatrices que deben conservarse. Indícalos manualmente.", status: .undetermined))

        // Hair
        let hairColors = faces.compactMap(\.hairColor)
        if let h = meanColor(hairColors) {
            let hsb = h.hsb
            let base = h.luminance < 0.13 ? "Negro" : h.luminance < 0.24 ? "Castaño oscuro" : h.luminance < 0.38 ? "Castaño" : h.luminance < 0.55 ? "Castaño claro" : "Rubio"
            let tone = hsb.s > 0.45 && hsb.h < 35 ? "matices cobrizos" : hsb.s < 0.2 ? "matices fríos o ceniza" : "matices cálidos"
            let seg = faces.contains(where: \.hairFromSegmentation)
            drafts.append(Draft(key: "hairColor", category: .hair, name: "Color y matices", value: "\(base) con \(tone) · \(h.hex)",
                                detail: seg ? "Medido sobre la silueta segmentada, por encima de la frente." : "Medido en la zona sobre la frente, sin segmentación.", status: .estimated))
        } else {
            drafts.append(Draft(key: "hairColor", category: .hair, name: "Color y matices", value: undeterminedText, detail: "", status: .undetermined))
        }
        let volumes = faces.compactMap(\.hairVolume)
        if let v = mean(volumes) {
            drafts.append(Draft(key: "hairVolume", category: .hair, name: "Volumen", value: v > 1.35 ? "Mucho volumen" : v > 1.12 ? "Volumen medio" : "Pegado o recogido",
                                detail: "Anchura del cabello \(pct(v)) del ancho facial.", status: .estimated))
        }
        for (key, name) in [("hairTexture", "Textura"), ("hairDensity", "Densidad aparente"), ("hairline", "Línea de nacimiento"), ("hairLength", "Forma y longitud")] {
            drafts.append(Draft(key: key, category: .hair, name: name, value: "No determinable",
                                detail: "Requiere un modelo de segmentación de cabello aún no integrado. Puedes indicarlo tú.", status: .undetermined))
        }

        // Body
        let shoulderHip = bodies.compactMap(\.shoulderHipRatio)
        if let r = mean(shoulderHip) {
            let silhouette = r > 1.55 ? "Hombros más anchos que caderas" : r < 1.2 ? "Caderas marcadas respecto a hombros" : "Hombros y caderas equilibrados"
            drafts.append(Draft(key: "proportions", category: .body, name: "Proporciones", value: silhouette,
                                detail: String(format: "Relación hombros/caderas %.2f según %d foto(s).", r, shoulderHip.count), status: shoulderHip.count >= 2 ? .observed : .estimated))
            drafts.append(Draft(key: "silhouette", category: .body, name: "Silueta", value: silhouette,
                                detail: "Deducida de las articulaciones; la ropa puede alterarla.", status: .estimated))
        } else {
            drafts.append(Draft(key: "proportions", category: .body, name: "Proporciones", value: undeterminedText,
                                detail: "Añade una foto de cuerpo entero o de medio cuerpo.", status: .undetermined))
        }
        let tilts = bodies.compactMap(\.shoulderTilt)
        if let t = mean(tilts) {
            drafts.append(Draft(key: "posture", category: .body, name: "Postura", value: abs(t) < 3 ? "Hombros nivelados" : "Hombros inclinados \(Int(abs(t).rounded()))°",
                                detail: "Media de las referencias con cuerpo visible.", status: .observed))
        }
        let fullBodyCount = ms.filter(\.fullBody).count
        drafts.append(Draft(key: "structure", category: .body, name: "Estructura visible", value: fullBodyCount > 0 ? "Cuerpo entero en \(fullBodyCount) foto(s)" : bodies.isEmpty ? "Sin cuerpo visible" : "Solo medio cuerpo",
                            detail: "Articulaciones detectadas por Vision.", status: bodies.isEmpty ? .undetermined : .observed))

        // Coverage
        let angles = Dictionary(grouping: faces.compactMap(\.angle), by: { $0 })
        let angleText = [FaceAngle.frontal, .threeQuarter, .profile].map { "\($0.label) \(angles[$0]?.count ?? 0)" }.joined(separator: " · ")
        drafts.append(Draft(key: "angles", category: .coverage, name: "Ángulos", value: angleText,
                            detail: "Lo ideal: al menos 2 frontales, 2 de tres cuartos y 1 de perfil.", status: .observed))
        let brightness = ms.map(\.brightness)
        if let minB = brightness.min(), let maxB = brightness.max() {
            drafts.append(Draft(key: "lighting", category: .coverage, name: "Iluminaciones", value: maxB - minB > 0.2 ? "Variadas" : "Similares entre sí",
                                detail: "Fotos con luces distintas mejoran la reconstrucción.", status: .observed))
        }

        // Replace traits, keeping the user's corrections for the same key.
        let previous = Dictionary(profile.traits.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        for trait in profile.traits { context.delete(trait) }
        for (index, d) in drafts.enumerated() {
            let trait = ProfileTrait(key: d.key, category: d.category, name: d.name, value: d.value, detail: d.detail, status: d.status, sortIndex: index)
            trait.userValue = previous[d.key]?.userValue
            trait.profile = profile
            context.insert(trait)
        }
    }
}
