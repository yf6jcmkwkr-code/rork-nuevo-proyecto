import SwiftUI
import SwiftData

struct PhotoDetailView: View {
    @Bindable var asset: PhotoAsset

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.storage) private var storage
    @Query(sort: \Project.name) private var projects: [Project]

    @State private var comparing = false
    @State private var editing = false
    @State private var confirmDeletePhoto = false
    @State private var versionToDelete: PhotoVersion?

    private var originalURL: URL { storage.url(.originals, asset.originalFile) }
    private var currentURL: URL { PhotoLibraryService.workingSource(for: asset, storage: storage) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Group {
                    if comparing, asset.selectedVersion != nil {
                        CompareSlider(before: originalURL, after: currentURL)
                    } else {
                        LocalImage(url: currentURL, maxPixel: 1600, contentMode: .fit)
                    }
                }
                .frame(height: 440)
                .frame(maxWidth: .infinity)
                .background(Theme.surface.opacity(0.5), in: .rect(cornerRadius: 24))
                .clipShape(.rect(cornerRadius: 24))

                if asset.selectedVersion != nil {
                    Toggle(isOn: $comparing.animation(.snappy)) {
                        Label("Comparar con el original", systemImage: "rectangle.split.2x1")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.ink)
                    }
                    .tint(Theme.rose)
                }

                versionsStrip

                infoCard

                Button { editing = true } label: { Label("Editar esta versión", systemImage: "slider.horizontal.3") }
                    .buttonStyle(PrimaryButtonStyle())

                HStack(spacing: 10) {
                    ShareLink(item: currentURL) { Label("Exportar", systemImage: "square.and.arrow.up") }
                        .buttonStyle(SoftButtonStyle())
                    Menu {
                        Button("Sin proyecto") { asset.project = nil; try? context.save() }
                        ForEach(projects) { p in
                            Button(p.name) { asset.project = p; try? context.save() }
                        }
                    } label: {
                        Label(asset.project?.name ?? "Proyecto", systemImage: "folder")
                    }
                    .buttonStyle(SoftButtonStyle())
                    Spacer()
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle(asset.selectedVersion == nil ? "Original" : "Versión")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    asset.isFavorite.toggle()
                    try? context.save()
                } label: {
                    Image(systemName: asset.isFavorite ? "heart.fill" : "heart")
                        .foregroundStyle(Theme.rose)
                        .contentTransition(.symbolEffect(.replace))
                }
                .sensoryFeedback(.impact(weight: .light), trigger: asset.isFavorite)
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("Eliminar foto y versiones", systemImage: "trash", role: .destructive) { confirmDeletePhoto = true }
            }
        }
        .fullScreenCover(isPresented: $editing) {
            EditorView(asset: asset, module: .pro, initial: Adjustments(), startTool: .light)
        }
        .confirmationDialog("¿Eliminar esta foto?", isPresented: $confirmDeletePhoto, titleVisibility: .visible) {
            Button("Eliminar original y \(asset.versions.count) versiones", role: .destructive) {
                PhotoLibraryService.deleteAsset(asset, storage: storage, context: context)
                dismiss()
            }
        } message: {
            Text("Se borrará del almacenamiento privado de la app. No afecta a tu Fototeca de iOS.")
        }
        .confirmationDialog("¿Eliminar esta versión?", isPresented: Binding(get: { versionToDelete != nil }, set: { if !$0 { versionToDelete = nil } }), titleVisibility: .visible) {
            Button("Eliminar versión", role: .destructive) {
                if let v = versionToDelete { PhotoLibraryService.deleteVersion(v, storage: storage, context: context) }
                versionToDelete = nil
            }
        }
    }

    private var versionsStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Versiones")
                .font(.headline)
                .foregroundStyle(Theme.ink)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    versionThumb(label: "Original", thumb: asset.thumbFile, selected: asset.selectedVersionID == nil) {
                        asset.selectedVersionID = nil
                    }
                    ForEach(Array(asset.sortedVersions.enumerated()), id: \.element.id) { index, v in
                        versionThumb(label: "V\(index + 1)", thumb: v.thumbFile, selected: asset.selectedVersionID == v.id) {
                            asset.selectedVersionID = v.id
                        }
                        .contextMenu {
                            Button("Eliminar versión", systemImage: "trash", role: .destructive) { versionToDelete = v }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private func versionThumb(label: String, thumb: String?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy) { action() }
            try? context.save()
        } label: {
            VStack(spacing: 6) {
                LocalImage(url: thumb.map(storage.thumbURL), maxPixel: 240)
                    .frame(width: 70, height: 88)
                    .clipShape(.rect(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Theme.rose : .clear, lineWidth: 2.5))
                Text(label)
                    .font(.caption.weight(selected ? .bold : .regular))
                    .foregroundStyle(selected ? Theme.rose : Theme.muted)
            }
        }
        .buttonStyle(PressableCardStyle())
        .sensoryFeedback(.selection, trigger: selected)
    }

    @ViewBuilder
    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let v = asset.selectedVersion {
                row("Módulo", v.module)
                row("Cambios", v.summary)
                row("Motor", "\(v.engineName) · \(v.engineVersion)")
                if let pv = v.profileVersion { row("Perfil Maestro", "v\(pv)") }
                row("Tiempo", "\(v.durationMs) ms")
                row("Fecha", v.createdAt.formatted(date: .abbreviated, time: .shortened))
                if !v.warnings.isEmpty {
                    Label(v.warnings, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(Theme.estimatedFG)
                }
            } else {
                row("Estado", "Original protegido, nunca se modifica")
                row("Resolución", "\(asset.pixelWidth) × \(asset.pixelHeight)")
                row("Importada", asset.createdAt.formatted(date: .abbreviated, time: .shortened))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 20)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title).font(.subheadline).foregroundStyle(Theme.muted).frame(width: 110, alignment: .leading)
            Text(value).font(.subheadline).foregroundStyle(Theme.ink)
            Spacer(minLength: 0)
        }
    }
}
