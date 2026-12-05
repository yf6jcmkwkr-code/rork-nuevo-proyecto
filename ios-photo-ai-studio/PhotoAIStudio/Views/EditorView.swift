import SwiftUI
import SwiftData
import CoreImage

enum EditorTool: String, CaseIterable, Identifiable {
    case zones, light, color, detail, framing
    var id: String { rawValue }
    var label: String {
        switch self {
        case .zones: "Zonas"
        case .light: "Luz"
        case .color: "Color"
        case .detail: "Detalle"
        case .framing: "Encuadre"
        }
    }
    var icon: String {
        switch self {
        case .zones: "person.crop.rectangle"
        case .light: "sun.max"
        case .color: "paintpalette"
        case .detail: "wand.and.rays"
        case .framing: "crop"
        }
    }
}

enum ZoneGroup: String, CaseIterable, Identifiable {
    case skin, eyes, features, hair, clothing, background
    var id: String { rawValue }
    var label: String {
        switch self {
        case .skin: "Piel"
        case .eyes: "Ojos"
        case .features: "Cejas y labios"
        case .hair: "Cabello"
        case .clothing: "Ropa"
        case .background: "Fondo"
        }
    }
    var zones: [Zone] {
        switch self {
        case .skin: [.faceSkin, .face]
        case .eyes: [.eyes, .underEyes]
        case .features: [.brows, .lips]
        case .hair: [.hair]
        case .clothing: [.clothing]
        case .background: [.background]
        }
    }
    static func initial(for module: EditModule) -> ZoneGroup {
        switch module {
        case .face: .eyes
        case .hair: .hair
        case .wardrobe: .clothing
        default: .skin
        }
    }
}

struct EditorView: View {
    let asset: PhotoAsset
    let module: EditModule

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.storage) private var storage
    @Query private var profiles: [MasterProfile]

    @State private var adjustments: Adjustments
    @State private var history: [Adjustments]
    @State private var historyIndex = 0
    @State private var tool: EditorTool
    @State private var source: CIImage?
    @State private var preview: UIImage?
    @State private var showOriginal = false
    @State private var saving = false
    @State private var errorText: String?
    @State private var savedTick = 0
    @State private var masks: ZoneMaskSet?
    @State private var detectingZones = false
    @State private var zoneGroup: ZoneGroup
    @State private var highlightZone: Zone?

    init(asset: PhotoAsset, module: EditModule, initial: Adjustments, startTool: EditorTool) {
        self.asset = asset
        self.module = module
        _adjustments = State(initialValue: initial)
        _history = State(initialValue: [initial])
        _tool = State(initialValue: startTool)
        _zoneGroup = State(initialValue: ZoneGroup.initial(for: module))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ZStack {
                    if let preview, !showOriginal {
                        Image(uiImage: preview).resizable().aspectRatio(contentMode: .fit)
                    } else if let source, let cg = ImagePipeline.cgImage(source) {
                        Image(uiImage: UIImage(cgImage: cg)).resizable().aspectRatio(contentMode: .fit)
                    } else {
                        ProgressView().tint(Theme.blush)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 12)
                .overlay(alignment: .top) {
                    Text(showOriginal ? "Original" : "Mantén pulsado para ver el original")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.cocoa)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: .capsule)
                        .padding(.top, 8)
                }
                .onLongPressGesture(minimumDuration: 0.15, perform: {}, onPressingChanged: { pressing in
                    showOriginal = pressing
                })

                controls
            }
            .screenBackground()
            .navigationTitle(module.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItemGroup(placement: .principal) {
                    HStack(spacing: 18) {
                        Button { step(-1) } label: { Image(systemName: "arrow.uturn.backward") }
                            .disabled(historyIndex == 0)
                        Button { step(1) } label: { Image(systemName: "arrow.uturn.forward") }
                            .disabled(historyIndex >= history.count - 1)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { save() } label: {
                        if saving { ProgressView() } else { Text("Guardar").bold() }
                    }
                    .disabled(saving || adjustments.isIdentity)
                }
            }
            .alert("No se pudo guardar", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorText ?? "") }
            .sensoryFeedback(.success, trigger: savedTick)
        }
        .task {
            let url = PhotoLibraryService.workingSource(for: asset, storage: storage)
            source = await Task.detached { ImagePipeline.loadCI(url: url, maxPixel: 1600) }.value
            await renderPreview()
            await detectZones()
        }
        .onChange(of: highlightZone) { _, _ in
            Task { await renderPreview() }
        }
        .task(id: adjustments) {
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            await renderPreview()
        }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 14) {
            Picker("Herramienta", selection: $tool) {
                ForEach(EditorTool.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)

            ScrollView {
                VStack(spacing: 10) {
                    switch tool {
                    case .zones:
                        zoneControls
                    case .light:
                        slider("Exposición", \.exposure)
                        slider("Contraste", \.contrast)
                        slider("Luces", \.highlights)
                        slider("Sombras", \.shadows)
                    case .color:
                        slider("Temperatura", \.temperature)
                        slider("Matiz", \.tint)
                        slider("Saturación", \.saturation)
                        slider("Intensidad", \.vibrance)
                    case .detail:
                        slider("Nitidez", \.sharpness, range: 0...1)
                        slider("Reducción de ruido", \.noiseReduction, range: 0...1)
                        slider("Acabado editorial", \.editorialFinish, range: 0...1)
                        Toggle("Mejora automática", isOn: binding(\.autoEnhance))
                            .font(.subheadline)
                            .foregroundStyle(Theme.ink)
                            .padding(.top, 4)
                    case .framing:
                        framingControls
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(height: tool == .zones ? 250 : 210)
        }
        .padding(16)
        .background(Theme.canvas.opacity(0.96))
        .clipShape(.rect(topLeadingRadius: 28, topTrailingRadius: 28))
        .shadow(color: Theme.cocoa.opacity(0.06), radius: 12, y: -4)
    }

    private var zoneControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(ZoneGroup.allCases) { group in
                        let available = masks.map { m in group.zones.contains(where: m.has) } ?? true
                        Button {
                            zoneGroup = group
                            if highlightZone != nil { highlightZone = group.zones.first(where: { masks?.has($0) == true }) }
                        } label: {
                            HStack(spacing: 5) {
                                Text(group.label)
                                if !available { Image(systemName: "eye.slash").font(.caption2) }
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(zoneGroup == group ? .white : (available ? Theme.ink : Theme.muted))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(zoneGroup == group ? Theme.rose : Theme.surface, in: .capsule)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)

            if masks == nil {
                HStack(spacing: 10) {
                    ProgressView().tint(Theme.blush)
                    Text("Detectando rostro, cabello, ropa y fondo en el iPhone…")
                        .font(.footnote)
                        .foregroundStyle(Theme.cocoa)
                }
                .padding(.vertical, 8)
            } else if let masks {
                let present = zoneGroup.zones.filter(masks.has)
                if present.isEmpty {
                    Text("Esta zona no se ha detectado en la foto, así que no se puede editar sin tocar el resto.")
                        .font(.footnote)
                        .foregroundStyle(Theme.cocoa)
                } else {
                    Toggle(isOn: Binding(
                        get: { highlightZone != nil },
                        set: { highlightZone = $0 ? present.first : nil }
                    )) {
                        HStack(spacing: 6) {
                            Text("Ver zona")
                            if present.contains(where: masks.estimated.contains) {
                                Text("Estimada")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Theme.cocoa)
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(Theme.surface, in: .capsule)
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(Theme.ink)
                    }
                    .tint(Theme.blush)
                    groupSliders(present)
                }
                ForEach(masks.notes, id: \.self) { note in
                    Text(note).font(.caption).foregroundStyle(Theme.muted)
                }
            }
        }
    }

    @ViewBuilder
    private func groupSliders(_ present: [Zone]) -> some View {
        switch zoneGroup {
        case .skin:
            if present.contains(.faceSkin) {
                slider("Suavizar piel", \.z.skinSmooth, range: 0...1)
                slider("Luminosidad de piel", \.z.skinGlow)
            }
            if present.contains(.face) { slider("Luz en el rostro", \.z.faceLight) }
        case .eyes:
            if present.contains(.eyes) { slider("Iluminar ojos", \.z.eyeBrighten, range: 0...1) }
            if present.contains(.underEyes) { slider("Atenuar ojeras", \.z.underEyeLift, range: 0...1) }
        case .features:
            if present.contains(.brows) { slider("Definir cejas", \.z.browDefine, range: 0...1) }
            if present.contains(.lips) { slider("Color de labios", \.z.lipColor) }
        case .hair:
            slider("Aclarar u oscurecer", \.z.hairBrightness)
            slider("Tono", \.z.hairHue)
            slider("Intensidad del color", \.z.hairSaturation)
            slider("Reflejos y brillo", \.z.hairShine, range: 0...1)
        case .clothing:
            slider("Cambiar color", \.z.clothingHue)
            slider("Intensidad del color", \.z.clothingSaturation)
            slider("Brillo", \.z.clothingBrightness)
        case .background:
            slider("Desenfocar fondo", \.z.backgroundBlur, range: 0...1)
            slider("Brillo del fondo", \.z.backgroundBrightness)
            slider("Quitar color al fondo", \.z.backgroundDesaturate, range: 0...1)
        }
    }

    private var framingControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(CropAspect.allCases) { aspect in
                        Button {
                            adjustments.crop = aspect
                            commit()
                        } label: {
                            Text(aspect.label)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(adjustments.crop == aspect ? .white : Theme.ink)
                                .padding(.horizontal, 16).padding(.vertical, 9)
                                .background(adjustments.crop == aspect ? Theme.rose : Theme.surface, in: .capsule)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            slider("Acercar", \.cropZoom, range: 1...3)
            Button {
                adjustments.rotationQuarterTurns += 1
                commit()
            } label: {
                Label("Girar 90°", systemImage: "rotate.right")
            }
            .buttonStyle(SoftButtonStyle())
            Text("Ampliación con superresolución, extensión generativa y clonado: pendientes de modelo.")
                .font(.caption)
                .foregroundStyle(Theme.muted)
        }
    }

    private func binding<T>(_ key: WritableKeyPath<Adjustments, T>) -> Binding<T> {
        Binding(get: { adjustments[keyPath: key] }, set: { adjustments[keyPath: key] = $0; commit() })
    }

    private func slider(_ title: String, _ key: WritableKeyPath<Adjustments, Double>, range: ClosedRange<Double> = -1...1) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).font(.subheadline).foregroundStyle(Theme.ink)
                Spacer()
                Text(range.lowerBound >= 1 ? String(format: "%.1fx", adjustments[keyPath: key]) : "\(Int((adjustments[keyPath: key] * 100).rounded()))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.muted)
            }
            Slider(value: Binding(get: { adjustments[keyPath: key] }, set: { adjustments[keyPath: key] = $0 }), in: range) { editing in
                if !editing { commit() }
            }
            .tint(Theme.blush)
        }
        .onTapGesture(count: 2) {
            adjustments[keyPath: key] = range.lowerBound >= 1 ? 1 : 0
            commit()
        }
    }

    // MARK: History

    private func commit() {
        guard history[historyIndex] != adjustments else { return }
        history = Array(history.prefix(historyIndex + 1)) + [adjustments]
        historyIndex = history.count - 1
    }

    private func step(_ delta: Int) {
        let next = historyIndex + delta
        guard history.indices.contains(next) else { return }
        historyIndex = next
        adjustments = history[next]
    }

    // MARK: Rendering

    private func detectZones() async {
        guard let source, masks == nil, !detectingZones else { return }
        detectingZones = true
        let built = await Task.detached(priority: .userInitiated) { () -> ZoneMaskSet in
            guard let cg = ImagePipeline.cgImage(source) else { return .empty }
            return ZoneMaskBuilder.build(cgImage: cg)
        }.value
        masks = built
        detectingZones = false
        await renderPreview()
    }

    private func renderPreview() async {
        guard let source else { return }
        let adj = adjustments
        let currentMasks = masks
        let highlight = tool == .zones ? highlightZone : nil
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let cg = ImagePipeline.cgImage(ImagePipeline.render(source, adj, masks: currentMasks, highlight: highlight)) else { return nil }
            return UIImage(cgImage: cg)
        }.value
        if let image { preview = image }
    }

    private func save() {
        saving = true
        let profile = profiles.first
        let request = OperationRequest(
            sourceURL: PhotoLibraryService.workingSource(for: asset, storage: storage),
            projectID: asset.project?.id, profileID: profile?.id, profileVersion: profile?.version,
            module: module, instruction: adjustments.summary, zone: nil, engineID: EngineRegistry.localID,
            maxPixel: nil, externalAuthorized: false, adjustments: adjustments
        )
        Task {
            let result = await OperationRunner.execute(request)
            if result.status == .completed,
               await PhotoLibraryService.saveVersion(result: result, request: request, summary: adjustments.summary, asset: asset, storage: storage, context: context) != nil {
                savedTick += 1
                saving = false
                dismiss()
            } else {
                saving = false
                errorText = result.errorMessage ?? "Inténtalo de nuevo."
            }
        }
    }
}
