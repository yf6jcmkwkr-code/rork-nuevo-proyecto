import SwiftUI

struct AuthView: View {
    @Environment(AccountService.self) private var accounts
    @State private var creating = false
    @State private var email = ""
    @State private var password = ""
    @State private var error: String?
    @State private var working = false
    @FocusState private var focus: Field?

    enum Field { case email, password }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    Image("editorialCover")
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(height: 400)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        .overlay(LinearGradient(colors: [.clear, Theme.canvas.opacity(0.4), Theme.canvas], startPoint: .center, endPoint: .bottom))
                    VStack(alignment: .leading, spacing: 6) {
                        Text("PHOTO AI")
                            .font(.system(size: 15, weight: .semibold))
                            .tracking(6)
                            .foregroundStyle(Theme.cocoa)
                        Text("Studio")
                            .font(.system(size: 52, weight: .regular, design: .serif))
                            .italic()
                            .foregroundStyle(Theme.ink)
                        Text("Tu estudio fotográfico personal. Tus fotos se quedan en tu iPhone.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.cocoa)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
                }
                .overlay(alignment: .topTrailing) {
                    Text("Imagen editorial ilustrativa")
                        .font(.caption2)
                        .foregroundStyle(Theme.cocoa)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: .capsule)
                        .padding(.top, 60).padding(.trailing, 16)
                }

                VStack(spacing: 16) {
                    Picker("", selection: $creating.animation(.snappy)) {
                        Text("Iniciar sesión").tag(false)
                        Text("Crear cuenta").tag(true)
                    }
                    .pickerStyle(.segmented)

                    VStack(spacing: 0) {
                        TextField("Correo electrónico", text: $email)
                            .textContentType(.emailAddress)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .email)
                            .submitLabel(.next)
                            .onSubmit { focus = .password }
                            .padding(16)
                        Divider().overlay(Theme.blush.opacity(0.3))
                        SecureField(creating ? "Contraseña (mín. 8 caracteres)" : "Contraseña", text: $password)
                            .textContentType(creating ? .newPassword : .password)
                            .focused($focus, equals: .password)
                            .submitLabel(.go)
                            .onSubmit(submit)
                            .padding(16)
                    }
                    .card(radius: 18)

                    if let error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(Theme.rose)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .transition(.opacity)
                    }

                    Button(action: submit) {
                        if working { ProgressView().tint(.white) } else { Text(creating ? "Crear mi estudio" : "Entrar") }
                    }
                    .buttonStyle(PrimaryButtonStyle(enabled: canSubmit))
                    .disabled(!canSubmit || working)
                    .sensoryFeedback(.success, trigger: accounts.session)

                    Label("La contraseña se protege con el llavero de iOS y nunca se guarda en texto. Cada cuenta tiene su espacio privado en este iPhone.", systemImage: "lock.shield")
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 40)
            }
        }
        .ignoresSafeArea(edges: .top)
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
    }

    private var canSubmit: Bool { email.contains("@") && password.count >= (creating ? 8 : 1) }

    private func submit() {
        guard canSubmit else { return }
        working = true
        error = nil
        let e = email, p = password, isNew = creating
        Task {
            // PBKDF2 is deliberately slow; give the spinner a frame first.
            try? await Task.sleep(for: .milliseconds(50))
            do {
                if isNew { try accounts.register(email: e, password: p) } else { try accounts.signIn(email: e, password: p) }
            } catch {
                withAnimation { self.error = error.localizedDescription }
            }
            working = false
        }
    }
}
