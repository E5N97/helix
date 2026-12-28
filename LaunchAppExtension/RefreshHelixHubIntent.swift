//
//  RefreshHelixHubIntent.swift
//  LaunchAppExtension
//
//  Helix: a Shortcuts action that refreshes the apps HelixHub keeps signed, both the ones played inside Helix and
//  the up to 3 installed as their own app. It opens helix://hub/refresh (the same link as the Lock Screen button),
//  which brings up HelixHub and runs Refresh all. It lives here because this extension is what Shortcuts reads.
//

import AppIntents
import Foundation

struct RefreshHelixHubIntent: AppIntent {
    static let persistentIdentifier: String = "RefreshHelixHubApps"
    static var title: LocalizedStringResource { "Refresh HelixHub Apps" }
    static var description: IntentDescription {
        IntentDescription("Opens HelixHub and refreshes every app it keeps signed: Helix, the apps installed as their own app, and the ones you play inside Helix. Needs the VPN (Helix starts it for you).")
    }
    static var parameterSummary: some ParameterSummary { Summary("Refresh HelixHub apps") }

    private static var ext: NSExtension?

    func perform() async throws -> some IntentResult {
        guard let url = URL(string: "helix://hub/refresh") else { return .result() }
        if Self.ext == nil {
            let base = (Bundle.main.bundleIdentifier! as NSString).deletingPathExtension as NSString
            do {
                Self.ext = try NSExtension(identifier: base.appendingPathExtension("ShareExtension"))
            } catch {
                throw RefreshHelixHubError("Couldn't open Helix (\(error.localizedDescription)). Reinstall Helix with its extensions kept.")
            }
        }
        let item = NSExtensionItem()
        item.userInfo = ["url": url]
        await Self.ext?.beginRequest(withInputItems: [item])
        return .result()
    }
}

private struct RefreshHelixHubError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
