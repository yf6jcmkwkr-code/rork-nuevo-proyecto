import SwiftUI
import SwiftData

struct AssistantMessage: Identifiable {
    enum Role { case user, assistant }
    let id = UUID()
    let role: Role
    let text: String
    var plan: InterpretedPlan?
    var executed = false
}

struct AssistantView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.storage) private var storage
    @Query private var profiles: [MasterProfile]

    @State private var photo: PhotoAsset?
    @State private var choosing = false
    @State private var input = ""
    @State private var messages: [AssistantMessage] = []
    @State private var running: UUID?
    @State private var doneTick = 0
    @FocusState private var focused: Bool

    private let suggestions = [
        "Aclara ligeramente y dale un acabado editorial",
        "Más nitidez y menos ruido",
        "Un poco más cálida y con más contraste",
        "Ilumina mis ojos y aclara un poco el cabello",
        "Suaviza la piel, atenúa las ojeras y desenfoca el fondo"
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            photoCard
                            if messages.isEmpty { intro }
                            ForEach(messages) { message in
                                bubble(message).id(message.id)
                            }
                        }
                        .padding(16)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: messages.count) { _, _ in
                        if let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                }
                composer
            }
            .screenBackground()
            .navigationTitle("Asistente")
            .navigationDestination(for: PhotoAsset.self) { PhotoDetailView(asset: $0) }
            .sheet(isPresented: $choosing) {
                PhotoChooserSheet(title: "Foto para editar") { photo = $0 }
            }
            .sensoryFeedback(.success, trigger: doneTick)
        }
    }

    private var photoCard: some View {
        Button { choosing = true } label: {
            HStack(spacing: 14) {
                if let photo {
                    LocalImage(url: photo.displayThumb.map(storage.thumbURL), maxPixel: 240)
                        .frame(width: 64, height: 78)
                        .clipShape(.rect(cornerRadius: 14))
                } else {
                    IconTile(systemName: "photo.badge.plus", size: 64)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(photo == nil ? "Elige una foto" : "Foto seleccionada")
                        .font(.headline).foregroundStyle(Theme.ink)
                    Text(photo == nil ? "El asistente edita una foto de tu biblioteca" : "Toca para cambiarla")
                        .font(.subheadline).foregroundStyle(Theme.cocoa)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
            }
            .padding(12)
            .card(radius: 22)
        }
        .buttonStyle(PressableCardStyle())
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Dime qué quieres cambiar")
                .font(.title3.weight(.bold))
                .foregroundStyle(Theme.ink)
            Text("Entiendo luz, color, nitidez, ruido, recorte y acabado editorial, y también retoques por zonas: piel, ojeras, ojos, cejas, labios, color del cabello, ropa y fondo. Cada zona se detecta en tu iPhone y solo se toca esa zona. Cambiar peinados, prendas, expresiones o el cuerpo necesita un modelo generativo: te lo diré en lugar de simularlo.")
                .font(.subheadline)
                .foregroundStyle(Theme.cocoa)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(suggestions, id: \.self) { s in
                    Button { input = s; send() } label: {
                        Text(s)
                            .font(.subheadline)
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .background(Theme.surface, in: .capsule)
                    }
                    .buttonStyle(PressableCardStyle())
                }
            }
        }
        .padding(.top, 6)
    }

    @ViewBuilder
    private func bubble(_ message: AssistantMessage) -> some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 50)
                Text(message.text)
                    .font(.body)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Theme.rose, in: .rect(cornerRadius: 18))
            }
        case .assistant:
            VStack(alignment: .leading, spacing: 10) {
                Text(message.text)
                    .font(.body)
                    .foregroundStyle(Theme.ink)
                if let plan = message.plan {
                    if !plan.applied.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(plan.applied, id: \.self) { item in
                                Label(item, systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(Theme.observedFG)
                            }
                        }
                    }
                    if !plan.pending.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(plan.pending, id: \.self) { item in
                                Label(item, systemImage: "clock").font(.footnote).foregroundStyle(Theme.estimatedFG)
                            }
                        }
                    }
                    if !plan.applied.isEmpty {
                        Label(plan.adjustments.hasZoneEdits ? "Motor: Vision + Core Image · Máscaras por zona · Local · Sin coste" : "Motor: iOS nativo · Local · Sin coste · Sin conexión", systemImage: "iphone")
                            .font(.caption).foregroundStyle(Theme.muted)
                        if message.executed {
                            if let photo {
                                NavigationLink(value: photo) {
                                    Label("Ver la nueva versión", systemImage: "photo")
                                }
                                .buttonStyle(SoftButtonStyle())
                            }
                        } else {
                            Button { execute(message) } label: {
                                if running == message.id { ProgressView().tint(.white) } else { Text("Ejecutar en el iPhone") }
                            }
                            .buttonStyle(PrimaryButtonStyle(enabled: photo != nil))
                            .disabled(photo == nil || running != nil)
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(radius: 20)
        }
    }

    private var composer: some View {
        HStack(spacing: 10) {
            TextField("Escribe tu instrucción…", text: $input, axis: .vertical)
                .lineLimit(1...4)
                .focused($focused)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(.white, in: .rect(cornerRadius: 22))
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(input.trimmingCharacters(in: .whitespaces).isEmpty ? Theme.blush.opacity(0.5) : Theme.rose, in: .circle)
            }
            .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.canvas.opacity(0.95))
    }

    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        input = ""
        messages.append(AssistantMessage(role: .user, text: text))
        let plan = InstructionInterpreter.interpret(text)
        let reply: String
        if !plan.understoodAnything {
            reply = "No he reconocido ninguna operación. Prueba con luz, color, contraste, nitidez, ruido, recorte o acabado editorial."
        } else if plan.applied.isEmpty {
            reply = "Lo que pides necesita un modelo generativo que aún no está integrado. No toco la foto."
        } else if photo == nil {
            reply = "Esto es lo que haría. Elige una foto arriba y confirma. El original no se modifica: se crea una nueva versión."
        } else {
            reply = "Esto es lo que haría. Confirma para crear una nueva versión; el original queda intacto."
        }
        withAnimation(.snappy) {
            messages.append(AssistantMessage(role: .assistant, text: reply, plan: plan.understoodAnything ? plan : nil))
        }
    }

    private func execute(_ message: AssistantMessage) {
        guard let photo, let plan = message.plan else { return }
        running = message.id
        let profile = profiles.first
        let instruction = messages.last(where: { $0.role == .user })?.text ?? ""
        let request = OperationRequest(
            sourceURL: PhotoLibraryService.workingSource(for: photo, storage: storage),
            projectID: photo.project?.id, profileID: profile?.id, profileVersion: profile?.version,
            module: .assistant, instruction: instruction, zone: nil, engineID: EngineRegistry.localID,
            maxPixel: nil, externalAuthorized: false, adjustments: plan.adjustments
        )
        Task {
            let result = await OperationRunner.execute(request)
            var ok = false
            if result.status == .completed {
                ok = await PhotoLibraryService.saveVersion(result: result, request: request, summary: plan.adjustments.summary, asset: photo, storage: storage, context: context) != nil
            }
            if let i = messages.firstIndex(where: { $0.id == message.id }) {
                messages[i].executed = ok
            }
            let zoneNote = result.warnings.filter { $0.contains("no detectada") || $0.contains("No se ha") }.joined(separator: " ")
            let doneText = "Listo. Nueva versión guardada en \(result.durationMs) ms. Zonas: \(result.modifiedZones.joined(separator: ", "))." + (zoneNote.isEmpty ? "" : " " + zoneNote)
            messages.append(AssistantMessage(role: .assistant, text: ok ? doneText : (result.errorMessage ?? "No se pudo procesar la foto.")))
            if ok { doneTick += 1 }
            running = nil
        }
    }
}
