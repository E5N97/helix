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

    /// The certificates inside a .p12, as DER, and why there are none when there aren't. OpenSSL first, the same
    /// reader Helix signs with (SideStore's .p12s use legacy encryption that Apple's reader on iOS 27 refuses), then
    /// Apple's reader as a fallback.
    static func certificates(inP12 data: Data, password: String) -> (certs: [Data], problem: String?) {
        if let certs = openSSLCertificates(inP12: data, password: password), !certs.isEmpty { return (certs, nil) }
        let apple = appleCertificates(inP12: data, password: password)
        if let problem = apple.problem, openSSLAvailable { return ([], String(localized: "OpenSSL can't open it either; \(problem)")) }
        return apple
    }

    private static var openSSLAvailable: Bool {
        // The same library Helix signs with; LCUtils loads it the same way.
        _ = dlopen("@executable_path/Frameworks/ZSign.dylib", RTLD_GLOBAL)
        return NSClassFromString("ZSigner") != nil
    }

    private static func openSSLCertificates(inP12 data: Data, password: String) -> [Data]? {
        guard openSSLAvailable, let signer = NSClassFromString("ZSigner") as AnyObject? else { return nil }
        let selector = NSSelectorFromString("helixCertificatesInP12:pass:")
        guard signer.responds(to: selector) else { return nil }
        return signer.perform(selector, with: data as NSData, with: password as NSString)?.takeUnretainedValue() as? [Data]
    }

    /// Apple's reader. Uses the identity's certificate when it pairs the key with one, and every certificate in the
    /// file otherwise (some .p12s lack the attribute that pairs them, so no identity comes back).
    private static func appleCertificates(inP12 data: Data, password: String) -> (certs: [Data], problem: String?) {
        var items: CFArray?
        let options = [kSecImportExportPassphrase as String: password] as CFDictionary
        let status = SecPKCS12Import(data as CFData, options, &items)
        guard status == errSecSuccess else { return ([], String(localized: "Apple's reader can't open it (\(status))")) }
        guard let entries = items as? [[String: Any]], !entries.isEmpty else { return ([], String(localized: "Apple's reader found nothing in it")) }
        var found: [Data] = []
        for entry in entries {
            if let ref = entry[kSecImportItemIdentity as String] {
                var cert: SecCertificate?
                // swiftlint:disable:next force_cast
                if SecIdentityCopyCertificate(ref as! SecIdentity, &cert) == errSecSuccess, let cert {
                    found.append(SecCertificateCopyData(cert) as Data)
                }
            }
            if let chain = entry[kSecImportItemCertChain as String] as? [SecCertificate] {
                found += chain.map { SecCertificateCopyData($0) as Data }
            }
        }
        return found.isEmpty ? ([], "no certificate in it that Apple's reader can see") : (found, nil)
    }

    /// The certificate inside a .p12, as DER. Nil if Helix can't read one.
    static func certificate(inP12 data: Data, password: String) -> Data? {
        certificates(inP12: data, password: password).certs.first
    }

    /// Whether a .p12 holds the certificate Helix is signed with, or why Helix can't tell.
    static func check(p12 data: Data, password: String) -> (matches: Bool?, unknownBecause: String?) {
        let signing = signingCertificates
        if signing.isEmpty {
            return (nil, HelixSigning.profile == nil ? String(localized: "Helix has no provisioning profile") : String(localized: "Helix's profile lists no certificates"))
        }
        let (certs, problem) = certificates(inP12: data, password: password)
        if let problem { return (nil, problem) }
        return (certs.contains { signing.contains($0) }, nil)
    }

    /// Whether a .p12 holds the certificate Helix is signed with. Nil when Helix can't tell.
    static func matches(p12 data: Data, password: String) -> Bool? {
        check(p12: data, password: password).matches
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
            return String(localized: "\(store) sent a certificate that isn't the one Helix is signed with, so Helix kept the one it already has. If you have more than one \(store) or Apple ID, open the one that installed Helix.")
        case .stored(matches: false):
            return String(localized: "Imported, but it isn't the certificate Helix is signed with, so apps may not open. Import it from the \(store) that installed Helix (the one that refreshes Helix).")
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
