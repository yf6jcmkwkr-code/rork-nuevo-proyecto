import SwiftUI
import SwiftData
import PhotosUI

struct ProfileView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.storage) private var storage
    @Query private var profiles: [MasterProfile]

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var adding = false
    @State private var analyzing = false
    @State private var progress = 0.0
    @State private var editingTrait: ProfileTrait?
    @State private var showSettings = false
    @State private var confirmedTick = 0

    var body: some View {
        NavigationStack {
            Group {
                if let profile = profiles.first {
                    content(profile)
                } else {
                    ProgressView().onAppear { _ = IdentityProfileService.profile(in: context) }
                }
            }
            .screenBackground()
            .navigationTitle("Perfil Maestro")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showSettings = true } label: { Label("Ajustes", systemImage: "gearshape") }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(item: $editingTrait) { trait in
                TraitEditSheet(trait: trait).presentationDetents([.medium, .large])
            }
            .sensoryFeedback(.success, trigger: confirmedTick)
        }
    }

    private func content(_ profile: MasterProfile) -> some View {
        let refs = profile.sortedReferences
        let pendingCount = refs.filter(IdentityProfileService.needsAnalysis).count
        let pending = pendingCount > 0
        let completeness = IdentityProfileService.completeness(profile)

        return ScrollView {
            VStack(spacing: 18) {
                statusHeader(profile, completeness: completeness)

                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Referencias (\(refs.count))")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Theme.ink)
                        Spacer()
                        PhotosPicker(selection: $pickerItems, maxSelectionCount: 20, matching: .images) {
                            if adding { ProgressView() } else { Label("Añadir fotos", systemImage: "plus") }
                        }
                        .buttonStyle(SoftButtonStyle())
                    }
                    if refs.isEmpty {
                        Text("Añade de 6 a 12 fotos tuyas: de frente, de tres cuartos, de perfil, cerca y de cuerpo entero, con luces distintas. Se guardan solo en este iPhone.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.cocoa)
                            .padding(.vertical, 8)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                            ForEach(refs) { ref in
                                LocalImage(url: ref.thumbFile.map(storage.thumbURL), maxPixel: 300)
                                    .aspectRatio(0.9, contentMode: .fill)
                                    .clipShape(.rect(cornerRadius: 14))
                                    .overlay(alignment: .bottomLeading) { refBadge(ref) }
                                    .contextMenu {
                                        Button("Quitar referencia", systemImage: "trash", role: .destructive) {
                                            withAnimation {
                                                IdentityProfileService.removeReference(ref, profile: profile, storage: storage, context: context)
                                            }
                                        }
                                    }
                            }
                        }
                    }
                }
                .padding(16)
                .background(Theme.surface, in: .rect(cornerRadius: 26))

                if !refs.isEmpty {
                    Button {
                        analyze(profile, force: !pending)
                    } label: {
                        if analyzing {
                            HStack(spacing: 10) {
                                ProgressView().tint(.white)
                                Text("Analizando en el iPhone… \(Int(progress * 100))%")
                            }
                        } else {
                            Label(pending ? "Analizar \(pendingCount) referencias" : "Volver a calcular el análisis", systemImage: "faceid")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle(enabled: !analyzing))
                    .disabled(analyzing)
                }

                ForEach(TraitCategory.allCases, id: \.self) { category in
                    let traits = profile.sortedTraits.filter { $0.category == category }
                    if !traits.isEmpty { traitSection(category, traits) }
                }

                if !profile.traits.isEmpty {
                    Button {
                        IdentityProfileService.confirm(profile: profile, context: context)
                        confirmedTick += 1
                    } label: {
                        Label(profile.confirmedAt == nil ? "Confirmar análisis" : "Análisis confirmado", systemImage: profile.confirmedAt == nil ? "checkmark.seal" : "checkmark.seal.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle(enabled: profile.confirmedAt == nil))
                    .disabled(profile.confirmedAt != nil)

                    Text("Toca cualquier rasgo para corregirlo. Las mediciones se hacen con Apple Vision en el iPhone; las fotos no salen del dispositivo.")
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(16)
            .padding(.bottom, 20)
        }
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            adding = true
            Task {
                var datas: [Data] = []
                for item in items { if let d = try? await item.loadTransferable(type: Data.self) { datas.append(d) } }
                _ = await IdentityProfileService.addReferences(datas, to: profile, storage: storage, context: context)
                adding = false
                pickerItems = []
                analyze(profile)
            }
        }
    }

    private func statusHeader(_ profile: MasterProfile, completeness: Double) -> some View {
        HStack(spacing: 16) {
            ZStack {
                Circle().stroke(Theme.surface, lineWidth: 8)
                Circle()
                    .trim(from: 0, to: completeness)
                    .stroke(Theme.blush, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.6), value: completeness)
                Text("\(Int(completeness * 100))%")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(Theme.ink)
            }
            .frame(width: 70, height: 70)
            VStack(alignment: .leading, spacing: 4) {
                Text("Versión \(profile.version)")
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                Text(profile.confirmedAt != nil ? "Confirmado por ti" : profile.traits.isEmpty ? "Sin analizar todavía" : "Pendiente de tu revisión")
                    .font(.subheadline)
                    .foregroundStyle(Theme.cocoa)
                Text("Un solo perfil, usado por todos los módulos")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
            Spacer()
        }
        .padding(16)
        .card(radius: 24)
    }

    @ViewBuilder
    private func refBadge(_ ref: ReferencePhoto) -> some View {
        if let m = ref.measurements {
            Text(m.angle?.label ?? (m.bodyDetected ? "Cuerpo" : "Sin rostro"))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(.ultraThinMaterial, in: .capsule)
                .padding(5)
        } else if !ref.analyzed {
            Image(systemName: "clock")
                .font(.caption2)
                .foregroundStyle(Theme.ink)
                .padding(5)
                .background(.ultraThinMaterial, in: .circle)
                .padding(5)
        }
    }

    private func traitSection(_ category: TraitCategory, _ traits: [ProfileTrait]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                IconTile(systemName: category.icon, size: 36)
                Text(category.label)
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
            }
            .padding(16)
            ForEach(traits) { trait in
                Button { editingTrait = trait } label: {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(trait.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.ink)
                            Text(trait.displayValue)
                                .font(.subheadline)
                                .foregroundStyle(Theme.cocoa)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 4) {
                            StatusChip(status: trait.status)
                            if trait.userValue != nil {
                                Text("Corregido por ti").font(.caption2).foregroundStyle(Theme.rose)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if trait.id != traits.last?.id {
                    Divider().overlay(Theme.blush.opacity(0.2)).padding(.leading, 16)
                }
            }
        }
        .padding(.bottom, 6)
        .card(radius: 24)
    }

    private func analyze(_ profile: MasterProfile, force: Bool = false) {
        guard !analyzing else { return }
        analyzing = true
        progress = 0
        Task {
            await IdentityProfileService.analyze(profile: profile, force: force, storage: storage, context: context) { value in
                Task { @MainActor in progress = value }
            }
            analyzing = false
        }
    }
}

struct TraitEditSheet: View {
    @Bindable var trait: ProfileTrait
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Análisis")
                        Spacer()
                        StatusChip(status: trait.status)
                    }
                    Text(trait.value).foregroundStyle(Theme.cocoa)
                    if !trait.detail.isEmpty {
                        Text(trait.detail).font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                Section("Tu corrección") {
                    TextField("Describe este rasgo con tus palabras", text: $text, axis: .vertical)
                        .lineLimit(2...5)
                    if trait.userValue != nil {
                        Button("Volver al valor analizado", role: .destructive) {
                            trait.userValue = nil
                            text = ""
                            bumpProfile()
                            dismiss()
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .screenBackground()
            .navigationTitle(trait.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        trait.userValue = value.isEmpty ? nil : value
                        if trait.key == "distinctive" { trait.profile?.distinctiveNotes = value }
                        bumpProfile()
                        dismiss()
                    }
                    .bold()
                }
            }
            .onAppear { text = trait.userValue ?? "" }
        }
    }

    private func bumpProfile() {
        if let profile = trait.profile {
            profile.version += 1
            profile.updatedAt = .now
            profile.confirmedAt = nil
        }
        try? context.save()
    }
}
