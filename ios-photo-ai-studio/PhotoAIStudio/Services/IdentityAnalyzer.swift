import Foundation
import Vision
import CoreImage
import CoreGraphics
import CoreVideo

nonisolated struct RGB: Codable, Sendable, Hashable {
    var r: Double
    var g: Double
    var b: Double

    var hex: String {
        String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }

    var luminance: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }

    var hsb: (h: Double, s: Double, v: Double) {
        let maxV = max(r, g, b), minV = min(r, g, b)
        let delta = maxV - minV
        var h = 0.0
        if delta > 0 {
            if maxV == r { h = 60 * (((g - b) / delta).truncatingRemainder(dividingBy: 6)) }
            else if maxV == g { h = 60 * (((b - r) / delta) + 2) }
            else { h = 60 * (((r - g) / delta) + 4) }
        }
        if h < 0 { h += 360 }
        return (h, maxV == 0 ? 0 : delta / maxV, maxV)
    }
}

/// Measurements extracted on-device from one reference photo. Ratios are relative to face size,
/// so they compare across distances and resolutions.
nonisolated struct ReferenceMeasurements: Codable, Sendable {
    static let currentAnalyzerVersion = 2
    var analyzerVersion: Int?
    var imageWidth: Int = 0
    var imageHeight: Int = 0
    var brightness: Double = 0

    var faceCount: Int = 0
    var yaw: Double?
    var roll: Double?
    var pitch: Double?
    var captureQuality: Double?
    var faceAreaFraction: Double?

    var faceWidthToHeight: Double?
    var eyeSpacing: Double?
    var eyeOpenness: Double?
    var browToEye: Double?
    var noseWidth: Double?
    var mouthWidth: Double?
    var lipFullness: Double?
    var smileCurve: Double?
    var jawRatio: Double?
    var asymmetry: Double?
    var skinColor: RGB?
    var skinTexture: Double?
    var lightBalance: Double?

    var hairColor: RGB?
    var hairFromSegmentation: Bool = false
    var hairVolume: Double?

    var bodyDetected: Bool = false
    var visibleJoints: Int = 0
    var shoulderHipRatio: Double?
    var shoulderTilt: Double?
    var fullBody: Bool = false

    var hasFace: Bool { faceCount > 0 }

    var angle: FaceAngle? {
        guard hasFace else { return nil }
        let y = abs(yaw ?? 0)
        if y < 0.2 { return .frontal }
        if y < 0.6 { return .threeQuarter }
        return .profile
    }
}

nonisolated enum FaceAngle: String, Codable, Sendable {
    case frontal, threeQuarter, profile

    var label: String {
        switch self {
        case .frontal: "Frontal"
        case .threeQuarter: "Tres cuartos"
        case .profile: "Perfil"
        }
    }
}

/// On-device analysis with Apple Vision. Nothing leaves the iPhone.
nonisolated enum IdentityAnalyzer {
    static let engineName = "Apple Vision (local)"

    static func analyze(url: URL) -> ReferenceMeasurements? {
        guard let cg = UserStorage.downsample(url: url, maxPixel: 1280) else { return nil }
        return analyze(cgImage: cg)
    }

    static func analyze(cgImage: CGImage) -> ReferenceMeasurements {
        var m = ReferenceMeasurements()
        m.analyzerVersion = ReferenceMeasurements.currentAnalyzerVersion
        let width = cgImage.width, height = cgImage.height
        m.imageWidth = width
        m.imageHeight = height
        let size = CGSize(width: width, height: height)
        let pixels = PixelBuffer(cgImage: cgImage)
        m.brightness = pixels?.averageLuminance() ?? 0

        let landmarks = VNDetectFaceLandmarksRequest()
        let quality = VNDetectFaceCaptureQualityRequest()
        let body = VNDetectHumanBodyPoseRequest()
        let segmentation = VNGeneratePersonSegmentationRequest()
        segmentation.qualityLevel = .balanced
        segmentation.outputPixelFormat = kCVPixelFormatType_OneComponent8

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up)
        VisionSupport.perform(landmarks, on: handler, stage: "landmarks")
        VisionSupport.perform(quality, on: handler, stage: "quality")
        VisionSupport.perform(body, on: handler, stage: "body")
        VisionSupport.perform(segmentation, on: handler, stage: "segmentation")
        let mask: CVPixelBuffer? = segmentation.results?.first?.pixelBuffer

        let faces = (landmarks.results ?? []).sorted { $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height }
        m.faceCount = faces.count

        if let face = faces.first {
            m.yaw = face.yaw?.doubleValue
            m.roll = face.roll?.doubleValue
            m.pitch = face.pitch?.doubleValue
            m.faceAreaFraction = Double(face.boundingBox.width * face.boundingBox.height)
            if let q = quality.results?.first(where: { abs($0.boundingBox.midX - face.boundingBox.midX) < 0.1 })?.faceCaptureQuality {
                m.captureQuality = Double(q)
            }
            measureFace(face, size: size, pixels: pixels, mask: mask, into: &m)
        }

        if let pose = body.results?.first {
            measureBody(pose, size: size, into: &m)
        }
        return m
    }

    // MARK: Face

    private static func points(_ region: VNFaceLandmarkRegion2D?, size: CGSize) -> [CGPoint] {
        guard let region else { return [] }
        return region.pointsInImage(imageSize: size).map { CGPoint(x: $0.x, y: size.height - $0.y) }
    }

    private static func center(_ pts: [CGPoint]) -> CGPoint? {
        guard !pts.isEmpty else { return nil }
        let sx = pts.reduce(0) { $0 + $1.x }, sy = pts.reduce(0) { $0 + $1.y }
        return CGPoint(x: sx / CGFloat(pts.count), y: sy / CGFloat(pts.count))
    }

    private static func extent(_ pts: [CGPoint]) -> CGRect? {
        guard let minX = pts.map(\.x).min(), let maxX = pts.map(\.x).max(),
              let minY = pts.map(\.y).min(), let maxY = pts.map(\.y).max() else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func measureFace(_ face: VNFaceObservation, size: CGSize, pixels: PixelBuffer?, mask: CVPixelBuffer?, into m: inout ReferenceMeasurements) {
        let box = CGRect(
            x: face.boundingBox.minX * size.width,
            y: (1 - face.boundingBox.maxY) * size.height,
            width: face.boundingBox.width * size.width,
            height: face.boundingBox.height * size.height
        )
        guard let lm = face.landmarks else { return }
        let contour = points(lm.faceContour, size: size)
        let leftEye = points(lm.leftEye, size: size)
        let rightEye = points(lm.rightEye, size: size)
        let leftBrow = points(lm.leftEyebrow, size: size)
        let rightBrow = points(lm.rightEyebrow, size: size)
        let nose = points(lm.nose, size: size)
        let lips = points(lm.outerLips, size: size)
        let median = points(lm.medianLine, size: size) + points(lm.noseCrest, size: size)

        let frontalEnough = abs(m.yaw ?? 0) < 0.35

        guard let contourBox = extent(contour), contourBox.width > 4 else { return }
        let faceWidth = contourBox.width
        let browTop = (leftBrow + rightBrow).map(\.y).min() ?? box.minY
        let faceHeight = max(contourBox.maxY - browTop, 1)

        if frontalEnough {
            m.faceWidthToHeight = Double(faceWidth / faceHeight)
        }

        if let lc = center(leftEye), let rc = center(rightEye) {
            if frontalEnough { m.eyeSpacing = Double(hypot(lc.x - rc.x, lc.y - rc.y) / faceWidth) }
            let opens = [leftEye, rightEye].compactMap(extent).filter { $0.width > 0 }.map { Double($0.height / $0.width) }
            if !opens.isEmpty { m.eyeOpenness = opens.reduce(0, +) / Double(opens.count) }
            if let lb = center(leftBrow), let rb = center(rightBrow) {
                let d = ((lc.y - lb.y) + (rc.y - rb.y)) / 2
                m.browToEye = Double(d / faceHeight)
            }
            if frontalEnough, let mid = center(median) {
                let a = abs(mid.x - lc.x), b = abs(rc.x - mid.x)
                var asym = [Double(abs(a - b) / max(a + b, 1))]
                if let lipsBox = extent(lips) {
                    let la = abs(mid.x - lipsBox.minX), lb2 = abs(lipsBox.maxX - mid.x)
                    asym.append(Double(abs(la - lb2) / max(la + lb2, 1)))
                }
                m.asymmetry = asym.reduce(0, +) / Double(asym.count)
            }
        }

        if frontalEnough, let noseBox = extent(nose) {
            m.noseWidth = Double(noseBox.width / faceWidth)
        }

        if let lipsBox = extent(lips), lipsBox.width > 0 {
            if frontalEnough { m.mouthWidth = Double(lipsBox.width / faceWidth) }
            m.lipFullness = Double(lipsBox.height / lipsBox.width)
            if let left = lips.min(by: { $0.x < $1.x }), let right = lips.max(by: { $0.x < $1.x }) {
                let cornersY = (left.y + right.y) / 2
                m.smileCurve = Double((lipsBox.midY - cornersY) / lipsBox.width)
            }
        }

        if frontalEnough {
            let threshold = contourBox.minY + contourBox.height * 0.65
            let lower = contour.filter { $0.y >= threshold }
            if let lowerBox = extent(lower) { m.jawRatio = Double(lowerBox.width / faceWidth) }
        }

        guard let pixels else { return }

        // Cheek band between eyes and mouth.
        if let eyesY = center(leftEye + rightEye)?.y, let mouthY = center(lips)?.y {
            let cheek = CGRect(x: contourBox.midX - faceWidth * 0.3, y: eyesY + (mouthY - eyesY) * 0.25,
                               width: faceWidth * 0.6, height: max((mouthY - eyesY) * 0.55, 2))
            m.skinColor = pixels.averageColor(in: cheek)
            m.skinTexture = pixels.highFrequencyEnergy(in: cheek)
            let leftHalf = CGRect(x: cheek.minX, y: cheek.minY, width: cheek.width / 2, height: cheek.height)
            let rightHalf = CGRect(x: cheek.midX, y: cheek.minY, width: cheek.width / 2, height: cheek.height)
            if let l = pixels.averageColor(in: leftHalf)?.luminance, let r = pixels.averageColor(in: rightHalf)?.luminance, l + r > 0 {
                m.lightBalance = (l - r) / (l + r)
            }
        }

        // Hair: region above the brows, restricted to the person mask when available.
        let hairRegion = CGRect(x: box.minX - box.width * 0.25, y: browTop - faceHeight * 0.75,
                                width: box.width * 1.5, height: faceHeight * 0.6)
        if let mask {
            let maskReader = MaskReader(buffer: mask, imageSize: size)
            if let result = pixels.averageColor(in: hairRegion, where: { maskReader.value(at: $0) > 0.5 }) {
                m.hairColor = result
                m.hairFromSegmentation = true
            }
            let bandY = browTop - faceHeight * 0.35
            if let width = maskReader.maskedWidth(atY: bandY, minX: box.minX - box.width, maxX: box.maxX + box.width) {
                m.hairVolume = Double(width / faceWidth)
            }
        } else {
            m.hairColor = pixels.averageColor(in: hairRegion.insetBy(dx: box.width * 0.3, dy: faceHeight * 0.1))
        }
    }

    // MARK: Body

    private static func measureBody(_ pose: VNHumanBodyPoseObservation, size: CGSize, into m: inout ReferenceMeasurements) {
        guard let joints = try? pose.recognizedPoints(.all) else { return }
        let visible = joints.filter { $0.value.confidence > 0.3 }
        m.visibleJoints = visible.count
        m.bodyDetected = visible.count >= 6
        func p(_ name: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
            guard let j = visible[name] else { return nil }
            return CGPoint(x: j.location.x * size.width, y: (1 - j.location.y) * size.height)
        }
        if let ls = p(.leftShoulder), let rs = p(.rightShoulder) {
            let shoulder = hypot(ls.x - rs.x, ls.y - rs.y)
            m.shoulderTilt = Double(atan2(rs.y - ls.y, rs.x - ls.x) * 180 / .pi)
            if let m1 = m.shoulderTilt, abs(m1) > 90 { m.shoulderTilt = m1 > 0 ? m1 - 180 : m1 + 180 }
            if let lh = p(.leftHip), let rh = p(.rightHip) {
                let hip = hypot(lh.x - rh.x, lh.y - rh.y)
                if hip > 2 { m.shoulderHipRatio = Double(shoulder / hip) }
            }
        }
        m.fullBody = p(.leftAnkle) != nil || p(.rightAnkle) != nil
    }
}

// MARK: Vision support

nonisolated enum VisionSupport {
    /// Runs one request on its own so a failing request never blocks the others.
    /// The iOS Simulator has no Neural Engine, so there requests are pinned to the CPU.
    @discardableResult
    static func perform(_ request: VNRequest, on handler: VNImageRequestHandler, stage: String) -> Bool {
        #if targetEnvironment(simulator)
        if let devices = try? request.supportedComputeStageDevices {
            for (computeStage, list) in devices {
                if let cpu = list.first(where: { if case .cpu = $0 { return true } else { return false } }) {
                    request.setComputeDevice(cpu, for: computeStage)
                }
            }
        }
        #endif
        do {
            try handler.perform([request])
            return true
        } catch {
            Diagnostics.log("vision_failed", ["stage": stage, "error": error.localizedDescription])
            return false
        }
    }
}

// MARK: Pixel helpers

nonisolated struct PixelBuffer {
    let width: Int
    let height: Int
    let data: [UInt8]

    init?(cgImage: CGImage) {
        let width = cgImage.width
        let height = cgImage.height
        self.width = width
        self.height = height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ok: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        data = bytes
    }

    private func clamp(_ rect: CGRect) -> (Int, Int, Int, Int)? {
        let x0 = max(0, Int(rect.minX)), y0 = max(0, Int(rect.minY))
        let x1 = min(width - 1, Int(rect.maxX)), y1 = min(height - 1, Int(rect.maxY))
        guard x1 > x0, y1 > y0 else { return nil }
        return (x0, y0, x1, y1)
    }

    func averageLuminance() -> Double {
        var total = 0.0, count = 0.0
        let step = max(1, min(width, height) / 128)
        for y in stride(from: 0, to: height, by: step) {
            for x in stride(from: 0, to: width, by: step) {
                let i = (y * width + x) * 4
                total += (0.2126 * Double(data[i]) + 0.7152 * Double(data[i + 1]) + 0.0722 * Double(data[i + 2])) / 255
                count += 1
            }
        }
        return count > 0 ? total / count : 0
    }

    func averageColor(in rect: CGRect, where include: ((CGPoint) -> Bool)? = nil) -> RGB? {
        guard let (x0, y0, x1, y1) = clamp(rect) else { return nil }
        var r = 0.0, g = 0.0, b = 0.0, n = 0.0
        let step = max(1, (x1 - x0) / 64)
        for y in stride(from: y0, through: y1, by: step) {
            for x in stride(from: x0, through: x1, by: step) {
                if let include, !include(CGPoint(x: x, y: y)) { continue }
                let i = (y * width + x) * 4
                r += Double(data[i]); g += Double(data[i + 1]); b += Double(data[i + 2]); n += 1
            }
        }
        guard n > 12 else { return nil }
        return RGB(r: r / n / 255, g: g / n / 255, b: b / n / 255)
    }

    /// Mean absolute Laplacian of luminance: higher means more visible fine texture.
    func highFrequencyEnergy(in rect: CGRect) -> Double? {
        guard let (x0, y0, x1, y1) = clamp(rect.insetBy(dx: 1, dy: 1)), x1 - x0 > 4, y1 - y0 > 4 else { return nil }
        func lum(_ x: Int, _ y: Int) -> Double {
            let i = (y * width + x) * 4
            return 0.299 * Double(data[i]) + 0.587 * Double(data[i + 1]) + 0.114 * Double(data[i + 2])
        }
        var total = 0.0, n = 0.0
        for y in (y0 + 1)..<y1 {
            for x in (x0 + 1)..<x1 {
                let lap = 4 * lum(x, y) - lum(x - 1, y) - lum(x + 1, y) - lum(x, y - 1) - lum(x, y + 1)
                total += abs(lap); n += 1
            }
        }
        return n > 0 ? total / n / 255 : nil
    }
}

nonisolated struct MaskReader {
    let buffer: CVPixelBuffer
    let imageSize: CGSize

    func value(at point: CGPoint) -> Double {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return 0 }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let mx = min(w - 1, max(0, Int(point.x / imageSize.width * CGFloat(w))))
        let my = min(h - 1, max(0, Int(point.y / imageSize.height * CGFloat(h))))
        let v = base.load(fromByteOffset: my * row + mx, as: UInt8.self)
        return Double(v) / 255
    }

    func maskedWidth(atY y: CGFloat, minX: CGFloat, maxX: CGFloat) -> CGFloat? {
        var first: CGFloat?, last: CGFloat?
        var x = max(0, minX)
        let end = min(imageSize.width - 1, maxX)
        let step = max(1, (end - x) / 200)
        while x <= end {
            if value(at: CGPoint(x: x, y: y)) > 0.5 {
                if first == nil { first = x }
                last = x
            }
            x += step
        }
        guard let first, let last, last > first else { return nil }
        return last - first
    }
}
