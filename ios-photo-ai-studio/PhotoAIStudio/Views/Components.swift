import SwiftUI
import SwiftData
import PhotosUI

extension EnvironmentValues {
    @Entry var storage: UserStorage = UserStorage(userID: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!)
}

/// Loads a local image file off the main thread, downsampled to the size it is shown at.
struct LocalImage: View {
    let url: URL?
    var maxPixel: Int = 600
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?

    var body: some View {
        Color(Theme.surface)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                } else {
                    ProgressView().tint(Theme.blush)
                }
            }
            .clipped()
            .task(id: url) {
                guard let url else { return }
                let px = maxPixel
                let loaded = await Task.detached(priority: .utility) { () -> UIImage? in
                    guard let cg = UserStorage.downsample(url: url, maxPixel: px) else { return nil }
                    return UIImage(cgImage: cg)
                }.value
                withAnimation(.easeOut(duration: 0.2)) { image = loaded }
            }
    }
}

struct StatusChip: View {
    let status: TraitStatus

    var body: some View {
        let (bg, fg): (Color, Color) = switch status {
        case .observed: (Theme.observedBG, Theme.observedFG)
        case .estimated: (Theme.estimatedBG, Theme.estimatedFG)
        case .undetermined: (Theme.undeterminedBG, Theme.undeterminedFG)
        }
        Text(status.label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(bg, in: .capsule)
            .fixedSize()
    }
}

struct FeatureStateChip: View {
    let state: FeatureState

    var body: some View {
        let (text, bg, fg): (String, Color, Color) = switch state {
        case .implemented: ("Local", Theme.observedBG, Theme.observedFG)
        case .pendingModel: ("Pendiente de modelo", Theme.estimatedBG, Theme.estimatedFG)
        case .pendingProvider: ("Pendiente de proveedor", Theme.undeterminedBG, Theme.undeterminedFG)
        case .blocked: ("Bloqueada", Theme.undeterminedBG, Theme.undeterminedFG)
        }
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(bg, in: .capsule)
            .fixedSize()
    }
}

struct IconTile: View {
    let systemName: String
    var size: CGFloat = 52

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.42, weight: .regular))
            .foregroundStyle(Theme.cocoa)
            .frame(width: size, height: size)
            .background(Theme.surface, in: .rect(cornerRadius: size * 0.3))
    }
}

/// Drag the handle to compare the original (left) with the edited version (right).
struct CompareSlider: View {
    let before: URL
    let after: URL
    @State private var position: CGFloat = 0.5

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LocalImage(url: after, maxPixel: 1600, contentMode: .fit)
                LocalImage(url: before, maxPixel: 1600, contentMode: .fit)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: geo.size.width * position)
                    }
                Rectangle()
                    .fill(.white)
                    .frame(width: 2)
                    .shadow(color: .black.opacity(0.2), radius: 3)
                    .position(x: geo.size.width * position, y: geo.size.height / 2)
                Image(systemName: "chevron.left.chevron.right")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Theme.cocoa)
                    .frame(width: 38, height: 38)
                    .background(.white, in: .circle)
                    .shadow(color: .black.opacity(0.15), radius: 6)
                    .position(x: geo.size.width * position, y: geo.size.height / 2)
                VStack {
                    HStack {
                        tag("Antes")
                        Spacer()
                        tag("Después")
                    }
                    Spacer()
                }
                .padding(12)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                position = min(max(value.location.x / geo.size.width, 0.02), 0.98)
            })
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.ultraThinMaterial, in: .capsule)
    }
}

/// Pick an existing library photo, or import a new one.
struct PhotoChooserSheet: View {
    let title: String
    let onPick: (PhotoAsset) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.storage) private var storage
    @Query(sort: \PhotoAsset.createdAt, order: .reverse) private var assets: [PhotoAsset]
    @State private var pickerItem: PhotosPickerItem?
    @State private var importing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                if assets.isEmpty {
                    ContentUnavailableView("Biblioteca vacía", systemImage: "photo.on.rectangle", description: Text("Importa una foto para empezar."))
                        .padding(.top, 60)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6)], spacing: 6) {
                    ForEach(assets) { asset in
                        Button {
                            onPick(asset)
                            dismiss()
                        } label: {
                            LocalImage(url: asset.displayThumb.map(storage.thumbURL))
                                .aspectRatio(1, contentMode: .fill)
                                .clipShape(.rect(cornerRadius: 12))
                        }
                        .buttonStyle(PressableCardStyle())
                    }
                }
                .padding(12)
            }
            .screenBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        if importing { ProgressView() } else { Label("Importar", systemImage: "plus") }
                    }
                }
            }
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                importing = true
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        let added = await PhotoLibraryService.importPhotos([data], project: nil, storage: storage, context: context)
                        if let first = added.first {
                            onPick(first)
                            dismiss()
                        }
                    }
                    importing = false
                    pickerItem = nil
                }
            }
        }
    }
}

func formattedBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}
