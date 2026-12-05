import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision
import ImageIO

/// Regions of a photo that local zone edits can target.
nonisolated enum Zone: String, Codable, CaseIterable, Sendable, Identifiable {
    case face, faceSkin, underEyes, eyes, brows, lips, hair, person, clothing, background

    var id: String { rawValue }
    var label: String {
        switch self {
        case .face: "Rostro"
        case .faceSkin: "Piel del rostro"
        case .underEyes: "Ojeras"
        case .eyes: "Ojos"
        case .brows: "Cejas"
        case .lips: "Labios"
        case .hair: "Cabello"
        case .person: "Persona"
        case .clothing: "Ropa"
        case .background: "Fondo"
        }
    }

    /// Edge softness as a fraction of the longest image side.
    var feather: CGFloat {
        switch self {
        case .face, .underEyes: 0.010
        case .faceSkin: 0.006
        case .eyes, .brows, .lips: 0.0025
        case .hair, .clothing, .background, .person: 0.0035
        }
    }
}

/// Low-resolution masks for each detected zone, scaled to any image size on use.
nonisolated struct ZoneMaskSet: @unchecked Sendable {
    let workSize: CGSize
    let masks: [Zone: CIImage]
    let estimated: Set<Zone>
    let notes: [String]

    static let empty = ZoneMaskSet(workSize: .zero, masks: [:], estimated: [], notes: ["No se pudo leer la imagen."])

    func has(_ zone: Zone) -> Bool { masks[zone] != nil }

    /// The zone mask scaled to `extent` with feathered edges, multiplied by `amount` (0...1).
    func mask(_ zone: Zone, for extent: CGRect, amount: Double = 1) -> CIImage? {
        guard let base = masks[zone], workSize.width > 0, workSize.height > 0 else { return nil }
        let sx = extent.width / workSize.width, sy = extent.height / workSize.height
        var m = base.transformed(by: CGAffineTransform(scaleX: sx, y: sy).concatenating(CGAffineTransform(translationX: extent.minX, y: extent.minY)))
        let radius = max(extent.width, extent.height) * zone.feather
        if radius > 0.5 {
            m = m.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: extent)
        }
        let a = CGFloat(max(0, min(1, amount)))
        if a < 0.999 {
            let f = CIFilter.colorMatrix()
            f.inputImage = m
            f.rVector = CIVector(x: a, y: 0, z: 0, w: 0)
            f.gVector = CIVector(x: 0, y: a, z: 0, w: 0)
            f.bVector = CIVector(x: 0, y: 0, z: a, w: 0)
            m = f.outputImage ?? m
        }
        return m
    }
}

/// Builds zone masks on the device with Vision: face landmarks, person segmentation and colour sampling.
nonisolated enum ZoneMaskBuilder {
    static let workMax = 1024

    static func build(url: URL) -> ZoneMaskSet {
        guard let cg = UserStorage.downsample(url: url, maxPixel: workMax) else { return .empty }
        return build(cgImage: cg)
    }

    static func build(cgImage input: CGImage) -> ZoneMaskSet {
        let start = Date()
        guard let cg = resized(input, maxSide: workMax), let pixels = PixelBuffer(cgImage: cg) else { return .empty }
        let w = cg.width, h = cg.height
        let size = CGSize(width: w, height: h)
        var notes: [String] = []
        var estimated: Set<Zone> = []
        var masks: [Zone: [UInt8]] = [:]

        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up)
        let landmarks = VNDetectFaceLandmarksRequest()
        VisionSupport.perform(landmarks, on: handler, stage: "zones_landmarks")

        // Person: dedicated segmentation first, generic foreground as a fallback.
        var person: [UInt8]?
        let segmentation = VNGeneratePersonSegmentationRequest()
        segmentation.qualityLevel = .accurate
        segmentation.outputPixelFormat = kCVPixelFormatType_OneComponent8
        if VisionSupport.perform(segmentation, on: handler, stage: "zones_segmentation"),
           let buffer = segmentation.results?.first?.pixelBuffer {
            person = sample(buffer, width: w, height: h)
        }
        if person == nil {
            let foreground = VNGenerateForegroundInstanceMaskRequest()
            if VisionSupport.perform(foreground, on: handler, stage: "zones_foreground"),
               let obs = foreground.results?.first,
               let buffer = try? obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler) {
                person = sample(buffer, width: w, height: h)
                if person != nil {
                    estimated.formUnion([.person, .background, .clothing])
                    notes.append("La silueta se ha estimado con la detección genérica de primer plano.")
                }
            }
        }
        if let p = person, coverage(p) < 0.01 { person = nil }
        if person == nil {
            notes.append("No se ha podido separar a la persona del fondo: ropa y fondo no están disponibles en esta foto.")
        }

        let faces = (landmarks.results ?? []).sorted { $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height }
        if faces.count > 1 { notes.append("Hay \(faces.count) rostros: las zonas faciales se aplican al más grande.") }

        var faceOval: [UInt8]?
        var skinColor: RGB?
        var chinY: CGFloat = CGFloat(h)
        var faceBox = CGRect.zero
        var ovalTop: CGFloat = 0

        if let face = faces.first, let lm = face.landmarks {
            // Landmark points are normalised to the face box; convert them to top-left image pixels by hand.
            let bb = face.boundingBox
            let boxTL = CGRect(x: bb.minX * size.width, y: (1 - bb.maxY) * size.height,
                               width: bb.width * size.width, height: bb.height * size.height)
            func raw(_ r: VNFaceLandmarkRegion2D?) -> [CGPoint] {
                guard let r else { return [] }
                return r.normalizedPoints.map { p in
                    CGPoint(x: (bb.minX + CGFloat(p.x) * bb.width) * size.width,
                            y: (1 - (bb.minY + CGFloat(p.y) * bb.height)) * size.height)
                }
            }
            // Some Vision runtimes (the simulator's CPU path) return landmarks squeezed towards the centre of an
            // otherwise correct face box. When the landmarks cover far less than the box, fit them back into it.
            var fit: (from: CGRect, scale: CGFloat, anchor: CGPoint)?
            if let all = bounds(raw(lm.allPoints)), all.width > 1, all.height > 1, all.width < boxTL.width * 0.6 {
                let s = min(boxTL.width * 0.9 / all.width, boxTL.height * 0.88 / all.height)
                fit = (all, s, CGPoint(x: boxTL.midX, y: boxTL.maxY - boxTL.height * 0.03))
                estimated.formUnion([.face, .faceSkin, .eyes, .underEyes, .brows, .lips])
                notes.append("Los puntos del rostro se han reajustado al recuadro de la cara: las zonas faciales son aproximadas.")
            }
            func pts(_ r: VNFaceLandmarkRegion2D?) -> [CGPoint] {
                let p = raw(r)
                guard let fit else { return p }
                return p.map { q in
                    CGPoint(x: fit.anchor.x + (q.x - fit.from.midX) * fit.scale,
                            y: fit.anchor.y + (q.y - fit.from.maxY) * fit.scale)
                }
            }
            let contour = pts(lm.faceContour)
            if let c = bounds(contour) {
                Diagnostics.log("zones_face", ["box": "\(Int(boxTL.minX)),\(Int(boxTL.minY)),\(Int(boxTL.width))x\(Int(boxTL.height))",
                                                "contour": "\(Int(c.minX)),\(Int(c.minY)),\(Int(c.width))x\(Int(c.height))",
                                                "refit": fit.map { String(format: "%.2f", $0.scale) } ?? "no",
                                                "size": "\(w)x\(h)"])
            }
            let leftEye = pts(lm.leftEye), rightEye = pts(lm.rightEye)
            let leftBrow = pts(lm.leftEyebrow), rightBrow = pts(lm.rightEyebrow)
            let lips = pts(lm.outerLips)

            if contour.count >= 3, let cbox = bounds(contour), cbox.width > 8 {
                let browTop = (leftBrow + rightBrow).map(\.y).min() ?? cbox.minY
                let faceHeight = max(cbox.maxY - browTop, 1)
                let top = browTop - faceHeight * 0.42
                ovalTop = top
                chinY = cbox.maxY
                faceBox = CGRect(x: cbox.minX, y: top, width: cbox.width, height: cbox.maxY - top)

                let oval = draw(w, h) { ctx in
                    let path = CGMutablePath()
                    path.addLines(between: contour)
                    let first = contour[0], last = contour[contour.count - 1]
                    let t = CGPoint(x: cbox.midX, y: top)
                    path.addCurve(to: t,
                                  control1: CGPoint(x: last.x, y: top + (last.y - top) * 0.45),
                                  control2: CGPoint(x: last.x - (last.x - t.x) * 0.45, y: top))
                    path.addCurve(to: first,
                                  control1: CGPoint(x: t.x - (t.x - first.x) * 0.45, y: top),
                                  control2: CGPoint(x: first.x, y: top + (first.y - top) * 0.45))
                    path.closeSubpath()
                    ctx.addPath(path)
                    ctx.fillPath()
                }
                faceOval = oval
                masks[.face] = oval

                let eyeW = max(bounds(leftEye)?.width ?? 0, bounds(rightEye)?.width ?? 0, cbox.width * 0.12)
                let eyes = draw(w, h) { ctx in
                    for eye in [leftEye, rightEye] where eye.count >= 3 {
                        ctx.addLines(between: eye); ctx.closePath()
                        ctx.setLineWidth(eyeW * 0.22); ctx.setLineJoin(.round)
                        ctx.drawPath(using: .fillStroke)
                    }
                }
                let brows = draw(w, h) { ctx in
                    for brow in [leftBrow, rightBrow] where brow.count >= 2 {
                        ctx.addLines(between: brow)
                        ctx.setLineWidth(eyeW * 0.28); ctx.setLineCap(.round); ctx.setLineJoin(.round)
                        ctx.strokePath()
                    }
                }
                let lipsMask = draw(w, h) { ctx in
                    guard lips.count >= 3 else { return }
                    ctx.addLines(between: lips); ctx.closePath()
                    ctx.setLineWidth(max(2, eyeW * 0.06)); ctx.setLineJoin(.round)
                    ctx.drawPath(using: .fillStroke)
                }
                let under = draw(w, h) { ctx in
                    for eye in [leftEye, rightEye] {
                        guard let b = bounds(eye) else { continue }
                        let ew = max(b.width, eyeW * 0.8)
                        ctx.fillEllipse(in: CGRect(x: b.midX - ew * 0.62, y: b.maxY + ew * 0.06, width: ew * 1.24, height: ew * 0.48))
                    }
                }
                if leftEye.count >= 3 || rightEye.count >= 3 {
                    masks[.eyes] = eyes
                    masks[.underEyes] = subtract(intersect(under, oval), eyes)
                }
                if leftBrow.count >= 2 || rightBrow.count >= 2 { masks[.brows] = brows }
                if lips.count >= 3 { masks[.lips] = lipsMask }

                // Skin: the oval minus features and minus pixels whose colour is far from the sampled skin (fringe, glasses).
                if let eyesY = center(leftEye + rightEye)?.y, let mouthY = center(lips)?.y {
                    let cheek = CGRect(x: cbox.midX - cbox.width * 0.3, y: eyesY + (mouthY - eyesY) * 0.25,
                                       width: cbox.width * 0.6, height: max((mouthY - eyesY) * 0.55, 2))
                    skinColor = pixels.averageColor(in: cheek)
                }
                var skin = subtract(subtract(subtract(oval, eyes), brows), lipsMask)
                if let skinColor {
                    for i in 0..<(w * h) where skin[i] > 0 {
                        if !isSkinLike(pixels, i, skinColor) { skin[i] = 0 }
                    }
                } else {
                    estimated.insert(.faceSkin)
                }
                masks[.faceSkin] = skin
            }
        } else {
            notes.append("No se ha detectado ningún rostro: piel, ojos, cejas, labios y cabello no están disponibles.")
        }

        // Hair.
        if let oval = faceOval, faceBox.width > 0 {
            let fw = faceBox.width, fh = faceBox.height
            let region = CGRect(x: faceBox.minX - fw * 0.9, y: 0, width: fw * 2.8, height: min(CGFloat(h), chinY + fh * 0.9))
            let sampleBand = CGRect(x: faceBox.minX + fw * 0.15, y: max(0, ovalTop - fh * 0.12), width: fw * 0.7, height: fh * 0.1)
            // Sample above and beside the face; keep only samples whose colour is not skin.
            let candidates = [
                sampleBand,
                CGRect(x: faceBox.minX - fw * 0.22, y: ovalTop + fh * 0.3, width: fw * 0.14, height: fh * 0.3),
                CGRect(x: faceBox.maxX + fw * 0.08, y: ovalTop + fh * 0.3, width: fw * 0.14, height: fh * 0.3)
            ]
            var samples: [RGB] = []
            for rect in candidates {
                let c = pixels.averageColor(in: rect) { p in
                    let i = Int(p.y) * w + Int(p.x)
                    if oval[i] > 0 { return false }
                    if let person, person[i] < 128 { return false }
                    if let skinColor, isSkinLike(pixels, i, skinColor) { return false }
                    return true
                }
                if let c { samples.append(c) }
            }
            var hairColor: RGB?
            if !samples.isEmpty {
                let n = Double(samples.count)
                hairColor = RGB(r: samples.map(\.r).reduce(0, +) / n, g: samples.map(\.g).reduce(0, +) / n, b: samples.map(\.b).reduce(0, +) / n)
            }
            if let hairColor {
                var hair = [UInt8](repeating: 0, count: w * h)
                let x0 = max(0, Int(region.minX)), x1 = min(w - 1, Int(region.maxX))
                let y1 = min(h - 1, Int(person == nil ? chinY + fh * 0.04 : region.maxY))
                let tolerance = person == nil ? 0.16 : 0.2
                let nearX0 = faceBox.minX - fw * (person == nil ? 0.6 : 0.9)
                let nearX1 = faceBox.maxX + fw * (person == nil ? 0.6 : 0.9)
                let topLimit = person == nil ? ovalTop - fh * 0.45 : 0
                // Below the chin, dark clothing often matches dark hair: be stricter there.
                let hairLuma = 0.299 * hairColor.r + 0.587 * hairColor.g + 0.114 * hairColor.b
                if x1 > x0 && y1 > 0 {
                    for y in 0...y1 {
                        let fy = CGFloat(y)
                        if fy < topLimit { continue }
                        for x in x0...x1 {
                            let fx = CGFloat(x)
                            if fx < nearX0 || fx > nearX1 { continue }
                            let i = y * w + x
                            if oval[i] > 0 { continue }
                            if let person, person[i] < 128 { continue }
                            if let skinColor, isSkinLike(pixels, i, skinColor) { continue }
                            let aboveBrows = fy < ovalTop + fh * 0.2
                            if person != nil && aboveBrows { hair[i] = 255; continue }
                            if fy > chinY {
                                let luma = (0.299 * Double(pixels.data[i * 4]) + 0.587 * Double(pixels.data[i * 4 + 1]) + 0.114 * Double(pixels.data[i * 4 + 2])) / 255
                                if luma < hairLuma * 0.6 { continue }
                                if colorDistance(pixels, i, hairColor) < tolerance * 0.6 { hair[i] = 255 }
                                continue
                            }
                            if colorDistance(pixels, i, hairColor) < tolerance { hair[i] = 255 }
                        }
                    }
                }
                if coverage(hair) > 0.002 {
                    masks[.hair] = hair
                    estimated.insert(.hair)
                    if person == nil { notes.append("El cabello se ha estimado solo por color, sin separar la silueta, y se limita a la altura de la barbilla; revisa la vista de zona.") }
                }
            }
        }

        if let person {
            masks[.person] = person
            masks[.background] = person.map { 255 - $0 }
            var clothing = [UInt8](repeating: 0, count: w * h)
            let startY = faceOval == nil ? 0 : min(h, Int(chinY + faceBox.height * 0.12))
            let hair = masks[.hair]
            for y in startY..<h {
                for x in 0..<w {
                    let i = y * w + x
                    guard person[i] > 127 else { continue }
                    if let hair, hair[i] > 0 { continue }
                    if let skinColor, isSkinLike(pixels, i, skinColor) { continue }
                    clothing[i] = 255
                }
            }
            if coverage(clothing) > 0.01 {
                masks[.clothing] = clothing
                estimated.insert(.clothing)
            }
        }

        Diagnostics.log("zones_coverage", Dictionary(uniqueKeysWithValues: masks.map { ($0.key.rawValue, String(format: "%.4f", coverage($0.value))) }))
        var ci: [Zone: CIImage] = [:]
        for (zone, bytes) in masks where coverage(bytes) > 0.0003 {
            if let image = ciMask(bytes, width: w, height: h) { ci[zone] = image }
        }
        Diagnostics.log("zones_built", ["zones": ci.keys.map(\.rawValue).sorted().joined(separator: ","),
                                        "ms": "\(Int(Date().timeIntervalSince(start) * 1000))"])
        return ZoneMaskSet(workSize: size, masks: ci, estimated: estimated, notes: notes)
    }

    // MARK: Helpers

    private static func resized(_ image: CGImage, maxSide: Int) -> CGImage? {
        let longest = max(image.width, image.height)
        guard longest > maxSide else { return image }
        let scale = CGFloat(maxSide) / CGFloat(longest)
        let w = max(1, Int(CGFloat(image.width) * scale)), h = max(1, Int(CGFloat(image.height) * scale))
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// Draws white shapes on black using top-left coordinates. Rows are stored top first.
    private static func draw(_ w: Int, _ h: Int, _ body: (CGContext) -> Void) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: w * h)
        bytes.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: 1, y: -1)
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.setStrokeColor(gray: 1, alpha: 1)
            body(ctx)
        }
        return bytes
    }

    private static func sample(_ buffer: CVPixelBuffer, width w: Int, height h: Int) -> [UInt8]? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bw = CVPixelBufferGetWidth(buffer), bh = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        guard bw > 0, bh > 0 else { return nil }
        var out = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            let my = min(bh - 1, y * bh / h)
            for x in 0..<w {
                let mx = min(bw - 1, x * bw / w)
                switch format {
                case kCVPixelFormatType_OneComponent8:
                    out[y * w + x] = base.load(fromByteOffset: my * row + mx, as: UInt8.self)
                case kCVPixelFormatType_OneComponent32Float:
                    let v = base.load(fromByteOffset: my * row + mx * 4, as: Float.self)
                    out[y * w + x] = UInt8(max(0, min(255, v * 255)))
                default:
                    return nil
                }
            }
        }
        return out
    }

    private static func ciMask(_ bytes: [UInt8], width w: Int, height h: Int) -> CIImage? {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                               space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return CIImage(cgImage: cg, options: [.colorSpace: NSNull()])
    }

    private static func coverage(_ m: [UInt8]) -> Double {
        guard !m.isEmpty else { return 0 }
        var n = 0
        for v in m where v > 127 { n += 1 }
        return Double(n) / Double(m.count)
    }

    private static func subtract(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] {
        zip(a, b).map { $0 > $1 ? $0 - $1 : 0 }
    }

    private static func intersect(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] {
        zip(a, b).map { min($0, $1) }
    }

    private static func bounds(_ pts: [CGPoint]) -> CGRect? {
        guard let minX = pts.map(\.x).min(), let maxX = pts.map(\.x).max(),
              let minY = pts.map(\.y).min(), let maxY = pts.map(\.y).max() else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func center(_ pts: [CGPoint]) -> CGPoint? {
        guard !pts.isEmpty else { return nil }
        return CGPoint(x: pts.reduce(0) { $0 + $1.x } / CGFloat(pts.count), y: pts.reduce(0) { $0 + $1.y } / CGFloat(pts.count))
    }

    /// Chromaticity close to the sampled skin, with a wide brightness tolerance for shadows and highlights.
    private static func isSkinLike(_ p: PixelBuffer, _ i: Int, _ skin: RGB) -> Bool {
        let r = Double(p.data[i * 4]) / 255, g = Double(p.data[i * 4 + 1]) / 255, b = Double(p.data[i * 4 + 2]) / 255
        let sum = r + g + b, ssum = skin.r + skin.g + skin.b
        guard sum > 0.08, ssum > 0.01 else { return false }
        let dr = r / sum - skin.r / ssum, dg = g / sum - skin.g / ssum
        let ratio = sum / ssum
        return (dr * dr + dg * dg).squareRoot() < 0.075 && ratio > 0.35 && ratio < 2.1
    }

    private static func colorDistance(_ p: PixelBuffer, _ i: Int, _ c: RGB) -> Double {
        let r = Double(p.data[i * 4]) / 255 - c.r, g = Double(p.data[i * 4 + 1]) / 255 - c.g, b = Double(p.data[i * 4 + 2]) / 255 - c.b
        return (r * r + g * g + b * b).squareRoot()
    }
}

// MARK: Zone adjustments

/// Local edits restricted to detected zones. Everything outside the zone stays as it was.
nonisolated struct ZoneAdjustments: Codable, Equatable, Sendable {
    var skinSmooth: Double = 0
    var skinGlow: Double = 0
    var underEyeLift: Double = 0
    var faceLight: Double = 0
    var eyeBrighten: Double = 0
    var browDefine: Double = 0
    var lipColor: Double = 0
    var hairBrightness: Double = 0
    var hairSaturation: Double = 0
    var hairHue: Double = 0
    var hairShine: Double = 0
    var clothingHue: Double = 0
    var clothingSaturation: Double = 0
    var clothingBrightness: Double = 0
    var backgroundBlur: Double = 0
    var backgroundBrightness: Double = 0
    var backgroundDesaturate: Double = 0

    var isIdentity: Bool { self == ZoneAdjustments() }

    private var entries: [(String, Double, Zone)] {
        [("Suavizado de piel", skinSmooth, .faceSkin), ("Luminosidad de piel", skinGlow, .faceSkin), ("Ojeras", underEyeLift, .underEyes),
         ("Luz facial", faceLight, .face), ("Ojos", eyeBrighten, .eyes), ("Cejas", browDefine, .brows), ("Color de labios", lipColor, .lips),
         ("Brillo del cabello", hairBrightness, .hair), ("Saturación del cabello", hairSaturation, .hair), ("Tono del cabello", hairHue, .hair),
         ("Reflejos del cabello", hairShine, .hair), ("Tono de la ropa", clothingHue, .clothing), ("Saturación de la ropa", clothingSaturation, .clothing),
         ("Brillo de la ropa", clothingBrightness, .clothing), ("Desenfoque del fondo", backgroundBlur, .background),
         ("Brillo del fondo", backgroundBrightness, .background), ("Fondo sin color", backgroundDesaturate, .background)]
    }

    var modifiedZones: [Zone] {
        var seen: [Zone] = []
        for (_, v, z) in entries where abs(v) > 0.005 && !seen.contains(z) { seen.append(z) }
        return seen
    }

    var summaryParts: [String] {
        entries.filter { abs($0.1) > 0.005 }.map { "\($0.0) \($0.1 > 0 ? "+" : "")\(Int(($0.1 * 100).rounded()))" }
    }
}

nonisolated enum ZoneRenderer {
    static func render(_ input: CIImage, _ z: ZoneAdjustments, masks: ZoneMaskSet) -> CIImage {
        let extent = input.extent
        let side = max(extent.width, extent.height)
        var img = input

        func apply(_ zone: Zone, _ amount: Double = 1, _ transform: (CIImage) -> CIImage) {
            guard let mask = masks.mask(zone, for: extent, amount: amount) else { return }
            let edited = transform(img).cropped(to: extent)
            let blend = CIFilter.blendWithMask()
            blend.inputImage = edited
            blend.backgroundImage = img
            blend.maskImage = mask
            img = (blend.outputImage ?? img).cropped(to: extent)
        }
        func exposure(_ i: CIImage, _ ev: Double) -> CIImage {
            let f = CIFilter.exposureAdjust(); f.inputImage = i; f.ev = Float(ev); return f.outputImage ?? i
        }
        func controls(_ i: CIImage, saturation: Double = 1, brightness: Double = 0, contrast: Double = 1) -> CIImage {
            let f = CIFilter.colorControls(); f.inputImage = i
            f.saturation = Float(saturation); f.brightness = Float(brightness); f.contrast = Float(contrast)
            return f.outputImage ?? i
        }
        func hue(_ i: CIImage, _ radians: Double) -> CIImage {
            let f = CIFilter.hueAdjust(); f.inputImage = i; f.angle = Float(radians); return f.outputImage ?? i
        }

        // Skin: smoothing keeps part of the original texture by never fully replacing it.
        if z.skinSmooth > 0 {
            apply(.faceSkin, z.skinSmooth * 0.75) { i in
                let blurred = i.clampedToExtent().applyingGaussianBlur(sigma: side * 0.0035)
                let nr = CIFilter.noiseReduction(); nr.inputImage = blurred; nr.noiseLevel = 0.02; nr.sharpness = 0.2
                return nr.outputImage ?? blurred
            }
        }
        if z.skinGlow != 0 {
            apply(.faceSkin) { i in
                let warm = CIFilter.temperatureAndTint(); warm.inputImage = exposure(i, z.skinGlow * 0.35)
                warm.neutral = CIVector(x: 6500, y: 0); warm.targetNeutral = CIVector(x: 6500 + z.skinGlow * 250, y: 0)
                return warm.outputImage ?? i
            }
        }
        if z.faceLight != 0 { apply(.face) { exposure($0, z.faceLight * 0.55) } }
        if z.underEyeLift > 0 {
            apply(.underEyes, z.underEyeLift) { i in
                let f = CIFilter.highlightShadowAdjust(); f.inputImage = exposure(i, 0.35); f.shadowAmount = 0.6
                let warm = CIFilter.temperatureAndTint(); warm.inputImage = f.outputImage ?? i
                warm.neutral = CIVector(x: 6500, y: 0); warm.targetNeutral = CIVector(x: 6800, y: -6)
                return warm.outputImage ?? i
            }
        }
        if z.eyeBrighten > 0 {
            apply(.eyes, z.eyeBrighten) { i in
                let s = CIFilter.sharpenLuminance(); s.inputImage = exposure(i, 0.4); s.sharpness = 0.6; s.radius = 1.2
                return controls(s.outputImage ?? i, saturation: 1.1, contrast: 1.06)
            }
        }
        if z.browDefine > 0 {
            apply(.brows, z.browDefine) { controls(exposure($0, -0.35), saturation: 1.05, contrast: 1.12) }
        }
        if z.lipColor != 0 {
            apply(.lips) { controls($0, saturation: 1 + z.lipColor * 0.7, contrast: 1 + max(0, z.lipColor) * 0.05) }
        }

        // Hair.
        if z.hairHue != 0 { apply(.hair) { hue($0, z.hairHue * 0.7) } }
        if z.hairSaturation != 0 { apply(.hair) { controls($0, saturation: 1 + z.hairSaturation * 0.8) } }
        if z.hairBrightness != 0 { apply(.hair) { exposure($0, z.hairBrightness * 0.9) } }
        if z.hairShine > 0 {
            apply(.hair, z.hairShine) { i in
                let c = CIFilter.toneCurve(); c.inputImage = i
                c.point0 = CGPoint(x: 0, y: 0); c.point1 = CGPoint(x: 0.25, y: 0.24); c.point2 = CGPoint(x: 0.5, y: 0.55)
                c.point3 = CGPoint(x: 0.75, y: 0.86); c.point4 = CGPoint(x: 1, y: 1)
                let s = CIFilter.sharpenLuminance(); s.inputImage = c.outputImage ?? i; s.sharpness = 0.4
                return s.outputImage ?? i
            }
        }

        // Clothing.
        if z.clothingHue != 0 { apply(.clothing) { hue($0, z.clothingHue * .pi) } }
        if z.clothingSaturation != 0 { apply(.clothing) { controls($0, saturation: 1 + z.clothingSaturation) } }
        if z.clothingBrightness != 0 { apply(.clothing) { exposure($0, z.clothingBrightness * 0.8) } }

        // Background.
        if z.backgroundBlur > 0 {
            apply(.background) { $0.clampedToExtent().applyingGaussianBlur(sigma: side * 0.02 * z.backgroundBlur) }
        }
        if z.backgroundBrightness != 0 { apply(.background) { exposure($0, z.backgroundBrightness * 0.8) } }
        if z.backgroundDesaturate > 0 { apply(.background, z.backgroundDesaturate) { controls($0, saturation: 0) } }

        return img.cropped(to: extent)
    }

    /// Tints a zone so the user can check what an edit will touch.
    static func highlight(_ input: CIImage, zone: Zone, masks: ZoneMaskSet) -> CIImage {
        let extent = input.extent
        guard let mask = masks.mask(zone, for: extent, amount: 0.55) else { return input }
        let tint = CIImage(color: CIColor(red: 0.83, green: 0.40, blue: 0.45)).cropped(to: extent)
        let blend = CIFilter.blendWithMask()
        blend.inputImage = tint
        blend.backgroundImage = input
        blend.maskImage = mask
        return (blend.outputImage ?? input).cropped(to: extent)
    }
}
