//
//  HelixHubAppsView.swift
//  HelixHub
//
//  The apps HelixHub keeps signed, installing an app as its own app (an app slot), recommended sources, and apps
//  from sources. "Add" hands the download to Helix, so the app runs inside Helix and doesn't use an app slot.
//

import SwiftUI

struct HelixHubAppsView: View {
    @ObservedObject var model: HelixHubModel
    @State private var search = ""

    private var filtered: [HelixHubModel.StoreRow] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return model.storeApps }
        return model.storeApps.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.developer.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HelixHubSectionTitle(text: String(localized: "Kept signed by HelixHub")).helixHubAppear(0)
            if let usage = model.appIDUsage { HelixHubAppIDLine(usage: usage).helixHubAppear(1) }
            HelixHubCard(padding: 6, tint: HelixHubStained.sapphire) {
                if model.apps.isEmpty {
                    Text("Sign in on Home and HelixHub will list Helix here.")
                        .font(.system(size: 14)).foregroundStyle(.white.opacity(0.6))
                        .padding(14)
                } else {
                    ForEach(model.apps) { app in
                        HelixHubAppRowView(model: model, app: app)
                        if app.id != model.apps.last?.id { Divider().overlay(.white.opacity(0.08)).padding(.leading, 70) }
                    }
                }
            }
            .helixHubAppear(1)

            HelixHubInstallCard(model: model).helixHubAppear(2)

            HelixHubSectionTitle(text: String(localized: "Recommended sources")).helixHubAppear(2)
            HelixHubRecommendedSources(model: model).helixHubAppear(2)

            HStack {
                HelixHubSectionTitle(text: String(localized: "From your sources"))
                Spacer()
                SwiftUI.Button { model.promptForSource() } label: {
                    Label("Add source", systemImage: "plus").font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(HH.accent)
            }
            .helixHubAppear(2)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
                TextField(String(localized: "Search apps"), text: $search)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 14).frame(height: 44)
            .helixHubGlass(Capsule())
            .helixHubAppear(3)

            HelixHubCard(padding: 6, tint: HelixHubStained.amethyst) {
                if filtered.isEmpty {
                    Text(model.storeApps.isEmpty ? String(localized: "Add a source to find apps for Helix.") : String(localized: "No apps match."))
                        .font(.system(size: 14)).foregroundStyle(.white.opacity(0.6))
                        .padding(14)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(filtered) { app in
                            HelixHubStoreRowView(model: model, app: app)
                            if app.id != filtered.last?.id { Divider().overlay(.white.opacity(0.08)).padding(.leading, 70) }
                        }
                    }
                }
            }
            .helixHubAppear(4)
        }
    }
}

struct HelixHubStoreRowView: View {
    @ObservedObject var model: HelixHubModel
    let app: HelixHubModel.StoreRow

    var body: some View {
        HStack(spacing: 14) {
            AsyncImage(url: app.iconURL) { phase in
                HelixHubIcon(image: nil, size: 46)
                    .overlay {
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                                .clipShape(RoundedRectangle(cornerRadius: 46 * 0.225, style: .continuous))
                        }
                    }
            }
            .frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(app.subtitle?.isEmpty == false ? app.subtitle! : app.developer)
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            Spacer(minLength: 0)
            SwiftUI.Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                model.get(app)
            } label: {
                Text("Get").font(.system(size: 14, weight: .bold))
                    .foregroundStyle(HH.ink)
                    .padding(.horizontal, 16).frame(height: 32)
                    .background(HH.accent, in: Capsule())
            }
            .buttonStyle(HelixHubPressStyle())
            .disabled(model.isWorking)
            .accessibilityLabel(Text("Get \(app.name)"))
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .contentShape(Rectangle())
        .contextMenu {
            SwiftUI.Button { model.addToHelix(app) } label: {
                Label(String(localized: "Play inside Helix"), systemImage: "gamecontroller")
            }
            .disabled(app.downloadURL == nil)
            SwiftUI.Button { model.installAsOwnApp(app) } label: {
                Label(String(localized: "Install as its own app"), systemImage: "apps.iphone.badge.plus")
            }
        }
    }
}

/// Install an .ipa as its own app on the Home Screen, and how many of the Apple Account's app slots are free.
struct HelixHubInstallCard: View {
    @ObservedObject var model: HelixHubModel

    var body: some View {
        HelixHubCard(tint: HelixHubStained.emerald) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "apps.iphone.badge.plus").font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(HelixHubStained.emerald).frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Install an app").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if let slots = model.appSlots {
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        ForEach(0..<slots.limit, id: \.self) { slot in
                            Capsule().fill(slot < slots.used ? slotColor(slots) : .white.opacity(0.14)).frame(width: 18, height: 8)
                        }
                    }
                    Text(slots.free == 1 ? String(localized: "1 app slot free") : String(localized: "\(slots.free) app slots free"))
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(slotColor(slots))
                        .helixHubRollingNumber()
                    Text("· \(slots.used) of \(slots.limit) in use").font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
                    Spacer(minLength: 0)
                }
            }
            HelixHubSecondaryButton(title: String(localized: "Choose an .ipa"), icon: "doc.badge.plus", tint: HelixHubStained.emerald) {
                model.chooseIPA()
            }
            .disabled(model.isWorking)
        }
    }

    private var detail: String {
        if !model.isSignedIn { return String(localized: "Choose an .ipa to play inside Helix. Sign in too and HelixHub can put it on your Home Screen as its own app instead.") }
        if model.appSlots != nil {
            return String(localized: "Choose an .ipa, then pick where it goes: inside Helix (no app slot needed) or on your Home Screen as its own app, kept signed by HelixHub. Free Apple Accounts can have 3 apps signed at a time, and Helix is one.")
        }
        return String(localized: "Choose an .ipa, then pick where it goes: inside Helix, or on your Home Screen as its own app, kept signed by HelixHub.")
    }

    private func slotColor(_ slots: HelixHubModel.AppSlots) -> Color {
        slots.free == 0 ? HH.warning : HH.ready
    }
}

/// Sources worth adding, as glass cards you swipe through. One tap adds (after SideStore's "trust this source?").
struct HelixHubRecommendedSources: View {
    @ObservedObject var model: HelixHubModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(HelixHubModel.recommendedSources) { source in
                    card(source)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 4)
        }
        .padding(.horizontal, -18)
    }

    private func card(_ source: HelixHubModel.RecommendedSource) -> some View {
        let added = model.isAdded(source)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: source.icon).font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(source.tint.opacity(0.55), in: Circle())
                Spacer(minLength: 0)
                SwiftUI.Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    model.addSource(source.url.absoluteString)
                } label: {
                    HStack(spacing: 4) {
                        if added { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)) }
                        Text(added ? String(localized: "Added") : String(localized: "Add")).font(.system(size: 13, weight: .bold))
                    }
                    .foregroundStyle(added ? .white.opacity(0.75) : HH.ink)
                    .padding(.horizontal, 12).frame(height: 28)
                    .background(added ? AnyShapeStyle(.white.opacity(0.12)) : AnyShapeStyle(HH.accent), in: Capsule())
                }
                .buttonStyle(HelixHubPressStyle())
                .disabled(added || model.isWorking)
                .accessibilityLabel(Text(added ? "\(source.name) added" : "Add \(source.name)"))
            }
            Text(source.name).font(.system(size: 15, weight: .bold)).foregroundStyle(.white).lineLimit(1)
            Text(source.detail).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.65))
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(width: 196, height: 150, alignment: .topLeading)
        .helixHubGlass(RoundedRectangle(cornerRadius: 20, style: .continuous), tint: source.tint)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: added)
    }
}
