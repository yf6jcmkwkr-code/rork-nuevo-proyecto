import SwiftUI
import SwiftData

struct ContentView: View {
    @Environment(AccountService.self) private var accounts

    var body: some View {
        Group {
            if let session = accounts.session {
                SessionContainerView(session: session)
                    .id(session.userID)
                    .transition(.opacity)
            } else {
                AuthView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: accounts.session)
    }
}

/// Opens the private data store of the signed-in account. Each account has its own folder and database.
struct SessionContainerView: View {
    let session: Session
    @State private var container: ModelContainer?
    @State private var failure: String?

    var body: some View {
        let storage = UserStorage(userID: session.userID)
        Group {
            if let container {
                MainTabView()
                    .modelContainer(container)
            } else if let failure {
                ContentUnavailableView("No se pudo abrir tu estudio", systemImage: "exclamationmark.triangle", description: Text(failure))
            } else {
                ProgressView().tint(Theme.rose)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .screenBackground()
            }
        }
        .environment(\.storage, storage)
        .task {
            storage.prepare()
            do {
                let schema = Schema([Project.self, PhotoAsset.self, PhotoVersion.self, MasterProfile.self, ReferencePhoto.self, ProfileTrait.self])
                let config = ModelConfiguration(schema: schema, url: storage.storeURL, cloudKitDatabase: .none)
                container = try ModelContainer(for: schema, configurations: config)
            } catch {
                Diagnostics.log("store_open_failed")
                failure = "Reinicia la app. Tus fotos siguen guardadas en el iPhone."
            }
        }
    }
}

struct MainTabView: View {
    enum TabID: Hashable { case home, library, assistant, profile }
    @State private var selection: TabID = .home

    var body: some View {
        TabView(selection: $selection) {
            Tab("Inicio", systemImage: "house", value: TabID.home) {
                HomeView(openProfile: { selection = .profile })
            }
            Tab("Biblioteca", systemImage: "photo.on.rectangle", value: TabID.library) {
                LibraryView()
            }
            Tab("Asistente", systemImage: "sparkles", value: TabID.assistant) {
                AssistantView()
            }
            Tab("Perfil", systemImage: "person.crop.circle", value: TabID.profile) {
                ProfileView()
            }
        }
        .tint(Theme.rose)
    }
}
