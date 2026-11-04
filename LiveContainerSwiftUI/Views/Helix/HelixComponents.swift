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

extension LCAppModel {
    var helixId: String { appInfo.bundleIdentifier() ?? appInfo.displayName() }
    var helixIcon: UIImage { appInfo.icon(isDarkIcon: false) ?? UIImage() }
}

extension LCAppInfo {
    func icon(isDarkIcon: Bool) -> UIImage? { iconIsDarkIcon(isDarkIcon) }
}

// MARK: - Pieces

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

struct HelixCoverFlow<Menu: View>: View {
    let apps: [LCAppModel]
    @Binding var selectedID: String?
    let onPlay: (LCAppModel) -> Void
    @ViewBuilder let menu: (LCAppModel) -> Menu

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
                            .contextMenu { menu(app) }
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
