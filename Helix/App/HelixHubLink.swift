//
//  HelixHubLink.swift
//  Helix
//
//  Helix's side of HelixHub, the app store and signer bundled inside Helix: the top-bar bubble that opens it,
//  and apps HelixHub hands over to be added to the library.
//

import SwiftUI

enum HelixHubLink {
    /// Set by HelixHub ("Add to Helix") just before it switches back to Helix.
    static let pendingInstallKey = "helix.hub.pendingInstall"

    /// HelixHub is in this build of Helix.
    static var isAvailable: Bool { UserDefaults.sideStoreExist() }

    static func open(delegate: LCAppModelDelegate?) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        LCUtils.openSideStore(delegate: delegate)
    }

    /// HelixHub keeps the certificate it signs Helix with in the keychain (as "com.E5N97.helix", which SideStoreSupport
    /// tells it to use). Helix takes it by itself, so there's no import step and no SideStore. Only the certificate
    /// Helix is signed with replaces one Helix already has (HelixCertificateMatch makes sure of that).
    @MainActor static func adoptCertificate() async {
        guard isAvailable, let data = keychainData("signingCertificate"), data != LCUtils.certificateData() else { return }
        let password = keychainData("signingCertificatePassword").flatMap { String(data: $0, encoding: .utf8) } ?? ""
        // A certificate that isn't Helix's own is only worth keeping when Helix has none at all.
        if HelixCertificateMatch.matches(p12: data, password: password) == false, LCUtils.certificateData() != nil { return }
        HelixCertificateMatch.store(data, password: password)
        await HelixHealth.shared.run()
    }

    private static func keychainData(_ account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecAttrService as String: "com.E5N97.helix",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    /// The download link HelixHub left for Helix to install, once.
    static func takePendingInstall() -> String? {
        let defaults = UserDefaults.standard
        guard let link = defaults.string(forKey: pendingInstallKey), !link.isEmpty else { return nil }
        defaults.removeObject(forKey: pendingInstallKey)
        return link
    }
}

/// The bubble in Helix's top bar that opens HelixHub. HelixHub has the matching one that comes back.
struct HelixHubBubble: View {
    let action: () -> Void
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "shippingbox.fill").font(.system(size: 13, weight: .bold))
                // On iPhone the top bar is tight, so the bubble is just the icon there.
                if sizeClass == .regular { Text("Hub").font(.system(size: 14, weight: .bold)) }
            }
            .foregroundStyle(Helix.ink)
            .padding(.horizontal, sizeClass == .regular ? 12 : 0)
            .frame(minWidth: 38, minHeight: 38)
            .helixGlass(Capsule(), tint: Helix.cream, prominent: true) { Capsule().fill(Helix.cream) }
            .shadow(color: Helix.cream.opacity(0.35), radius: 8)
        }
        .buttonStyle(HelixPressStyle())
        .accessibilityLabel("Open HelixHub")
    }
}
