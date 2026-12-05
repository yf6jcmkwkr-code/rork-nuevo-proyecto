import SwiftUI
import SwiftData

struct ModuleView: View {
    let module: EditModule

    @Query private var profiles: [MasterProfile]
    @State private var choosing = false
    @State private var editing: PhotoAsset?

    private var features: [FeatureStatus] { FeatureCatalog.features(for: module) }
    private var hasLocal: Bool { FeatureCatalog.hasLocalTools(module) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 16) {
                    IconTile(systemName: module.icon, size: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(module.title)
                            .font(.title2.weight(.bold))
                            .foregroundStyle(Theme.ink)
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(Theme.cocoa)
                    }
                }

                if let profile = profiles.first {
                    Label("Conectado a tu Perfil Maestro v\(profile.version) · \(profile.references.count) referencias", systemImage: "person.crop.circle.badge.checkmark")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.cocoa)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.surface, in: .rect(cornerRadius: 14))
                }

                VStack(spacing: 0) {
                    ForEach(Array(features.enumerated()), id: \.element.id) { index, feature in
                        HStack(spacing: 12) {
                            Image(systemName: feature.state == .implemented ? "checkmark.circle.fill" : "clock")
                                .foregroundStyle(feature.state == .implemented ? Theme.observedFG : Theme.muted)
                            Text(feature.name)
                                .font(.subheadline)
                                .foregroundStyle(Theme.ink)
                            Spacer(minLength: 8)
                            FeatureStateChip(state: feature.state)
                        }
                        .padding(.vertical, 14)
                        .padding(.horizontal, 16)
                        if index < features.count - 1 { Divider().overlay(Theme.blush.opacity(0.25)).padding(.leading, 46) }
                    }
                }
                .card(radius: 22)

                if hasLocal {
                    Button { choosing = true } label: {
                        Label(module == .rescue ? "Rescatar una foto" : "Elegir foto", systemImage: "photo.badge.plus")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Aún no disponible")
                            .font(.headline)
                            .foregroundStyle(Theme.ink)
                        Text("La deformación del cuerpo necesita un modelo generativo que use tu Perfil Maestro. No se simulan: cuando se integre un motor local o un proveedor que autorices, aparecerán aquí con su coste y su tratamiento de datos.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.cocoa)
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.surface.opacity(0.7), in: .rect(cornerRadius: 22))
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle(module.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $choosing) {
            PhotoChooserSheet(title: "Elige una foto") { asset in
                Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    editing = asset
                }
            }
        }
        .fullScreenCover(item: $editing) { asset in
            EditorView(asset: asset, module: module, initial: module == .rescue ? .rescuePreset : Adjustments(),
                       startTool: FeatureCatalog.usesZones(module) ? .zones : (module == .framing ? .framing : (module == .rescue ? .detail : .light)))
        }
    }

    private var subtitle: String {
        switch module {
        case .rescue: "Restauración local y comparación"
        case .skin: "Retoques naturales sin efecto plástico"
        case .face: "Rostro fiel a tu identidad"
        case .hair: "Color, volumen y peinados"
        case .body: "Proporciones respetando tu anatomía"
        case .wardrobe: "Prendas, colores y estilos"
        case .pro: "Luz, color y acabado editorial"
        case .framing: "Recortes y composición"
        case .assistant: "Edita con tus palabras"
        }
    }
}
