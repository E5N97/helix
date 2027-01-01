//
//  HelixHubDeviceKeychain.swift
//  HelixHub
//
//  SideStore keeps the sign-in identity (the anisette device identifier and its provisioning, adi.pb) in keychain
//  items that iCloud syncs. Two devices on one iCloud account then share one identity, while HelixHub's notes about
//  it (Apple accepted it, it has a serial number) stay on each device. So each device took the other's identity for
//  one it couldn't use and replaced it, breaking the other's sign-in (29 December 2026: an iPhone's freshly accepted
//  identity was replaced by its iPad's within minutes). HelixHub keeps the identity in keychain items that never
//  leave the device instead, so each device is its own Mac to Apple.
//
//  Apple's sign-in token (adsid and Xcode token) belongs to the identity it was made with, so it stays on the device
//  too: while it was synced, an iPhone signing in handed its token to the iPad, whose own identity Apple then told
//  "Your session has expired" (1 January 2027).
//
//  AnisetteConfigManager.anisetteIdentifier and anisetteAdiBlob, and AuthManager.adsid and xcodeToken, read and
//  write here (hooks, see HELIXHUB.md). Apple ID, password and certificate stay in SideStore's synced items: they're
//  the same on every device.
//

import Foundation
import Security

enum HelixHubDeviceKeychain {
    private static let service = "helixhub.device"
    private enum Item {
        static let identifier = "identifier"
        static let adiPb = "adiPb"
        static let adsid = "adsid"
        static let xcodeToken = "xcodeToken"
        static let tokenTaken = "tokenTaken"
        static let check = "check"
    }

    static var identifier: String? {
        get {
            guard usable else { return Keychain.shared.identifier }
            takeOverSyncedIdentityIfNeeded()
            return read(Item.identifier)
        }
        set {
            guard usable else { Keychain.shared.identifier = newValue; return }
            write(newValue, Item.identifier)
        }
    }

    static var adiPb: String? {
        get {
            guard usable else { return Keychain.shared.adiPb }
            takeOverSyncedIdentityIfNeeded()
            return read(Item.adiPb)
        }
        set {
            guard usable else { Keychain.shared.adiPb = newValue; return }
            write(newValue, Item.adiPb)
        }
    }

    static var adsid: String? {
        get {
            guard usable else { return Keychain.shared.appleIDAdsid }
            takeOverSyncedTokenIfNeeded()
            return read(Item.adsid)
        }
        set {
            guard usable else { Keychain.shared.appleIDAdsid = newValue; return }
            write(newValue, Item.adsid)
        }
    }

    static var xcodeToken: String? {
        get {
            guard usable else { return Keychain.shared.appleIDXcodeToken }
            takeOverSyncedTokenIfNeeded()
            return read(Item.xcodeToken)
        }
        set {
            guard usable else { Keychain.shared.appleIDXcodeToken = newValue; return }
            write(newValue, Item.xcodeToken)
        }
    }

    /// Sign-out: this device's token goes with SideStore's synced one.
    static func clearToken() {
        guard usable else { return }
        write(nil, Item.adsid)
        write(nil, Item.xcodeToken)
    }

    /// False if items can't be kept on this device (then SideStore's synced items are used, as before), so a keychain
    /// that won't store them never makes HelixHub start a new identity on every request.
    private static let usable: Bool = {
        write("1", Item.check)
        let works = read(Item.check) == "1"
        if !works { HelixHubLog.note("Can't keep the sign-in identity on this device only: using the shared keychain") }
        return works
    }()

    nonisolated(unsafe) private static var tookOver = false

    /// Once, while this device has no identity of its own: takes the synced identity if it is this device's (Apple
    /// accepted it here, or HelixHub made it here), with its provisioning. If another device replaced it, takes this
    /// device's own accepted identity back, to be provisioned again. Otherwise starts with none, and HelixHub makes
    /// a new one (with the serial number).
    private static func takeOverSyncedIdentityIfNeeded() {
        guard !tookOver else { return }
        tookOver = true
        guard read(Item.identifier) == nil else { return }
        if let synced = Keychain.shared.identifier, !synced.isEmpty, HelixHubAnisette.isOwnIdentity(synced) {
            write(synced, Item.identifier)
            write(Keychain.shared.adiPb, Item.adiPb)
            HelixHubLog.note("Keeping the sign-in identity on this device only, so other devices on the iCloud account can't replace it")
        } else if let own = HelixHubAnisette.ownTrustedIdentity {
            write(own, Item.identifier)
            HelixHubLog.note("Another device on the iCloud account had replaced this device's sign-in identity: taking it back, on this device only")
        }
    }

    nonisolated(unsafe) private static var tokenChecked = false

    /// Once per device (the first run of this version): starts from the synced token. It may be the other device's,
    /// made with that device's identity; if so Apple says the session has expired and HelixHub signs in again on its
    /// own (HelixHubFailure.sessionExpired), which leaves this device with a token of its own.
    private static func takeOverSyncedTokenIfNeeded() {
        guard !tokenChecked else { return }
        tokenChecked = true
        guard read(Item.tokenTaken) == nil else { return }
        write("1", Item.tokenTaken)
        guard read(Item.xcodeToken) == nil, let token = Keychain.shared.appleIDXcodeToken, !token.isEmpty else { return }
        write(token, Item.xcodeToken)
        write(Keychain.shared.appleIDAdsid, Item.adsid)
        HelixHubLog.note("Keeping Apple's sign-in token on this device only, so signing in on another device doesn't end this one's")
    }

    // MARK: - Keychain items that stay on this device

    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: key,
         kSecAttrSynchronizable as String: kCFBooleanFalse as Any]
    }

    private static func read(_ key: String) -> String? {
        var query = query(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func write(_ value: String?, _ key: String) {
        let query = query(key)
        guard let value, !value.isEmpty, let data = value.data(using: .utf8) else {
            SecItemDelete(query as CFDictionary)
            return
        }
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(item as CFDictionary, nil)
        }
    }
}
