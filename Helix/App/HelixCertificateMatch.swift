//
//  HelixCertificateMatch.swift
//  Helix
//
//  Makes sure the certificate Helix keeps is the one the SideStore that installed Helix signs with.
//
//  SideStore signs Helix with its current certificate, and the provisioning profile it puts inside Helix lists
//  that certificate. Helix's imported copy is separate and never updates by itself, so when SideStore makes a new
//  certificate (a re-login, a reinstall, another tool using the same Apple ID), Apple revokes the old one, SideStore
//  re-signs Helix with the new one, and the imported copy goes stale. Comparing the two catches that without asking
//  Apple, and tells a stale import apart from one that came from another SideStore or Apple ID.
//

import CryptoKit
import Foundation
import Security

enum HelixCertificateMatch {
    /// The certificates in Helix's own provisioning profile: the ones SideStore signed Helix with.
    /// Empty when Helix wasn't installed with a profile (TrollStore, the simulator, a developer build).
    static var signingCertificates: [Data] {
        (HelixSigning.profile?["DeveloperCertificates"] as? [Data]) ?? []
    }

    /// The certificate inside a .p12, as DER. Nil if the password doesn't open it here.
    static func certificate(inP12 data: Data, password: String) -> Data? {
        var items: CFArray?
        let options = [kSecImportExportPassphrase as String: password] as CFDictionary
        guard SecPKCS12Import(data as CFData, options, &items) == errSecSuccess,
              let first = (items as? [[String: Any]])?.first,
              let identityRef = first[kSecImportItemIdentity as String] else { return nil }
        // swiftlint:disable:next force_cast
        let identity = identityRef as! SecIdentity
        var cert: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &cert) == errSecSuccess, let cert else { return nil }
        return SecCertificateCopyData(cert) as Data
    }

    /// Whether a .p12 holds the certificate Helix is signed with. Nil when Helix can't tell: no profile in
    /// Helix, or the .p12 doesn't open with Apple's reader.
    static func matches(p12 data: Data, password: String) -> Bool? {
        let signing = signingCertificates
        guard !signing.isEmpty, let cert = certificate(inP12: data, password: password) else { return nil }
        return signing.contains(cert)
    }

    /// The same, for the certificate Helix has imported. Nil if none is imported or Helix can't tell.
    static var importedMatches: Bool? {
        guard let data = LCUtils.certificateData() else { return nil }
        return matches(p12: data, password: LCSharedUtils.certificatePassword() ?? "")
    }

    // MARK: Importing

    enum ImportResult {
        /// Stored. `matches` is nil when Helix couldn't compare it.
        case stored(matches: Bool?)
        /// Not stored: Helix already has the right certificate and this one isn't it.
        case keptCurrent
    }

    /// Stores a certificate SideStore (or a file) handed over, unless it would replace the right one with a wrong one.
    @discardableResult
    static func store(_ data: Data, password: String) -> ImportResult {
        let incoming = matches(p12: data, password: password)
        if incoming == false, importedMatches == true { return .keptCurrent }
        LCUtils.appGroupUserDefault.set(data, forKey: "LCCertificateData")
        LCUtils.appGroupUserDefault.set(password, forKey: "LCCertificatePassword")
        LCUtils.appGroupUserDefault.set(NSDate.now, forKey: "LCCertificateUpdateDate")
        return .stored(matches: incoming)
    }

    /// What to tell the user after an import that wasn't the certificate Helix is signed with.
    static func message(for result: ImportResult) -> String? {
        let store = LCUtils.store() == .AltStore ? "AltStore" : "SideStore"
        switch result {
        case .keptCurrent:
            return "\(store) sent a certificate that isn't the one Helix is signed with, so Helix kept the one it already has. If you have more than one \(store) or Apple ID, open the one that installed Helix."
        case .stored(matches: false):
            return "Imported, but it isn't the certificate Helix is signed with, so apps may not open. Import it from the \(store) that installed Helix (the one that refreshes Helix)."
        case .stored:
            return nil
        }
    }

    // MARK: Keeping it current

    private static let askedKey = "helix.certificate.askedForSigning"

    /// When the imported certificate is stale (SideStore has since re-signed Helix with a newer one), asks SideStore
    /// for the current one. Once per signing certificate, so a SideStore that keeps sending the wrong one can't loop.
    @MainActor static func refreshIfStale() async {
        guard importedMatches == false, let signing = signingCertificates.first else { return }
        let fingerprint = SHA256.hash(data: signing).map { String(format: "%02x", $0) }.joined()
        guard UserDefaults.standard.string(forKey: askedKey) != fingerprint else { return }
        UserDefaults.standard.set(fingerprint, forKey: askedKey)
        _ = await HelixCertificateImport.requestFromStore()
    }
}
