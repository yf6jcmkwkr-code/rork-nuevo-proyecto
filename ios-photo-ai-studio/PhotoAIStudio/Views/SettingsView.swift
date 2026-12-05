import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(AccountService.self) private var accounts
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.storage) private var storage
    @Query private var profiles: [MasterProfile]
    @Query private var assets: [PhotoAsset]

    @State private var privacy = PrivacySettings()
    @State private var usedBytes: Int64 = 0
    @State private var confirmDeletePhotos = false
    @State private var confirmDeleteProfile = false
    @State private var confirmDeleteAccount = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Cuenta") {
                    LabeledContent("Correo", value: accounts.session?.email ?? "-")
                    LabeledContent("Almacenamiento", value: "Solo en este iPhone")
                }

                Section {
                    Toggle("Permitir procesamiento externo", isOn: $privacy.allowExternalProcessing)
                    Toggle("Permitir proveedores de pago", isOn: $privacy.allowPaidProviders)
                        .disabled(!privacy.allowExternalProcessing)
                } header: {
                    Text("Privacidad")
                } footer: {
                    Text("Desactivado por defecto. Aunque lo actives, cada operación externa te pedirá confirmación y mostrará su coste. Tus fotos nunca se usan para entrenar modelos.")
                }

                Section("Almacenamiento") {
                    LabeledContent("Espacio usado", value: formattedBytes(usedBytes))
                    LabeledContent("Fotos", value: "\(assets.count)")
                    LabeledContent("Referencias", value: "\(profiles.first?.references.count ?? 0)")
                    LabeledContent("Copia de seguridad cifrada", value: "Próximamente")
                }

                Section("Motores y funciones") {
                    NavigationLink("Motores de IA") { EngineListView() }
                    NavigationLink("Estado de cada función") { FeatureStatusView() }
                }

                Section("Borrar datos") {
                    Button("Borrar todas las fotos y versiones", role: .destructive) { confirmDeletePhotos = true }
                    Button("Borrar el Perfil Maestro", role: .destructive) { confirmDeleteProfile = true }
                }

                Section {
                    Button("Cerrar sesión") { accounts.signOut() }
                    Button("Eliminar cuenta y todos sus datos", role: .destructive) { confirmDeleteAccount = true }
                }
            }
            .scrollContentBackground(.hidden)
            .screenBackground()
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() }.bold() } }
            .onAppear {
                if let id = accounts.session?.userID { privacy = PrivacySettings.load(for: id) }
                refreshUsage()
            }
            .onChange(of: privacy.allowExternalProcessing) { _, on in
                if !on { privacy.allowPaidProviders = false }
                savePrivacy()
            }
            .onChange(of: privacy.allowPaidProviders) { _, _ in savePrivacy() }
            .confirmationDialog("¿Borrar todas las fotos?", isPresented: $confirmDeletePhotos, titleVisibility: .visible) {
                Button("Borrar \(assets.count) fotos con sus versiones", role: .destructive) {
                    for asset in assets { PhotoLibraryService.deleteAsset(asset, storage: storage, context: context) }
                    refreshUsage()
                }
            }
            .confirmationDialog("¿Borrar el Perfil Maestro?", isPresented: $confirmDeleteProfile, titleVisibility: .visible) {
                Button("Borrar perfil y referencias", role: .destructive) {
                    if let p = profiles.first { IdentityProfileService.deleteProfile(p, storage: storage, context: context) }
                    refreshUsage()
                }
            } message: { Text("Se eliminan las fotos de referencia y el análisis. Las fotos de la biblioteca se conservan.") }
            .confirmationDialog("¿Eliminar la cuenta?", isPresented: $confirmDeleteAccount, titleVisibility: .visible) {
                Button("Eliminar cuenta y datos", role: .destructive) { accounts.deleteAccount() }
            } message: { Text("Se borran la credencial, el perfil, las fotos y los proyectos de este iPhone. No se puede deshacer.") }
        }
    }

    private func savePrivacy() {
        if let id = accounts.session?.userID { privacy.save(for: id) }
    }

    private func refreshUsage() {
        let s = storage
        Task {
            usedBytes = await Task.detached { s.usedBytes() }.value
        }
    }
}

struct EngineListView: View {
    var body: some View {
        List {
            ForEach(EngineRegistry.engines) { engine in
                Section {
                    LabeledContent("Estado", value: engine.availability.label)
                    LabeledContent("Tipo", value: engine.kind)
                    LabeledContent("Licencia", value: engine.license)
                    LabeledContent("Coste", value: engine.cost)
                    LabeledContent("Tamaño", value: engine.size)
                    LabeledContent("Sin conexión", value: engine.offline ? "Sí" : "No")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Datos").font(.subheadline.weight(.semibold))
                        Text(engine.dataHandling).font(.footnote).foregroundStyle(.secondary)
                        Text("Requisitos").font(.subheadline.weight(.semibold)).padding(.top, 4)
                        Text(engine.requirements).font(.footnote).foregroundStyle(.secondary)
                        Text("Capacidades").font(.subheadline.weight(.semibold)).padding(.top, 4)
                        Text(engine.capabilities.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text(engine.name)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .navigationTitle("Motores de IA")
    }
}

struct FeatureStatusView: View {
    var body: some View {
        List {
            Section {
                Label("Perfil Maestro con análisis local", systemImage: "checkmark.circle")
                Label("Cuentas locales con llavero", systemImage: "checkmark.circle")
                Label("Biblioteca, proyectos y versiones", systemImage: "checkmark.circle")
            } header: { Text("Núcleo") } footer: { Text("Implementado; pendiente de probar con tus fotos en un iPhone real.") }
            ForEach(EditModule.allCases) { module in
                Section(module.title) {
                    ForEach(FeatureCatalog.features(for: module)) { f in
                        HStack {
                            Text(f.name).font(.subheadline)
                            Spacer()
                            FeatureStateChip(state: f.state)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .navigationTitle("Estado de funciones")
    }
}
