//
//  HelixHubSignInView.swift
//  HelixHub
//
//  The sign-in sheet: email, password, one button. Two-factor codes come next as a standard iOS prompt.
//

import SwiftUI

struct HelixHubSignInView: View {
    @ObservedObject var form: HelixHubSignInForm
    @FocusState private var field: Field?

    enum Field { case appleID, password }

    var body: some View {
        ZStack {
            HelixHubStainedBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text("HELIXHUB").font(.system(size: 13, weight: .heavy)).tracking(3).foregroundStyle(HH.accent)
                        Spacer()
                        SwiftUI.Button(String(localized: "Cancel")) { form.cancel() }
                            .buttonStyle(HelixHubPressStyle())
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                            .disabled(form.isWorking)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Sign in").font(.system(size: 32, weight: .heavy)).foregroundStyle(.white)
                        Text("Use your Apple Account. It signs Helix so it keeps opening, and goes only to Apple.")
                            .font(.system(size: 15)).foregroundStyle(.white.opacity(0.7))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(spacing: 12) {
                        input(String(localized: "Email"), text: $form.appleID, secure: false)
                            .textContentType(.username)
                            .keyboardType(.emailAddress)
                            .focused($field, equals: .appleID)
                            .helixHubFocusable("helixhub.signin.email", cornerRadius: 18) { field = .appleID }
                            .submitLabel(.next)
                            .onSubmit { field = .password }
                        input(String(localized: "Password"), text: $form.password, secure: true)
                            .textContentType(.password)
                            .focused($field, equals: .password)
                            .helixHubFocusable("helixhub.signin.password", cornerRadius: 18) { field = .password }
                            .submitLabel(.go)
                            .onSubmit { form.submit() }
                    }
                    .disabled(form.isWorking)

                    if let error = form.errorText {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(HH.warning)
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(.opacity)
                    }

                    HelixHubPrimaryButton(title: form.status ?? String(localized: "Sign in"), icon: "arrow.right.circle.fill",
                                          isWorking: form.isWorking) { form.submit() }
                        .disabled(!form.canSubmit)
                        .opacity(form.canSubmit || form.isWorking ? 1 : 0.5)

                    Label("Apple may ask for a code it sends to your other devices.", systemImage: "lock.shield")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.5))
                }
                .padding(24)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .animation(.easeInOut(duration: 0.2), value: form.errorText)
            }
        }
        .environment(\.helixHubGlass, HelixHubAppearance.shared.liquidGlass)
        .preferredColorScheme(.dark)
        .tint(HH.accent)
        .onAppear { field = form.appleID.isEmpty ? .appleID : .password }
        .helixHubFocusLayer("signin") { if !form.isWorking { form.cancel() } }
    }

    @ViewBuilder
    private func input(_ placeholder: String, text: Binding<String>, secure: Bool) -> some View {
        Group {
            if secure {
                SecureField(placeholder, text: text)
            } else {
                TextField(placeholder, text: text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        }
        .font(.system(size: 17))
        .foregroundStyle(.white)
        .padding(.horizontal, 16).frame(height: 54)
        .helixHubGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
