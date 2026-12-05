import Foundation

/// Local, rule-based reading of Spanish edit instructions. Zone requests become zone edits restricted
/// to Vision masks; what has no local tool is reported as pending and never applied to the whole photo.
nonisolated struct InterpretedPlan: Sendable {
    var adjustments = Adjustments()
    var applied: [String] = []
    var pending: [String] = []
    var understoodAnything: Bool { !applied.isEmpty || !pending.isEmpty }
}

nonisolated enum InstructionInterpreter {
    private static let zones: [(keys: [String], name: String)] = [
        (["ojo", "mirada", "pestaña", "párpado", "parpado"], "Ojos"),
        (["cabello", "pelo", "melena", "peinado", "mechas"], "Cabello"),
        (["piel", "arruga", "ojera", "grano", "imperfecc", "poro"], "Piel"),
        (["labio", "boca", "sonrisa", "dientes"], "Labios y sonrisa"),
        (["rostro", "cara", "ceja", "nariz", "mandíbula", "mandibula", "pómulo", "pomulo", "mentón", "menton"], "Rostro"),
        (["cuerpo", "cintura", "cadera", "pierna", "brazo", "silueta", "abdomen"], "Cuerpo"),
        (["ropa", "vestido", "camisa", "prenda", "chaqueta", "falda", "pantalón", "pantalon"], "Vestuario"),
        (["fondo", "objeto", "elimina", "borra", "quita", "extiende", "amplía", "amplia"], "Composición generativa")
    ]

    static func interpret(_ text: String) -> InterpretedPlan {
        var plan = InterpretedPlan()
        let lower = text.lowercased()
        let clauses = lower
            .replacingOccurrences(of: " y ", with: ",")
            .replacingOccurrences(of: ".", with: ",")
            .replacingOccurrences(of: ";", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        for clause in clauses {
            if clause.contains("no cambies") || clause.contains("nada más") || clause.contains("nada mas") { continue }
            let scale = (clause.contains("ligera") || clause.contains("poco") || clause.contains("suave")) ? 0.5
                : (clause.contains("mucho") || clause.contains("bastante")) ? 1.5 : 1.0

            if let zone = zones.first(where: { z in z.keys.contains { clause.contains($0) } }) {
                if !applyZone(zone.name, clause: clause, scale: scale, plan: &plan) {
                    plan.pending.append("\(zone.name): «\(clause)» necesita un modelo generativo. No se aplicará a toda la foto.")
                }
                continue
            }

            func apply(_ name: String, _ key: WritableKeyPath<Adjustments, Double>, _ amount: Double) {
                plan.adjustments[keyPath: key] += amount * scale
                plan.applied.append("\(name) \(amount > 0 ? "+" : "")\(Int((amount * scale * 100).rounded()))")
            }

            let less = clause.contains("menos") || clause.contains("reduce") || clause.contains("baja")
            if clause.contains("aclara") || clause.contains("ilumina") || clause.contains("más luz") || clause.contains("mas luz") || clause.contains("luminos") {
                apply("Exposición", \.exposure, 0.3)
            } else if clause.contains("oscurece") || clause.contains("menos luz") {
                apply("Exposición", \.exposure, -0.3)
            }
            if clause.contains("contraste") { apply("Contraste", \.contrast, less ? -0.3 : 0.3) }
            if clause.contains("sombra") { apply("Sombras", \.shadows, less ? -0.3 : 0.4) }
            if clause.contains("cálid") || clause.contains("calid") { apply("Temperatura", \.temperature, 0.3) }
            if clause.contains("frí") || clause.contains("fria") || clause.contains("frio") { apply("Temperatura", \.temperature, -0.3) }
            if clause.contains("blanco y negro") {
                plan.adjustments.saturation = -1
                plan.applied.append("Blanco y negro")
            } else if clause.contains("satura") || clause.contains("color") || clause.contains("viv") {
                apply("Saturación", \.saturation, less || clause.contains("desatura") ? -0.3 : 0.25)
            }
            if clause.contains("nitid") || clause.contains("enfoca") || clause.contains("definici") || clause.contains("detalle") {
                apply("Nitidez", \.sharpness, 0.5)
            }
            if clause.contains("ruido") || clause.contains("grano") { apply("Reducción de ruido", \.noiseReduction, 0.6) }
            if clause.contains("editorial") || clause.contains("revista") || clause.contains("elegante") {
                apply("Acabado editorial", \.editorialFinish, 0.7)
            }
            if clause.contains("restaura") || clause.contains("rescata") || clause.contains("mejora") {
                plan.adjustments.autoEnhance = true
                plan.applied.append("Mejora automática")
            }
            if clause.contains("cuadrad") { plan.adjustments.crop = .square; plan.applied.append("Recorte 1:1") }
            if clause.contains("historia") || clause.contains("vertical") { plan.adjustments.crop = .story916; plan.applied.append("Recorte 9:16") }
        }
        return plan
    }

    /// Maps a zone clause to local zone edits. Returns false when nothing local can do it.
    private static func applyZone(_ zoneName: String, clause c: String, scale: Double, plan: inout InterpretedPlan) -> Bool {
        func has(_ words: String...) -> Bool { words.contains { c.contains($0) } }
        let less = has("menos", "reduce", "baja", "apaga", "suaviza el color")
        let lighter = has("aclara", "ilumina", "más luz", "mas luz", "luminos", "brill", "resalta")
        let darker = has("oscurece", "menos luz", "más oscur", "mas oscur")
        var done = false
        func set(_ label: String, _ key: WritableKeyPath<ZoneAdjustments, Double>, _ amount: Double, range: ClosedRange<Double> = -1...1) {
            var z = plan.adjustments.z
            z[keyPath: key] = min(range.upperBound, max(range.lowerBound, z[keyPath: key] + amount * scale))
            plan.adjustments.z = z
            plan.applied.append("\(label) \(amount > 0 ? "+" : "")\(Int((amount * scale * 100).rounded())) (solo en su zona)")
            done = true
        }

        if has("cuerpo", "cintura", "cadera", "pierna", "brazo", "silueta", "abdomen") { return false }

        if has("fondo") {
            if has("elimina", "borra", "cambia", "sustitu", "extiende", "amplía", "amplia", "pon ") { return false }
            if has("desenfoc", "difumina", "bokeh", "borros") { set("Desenfoque del fondo", \.backgroundBlur, 0.6, range: 0...1) }
            if has("blanco y negro", "sin color", "gris", "quita color", "quita el color") { set("Fondo sin color", \.backgroundDesaturate, 1, range: 0...1) }
            if lighter { set("Brillo del fondo", \.backgroundBrightness, 0.3) } else if darker { set("Brillo del fondo", \.backgroundBrightness, -0.3) }
            return done
        }

        switch zoneName {
        case "Ojos":
            if has("ojera") { set("Ojeras", \.underEyeLift, 0.6, range: 0...1) }
            if lighter || has("mirada", "expresiv", "defin") && !has("ojera") { set("Ojos", \.eyeBrighten, 0.5, range: 0...1) }
        case "Piel":
            if has("grano", "imperfecc", "mancha", "cicatriz", "lunar") { return false }
            if has("ojera") { set("Ojeras", \.underEyeLift, 0.6, range: 0...1) }
            if has("suaviza", "alisa", "arruga", "poro", "unifica", "retoca") { set("Suavizado de piel", \.skinSmooth, 0.45, range: 0...1) }
            if lighter { set("Luminosidad de piel", \.skinGlow, 0.3) } else if darker { set("Luminosidad de piel", \.skinGlow, -0.3) }
        case "Labios y sonrisa":
            if has("sonrisa", "dientes", "sonríe", "sonrie") { return false }
            if less { set("Color de labios", \.lipColor, -0.3) }
            else if has("color", "rojo", "intens", "resalta", "viv", "aviva") { set("Color de labios", \.lipColor, 0.4) }
        case "Rostro":
            if has("nariz", "mandíbula", "mandibula", "pómulo", "pomulo", "mentón", "menton", "adelgaza", "afina") { return false }
            if has("ceja") { set("Cejas", \.browDefine, 0.5, range: 0...1) }
            if lighter { set("Luz facial", \.faceLight, 0.3) } else if darker { set("Luz facial", \.faceLight, -0.3) }
        case "Cabello":
            if has("peinado", "volumen", "corte", "rizo", "liso", "ondula", "recog", "flequillo", "largo", "corto") { return false }
            if has("reflejo", "brillo", "brillante") { set("Reflejos del cabello", \.hairShine, 0.5, range: 0...1) }
            if has("rojiz", "cobriz", "pelirroj") {
                set("Tono del cabello", \.hairHue, -0.12)
                set("Saturación del cabello", \.hairSaturation, 0.3)
            }
            if has("aclara", "rubi", "más claro", "mas claro") { set("Brillo del cabello", \.hairBrightness, 0.35) }
            else if darker { set("Brillo del cabello", \.hairBrightness, -0.35) }
            if has("más color", "mas color", "intens", "viv") { set("Saturación del cabello", \.hairSaturation, 0.3) }
            else if has("menos color", "apagad", "desatura") { set("Saturación del cabello", \.hairSaturation, -0.3) }
        case "Vestuario":
            if has("cambia", "sustitu", "pon ", "quita", "elimina", "estilo", "otra", "otro") { return false }
            if has("más color", "mas color", "intens", "viv", "aviva") { set("Saturación de la ropa", \.clothingSaturation, 0.3) }
            else if has("menos color", "apagad", "desatura") { set("Saturación de la ropa", \.clothingSaturation, -0.3) }
            if lighter { set("Brillo de la ropa", \.clothingBrightness, 0.3) } else if darker { set("Brillo de la ropa", \.clothingBrightness, -0.3) }
        default:
            break
        }
        return done
    }
}
