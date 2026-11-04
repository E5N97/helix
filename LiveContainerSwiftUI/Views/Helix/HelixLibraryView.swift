//
//  HelixLibraryView.swift
//  Helix
//
//  Console-style home: a hero that follows the selected app, shelves of tiles
//  (portrait) and Cover Flow (landscape). Launching goes through the same
//  LCAppModel.runApp path as the classic list.
//

import SwiftUI

enum Helix {
    static let cream = Color(red: 1.0, green: 0.94, blue: 0.84)
    static let ink = Color(red: 0.05, green: 0.045, blue: 0.04)
    static let panel = Color.white.opacity(0.07)
    static let ready = Color(red: 0.32, green: 0.85, blue: 0.5)

    static func caption(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(1.6)
            .foregroundStyle(.white.opacity(0.62))
    }
}

/// Remembers when each app was last launched from Helix (for the Recent shelf).
enum HelixRecents {
    private static let key = "helix.lastLaunched.v1"

    static func all() -> [String: Date] {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: Date]) ?? [:]
    }

    static func mark(_ bundleId: String) {
        var d = all()
        d[bundleId] = Date()
        UserDefaults.standard.set(d, forKey: key)
    }
}

private extension LCAppModel {
    var helixId: String { appInfo.bundleIdentifier() ?? appInfo.displayName() }
    var helixIcon: UIImage { appInfo.icon(isDarkIcon: false) ?? UIImage() }
}

private extension LCAppInfo {
    func icon(isDarkIcon: Bool) -> UIImage? { iconIsDarkIcon(isDarkIcon) }
}

@available(iOS 17.0, *)
struct HelixLibraryView: View {
    @EnvironmentObject private var sortManager: LCAppSortManager
    @State private var selectedID: String?
    @State private var recents: [String: Date] = HelixRecents.all()
    @State private var errorText = ""
    @State private var errorShown = false
    @State private var search = ""

    private var apps: [LCAppModel] {
        let all = sortManager.sortedApps
        guard !search.isEmpty else { return all }
        return all.filter { $0.appInfo.displayName().localizedCaseInsensitiveContains(search) }
    }

    private var recentApps: [LCAppModel] {
        apps.filter { recents[$0.helixId] != nil }
            .sorted { (recents[$0.helixId] ?? .distantPast) > (recents[$1.helixId] ?? .distantPast) }
            .prefix(10).map { $0 }
    }

    private var runningApps: [LCAppModel] { apps.filter { $0.isAppRunning } }

    private var selected: LCAppModel? {
        apps.first { $0.helixId == selectedID } ?? apps.first
    }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                HelixBackdrop(icon: selected?.helixIcon)
                if apps.isEmpty {
                    emptyState
                } else if landscape {
                    HelixCoverFlow(apps: apps, selectedID: $selectedID, onPlay: launch)
                } else {
                    portrait
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .preferredColorScheme(.dark)
        .alert("Couldn't open", isPresented: $errorShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText)
        }
    }

    private var portrait: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if let app = selected {
                    HelixHero(app: app) { launch(app) }
                }
                if !runningApps.isEmpty {
                    shelf("Running", runningApps)
                }
                if !recentApps.isEmpty {
                    shelf("Recent", recentApps)
                }
                shelf("All apps", apps)
                Color.clear.frame(height: 24)
            }
            .padding(.top, 8)
        }
        .scrollIndicators(.hidden)
    }

    private func shelf(_ title: String, _ items: [LCAppModel]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Helix.caption(title).padding(.horizontal, 20)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 16) {
                    ForEach(items, id: \.helixId) { app in
                        HelixTile(app: app, isSelected: app.helixId == selected?.helixId)
                            .onTapGesture {
                                if app.helixId == selected?.helixId {
                                    launch(app)
                                } else {
                                    withAnimation(.snappy) { selectedID = app.helixId }
                                }
                            }
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.stack.3d.up.slash")
                .font(.system(size: 46, weight: .light))
            Text("No apps yet").font(.title2.weight(.semibold))
            Text("Open the Apps tab to install an IPA.")
                .font(.subheadline).foregroundStyle(.white.opacity(0.6))
        }
        .foregroundStyle(Helix.cream)
    }

    private func launch(_ app: LCAppModel) {
        Task { @MainActor in
            if app.appInfo.isLocked && !DataManager.shared.model.isHiddenAppUnlocked {
                do {
                    if !(try await LCUtils.authenticateUser()) { return }
                } catch {
                    errorText = error.localizedDescription
                    errorShown = true
                    return
                }
            }
            do {
                HelixRecents.mark(app.helixId)
                recents = HelixRecents.all()
                try await app.runApp()
            } catch {
                errorText = error.localizedDescription
                errorShown = true
            }
        }
    }
}

// MARK: - Pieces

@available(iOS 17.0, *)
struct HelixBackdrop: View {
    let icon: UIImage?

    var body: some View {
        ZStack {
            Helix.ink.ignoresSafeArea()
            if let icon {
                Image(uiImage: icon)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 70)
                    .opacity(0.45)
                    .saturation(1.3)
                    .ignoresSafeArea()
                    .id(icon.hash)
                    .transition(.opacity)
            }
            LinearGradient(colors: [.clear, Helix.ink.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
        .animation(.easeInOut(duration: 0.35), value: icon?.hash)
    }
}

@available(iOS 17.0, *)
struct HelixHero: View {
    @ObservedObject var app: LCAppModel
    let onPlay: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(uiImage: app.helixIcon)
                .resizable()
                .scaledToFit()
                .frame(width: 132, height: 132)
                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
            Text(app.appInfo.displayName())
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(Helix.cream)
                .lineLimit(1)
            HStack(spacing: 8) {
                if let v = app.appInfo.version() { Helix.caption("v\(v)") }
                if app.isAppRunning {
                    Circle().fill(Helix.ready).frame(width: 7, height: 7)
                    Helix.caption("Running")
                }
            }
            Button(action: onPlay) {
                Label(app.isAppRunning ? "Resume" : "Play", systemImage: "play.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .padding(.horizontal, 36).padding(.vertical, 12)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Helix.ink)
            .background(Helix.cream, in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}

@available(iOS 17.0, *)
struct HelixTile: View {
    @ObservedObject var app: LCAppModel
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 8) {
            Image(uiImage: app.helixIcon)
                .resizable()
                .scaledToFit()
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(isSelected ? Helix.cream : .clear, lineWidth: 2.5)
                )
                .overlay(alignment: .topTrailing) {
                    if app.isAppRunning {
                        Circle().fill(Helix.ready).frame(width: 12, height: 12)
                            .overlay(Circle().stroke(Helix.ink, lineWidth: 2))
                            .offset(x: 3, y: -3)
                    }
                }
            Text(app.appInfo.displayName())
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(isSelected ? 1 : 0.7))
                .lineLimit(1)
                .frame(width: 92)
        }
        .scaleEffect(isSelected ? 1.06 : 1)
        .animation(.snappy, value: isSelected)
    }
}

@available(iOS 17.0, *)
struct HelixCoverFlow: View {
    let apps: [LCAppModel]
    @Binding var selectedID: String?
    let onPlay: (LCAppModel) -> Void

    private var current: LCAppModel? {
        apps.first { $0.helixId == selectedID } ?? apps.first
    }

    var body: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(apps, id: \.helixId) { app in
                        HelixCoverCard(app: app)
                            .containerRelativeFrame(.horizontal, count: 5, spacing: 0)
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content
                                    .rotation3DEffect(.degrees(phase.value * -48), axis: (0, 1, 0), perspective: 0.6)
                                    .scaleEffect(phase.isIdentity ? 1.12 : 0.86)
                                    .opacity(phase.isIdentity ? 1 : 0.75)
                            }
                            .onTapGesture {
                                if app.helixId == current?.helixId {
                                    onPlay(app)
                                } else {
                                    withAnimation(.snappy) { selectedID = app.helixId }
                                }
                            }
                            .id(app.helixId)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $selectedID, anchor: .center)
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, 0, for: .scrollContent)

            if let app = current {
                VStack(spacing: 4) {
                    Text(app.appInfo.displayName())
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(Helix.cream)
                    Helix.caption(app.isAppRunning ? "Running · tap to resume" : "Tap to play")
                }
                .padding(.bottom, 16)
            }
        }
    }
}

@available(iOS 17.0, *)
struct HelixCoverCard: View {
    @ObservedObject var app: LCAppModel

    var body: some View {
        VStack(spacing: 0) {
            Image(uiImage: app.helixIcon)
                .resizable()
                .scaledToFit()
                .frame(width: 120, height: 120)
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
            // soft reflection
            Image(uiImage: app.helixIcon)
                .resizable()
                .scaledToFit()
                .frame(width: 120, height: 120)
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .scaleEffect(y: -1)
                .opacity(0.18)
                .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center))
                .frame(height: 44, alignment: .top)
                .clipped()
        }
    }
}
