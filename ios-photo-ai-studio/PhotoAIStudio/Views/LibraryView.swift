import SwiftUI
import SwiftData
import PhotosUI

struct LibraryView: View {
    enum Filter: String, CaseIterable { case all = "Fotos", favorites = "Favoritas", projects = "Proyectos" }

    @Environment(\.modelContext) private var context
    @Environment(\.storage) private var storage
    @Query(sort: \PhotoAsset.createdAt, order: .reverse) private var assets: [PhotoAsset]
    @Query(sort: \Project.createdAt, order: .reverse) private var projects: [Project]

    @State private var filter: Filter = .all
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var newProjectName = ""
    @State private var askingProjectName = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("Filtro", selection: $filter.animation(.snappy)) {
                        ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    switch filter {
                    case .all: grid(assets, empty: "Importa tus primeras fotos. Los originales quedan protegidos y nunca se modifican.")
                    case .favorites: grid(assets.filter(\.isFavorite), empty: "Marca fotos con el corazón para verlas aquí.")
                    case .projects: projectList
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .screenBackground()
            .navigationTitle("Biblioteca")
            .navigationDestination(for: PhotoAsset.self) { PhotoDetailView(asset: $0) }
            .navigationDestination(for: Project.self) { ProjectDetailView(project: $0) }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if filter == .projects {
                        Button { askingProjectName = true } label: { Label("Nuevo proyecto", systemImage: "folder.badge.plus") }
                    } else {
                        PhotosPicker(selection: $pickerItems, maxSelectionCount: 30, matching: .images) {
                            if importing { ProgressView() } else { Label("Importar", systemImage: "plus") }
                        }
                    }
                }
            }
            .alert("Nuevo proyecto", isPresented: $askingProjectName) {
                TextField("Nombre", text: $newProjectName)
                Button("Crear") {
                    let name = newProjectName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { context.insert(Project(name: name)); try? context.save() }
                    newProjectName = ""
                }
                Button("Cancelar", role: .cancel) { newProjectName = "" }
            }
            .onChange(of: pickerItems) { _, items in
                guard !items.isEmpty else { return }
                importing = true
                Task {
                    var datas: [Data] = []
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self) { datas.append(data) }
                    }
                    _ = await PhotoLibraryService.importPhotos(datas, project: nil, storage: storage, context: context)
                    importing = false
                    pickerItems = []
                }
            }
        }
    }

    @ViewBuilder
    private func grid(_ items: [PhotoAsset], empty: String) -> some View {
        if items.isEmpty {
            ContentUnavailableView("Nada por aquí", systemImage: "photo.on.rectangle.angled", description: Text(empty))
                .padding(.top, 60)
        } else {
            PhotoGrid(items: items)
        }
    }

    @ViewBuilder
    private var projectList: some View {
        if projects.isEmpty {
            ContentUnavailableView("Sin proyectos", systemImage: "folder", description: Text("Agrupa fotos y sus versiones en proyectos."))
                .padding(.top, 60)
        } else {
            VStack(spacing: 10) {
                ForEach(projects) { project in
                    NavigationLink(value: project) {
                        HStack(spacing: 14) {
                            LocalImage(url: project.photos.first?.displayThumb.map(storage.thumbURL), maxPixel: 200)
                                .frame(width: 58, height: 58)
                                .clipShape(.rect(cornerRadius: 14))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(project.name).font(.headline).foregroundStyle(Theme.ink)
                                Text("\(project.photos.count) fotos").font(.subheadline).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                        }
                        .padding(12)
                        .card(radius: 20)
                    }
                    .buttonStyle(PressableCardStyle())
                    .contextMenu {
                        Button("Eliminar proyecto (las fotos se conservan)", role: .destructive) {
                            context.delete(project)
                            try? context.save()
                        }
                    }
                }
            }
        }
    }
}

struct PhotoGrid: View {
    let items: [PhotoAsset]
    @Environment(\.storage) private var storage

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 6)], spacing: 6) {
            ForEach(items) { asset in
                NavigationLink(value: asset) {
                    LocalImage(url: asset.displayThumb.map(storage.thumbURL))
                        .aspectRatio(0.8, contentMode: .fill)
                        .clipShape(.rect(cornerRadius: 14))
                        .overlay(alignment: .topTrailing) {
                            if asset.isFavorite {
                                Image(systemName: "heart.fill")
                                    .font(.caption)
                                    .foregroundStyle(.white)
                                    .shadow(radius: 2)
                                    .padding(8)
                            }
                        }
                        .overlay(alignment: .bottomLeading) {
                            if !asset.versions.isEmpty {
                                Text("\(asset.versions.count) v")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(Theme.ink)
                                    .padding(.horizontal, 6).padding(.vertical, 3)
                                    .background(.ultraThinMaterial, in: .capsule)
                                    .padding(6)
                            }
                        }
                }
                .buttonStyle(PressableCardStyle())
            }
        }
    }
}

struct ProjectDetailView: View {
    @Bindable var project: Project
    @Environment(\.modelContext) private var context
    @Environment(\.storage) private var storage
    @State private var pickerItems: [PhotosPickerItem] = []

    var body: some View {
        ScrollView {
            if project.photos.isEmpty {
                ContentUnavailableView("Proyecto vacío", systemImage: "folder", description: Text("Añade fotos a este proyecto."))
                    .padding(.top, 60)
            } else {
                PhotoGrid(items: project.photos.sorted { $0.createdAt > $1.createdAt })
                    .padding(16)
            }
        }
        .screenBackground()
        .navigationTitle(project.name)
        .toolbar {
            PhotosPicker(selection: $pickerItems, maxSelectionCount: 30, matching: .images) {
                Label("Añadir", systemImage: "plus")
            }
        }
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                var datas: [Data] = []
                for item in items { if let d = try? await item.loadTransferable(type: Data.self) { datas.append(d) } }
                _ = await PhotoLibraryService.importPhotos(datas, project: project, storage: storage, context: context)
                pickerItems = []
            }
        }
    }
}
