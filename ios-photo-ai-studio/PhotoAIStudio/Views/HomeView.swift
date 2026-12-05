import SwiftUI
import SwiftData

struct HomeView: View {
    let openProfile: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.storage) private var storage
    @Query private var profiles: [MasterProfile]
    @Query(sort: \PhotoAsset.createdAt, order: .reverse) private var recent: [PhotoAsset]

    private let modules: [EditModule] = [.rescue, .skin, .face, .hair, .body, .wardrobe, .pro, .framing]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    profileCard
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                        ForEach(modules) { module in
                            NavigationLink(value: module) {
                                ModuleTile(module: module)
                            }
                            .buttonStyle(PressableCardStyle())
                        }
                    }
                    if !recent.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Recientes")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(Theme.ink)
                            ScrollView(.horizontal) {
                                HStack(spacing: 10) {
                                    ForEach(recent.prefix(10)) { asset in
                                        NavigationLink(value: asset) {
                                            LocalImage(url: asset.displayThumb.map(storage.thumbURL), maxPixel: 300)
                                                .frame(width: 96, height: 120)
                                                .clipShape(.rect(cornerRadius: 16))
                                        }
                                        .buttonStyle(PressableCardStyle())
                                    }
                                }
                            }
                            .scrollIndicators(.hidden)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .screenBackground()
            .navigationTitle("Inicio")
            .navigationDestination(for: EditModule.self) { ModuleView(module: $0) }
            .navigationDestination(for: PhotoAsset.self) { PhotoDetailView(asset: $0) }
        }
    }

    private var profile: MasterProfile? { profiles.first }

    private var profileCard: some View {
        let completeness = profile.map { IdentityProfileService.completeness($0) } ?? 0
        let refCount = profile?.references.count ?? 0
        let ownPhoto = profile?.sortedReferences.first(where: { $0.measurements?.hasFace == true })
        return Button(action: openProfile) {
            ZStack(alignment: .leading) {
                Group {
                    if let ownPhoto {
                        LocalImage(url: storage.url(.references, ownPhoto.file), maxPixel: 900)
                    } else {
                        Image("editorialCover").resizable().aspectRatio(contentMode: .fill)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 240)
                .clipped()
                .overlay(LinearGradient(colors: [Theme.surface, Theme.surface.opacity(0.85), .clear], startPoint: .leading, endPoint: .trailing))

                VStack(alignment: .leading, spacing: 10) {
                    Text("Tu Perfil\nMaestro")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.leading)
                    Text(refCount == 0 ? "Empieza con tus fotos" : "Perfil al \(Int(completeness * 100))% · \(refCount) referencias")
                        .font(.subheadline)
                        .foregroundStyle(Theme.cocoa)
                    ProgressView(value: completeness)
                        .tint(Theme.blush)
                        .frame(width: 170)
                        .animation(.easeOut, value: completeness)
                }
                .padding(22)
            }
            .clipShape(.rect(cornerRadius: 28))
            .overlay(alignment: .bottomTrailing) {
                if ownPhoto == nil {
                    Text("Imagen ilustrativa")
                        .font(.caption2)
                        .foregroundStyle(Theme.cocoa)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: .capsule)
                        .padding(12)
                }
            }
            .shadow(color: Theme.cocoa.opacity(0.08), radius: 16, y: 8)
        }
        .buttonStyle(PressableCardStyle())
    }
}

struct ModuleTile: View {
    let module: EditModule

    var body: some View {
        HStack(spacing: 12) {
            IconTile(systemName: module.icon, size: 50)
            Text(module.title)
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 82)
        .card(radius: 22)
        .overlay(alignment: .topTrailing) {
            if !FeatureCatalog.hasLocalTools(module) {
                Circle().fill(Theme.champagne.opacity(0.7)).frame(width: 7, height: 7).padding(12)
            }
        }
    }
}
