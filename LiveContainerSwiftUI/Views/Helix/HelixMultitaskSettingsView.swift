//
//  HelixMultitaskSettingsView.swift
//  Helix
//
//  Settings → Advanced → Multitask, for Helix's own windows. Replaces LiveContainer's
//  LCMultitaskSettingView here (whose dock options were for LiveContainer's dock, which Helix
//  doesn't use).
//

import SwiftUI

struct HelixMultitaskSettingsView: View {
    @AppStorage("LCLaunchInMultitaskMode") private var openWindowed = false
    @AppStorage("LCMultitaskMode", store: LCUtils.appGroupUserDefault) private var mode = 0   // 0 Helix windows, 1 iPad windows

    private var choice: Binding<HelixOpenIn> {
        Binding(
            get: { !openWindowed ? .fullScreen : (mode == 1 && UIApplication.shared.supportsMultipleScenes ? .iPadWindow : .helixWindow) },
            set: { value in
                UISelectionFeedbackGenerator().selectionChanged()
                switch value {
                case .fullScreen: openWindowed = false
                case .helixWindow: openWindowed = true; mode = 0
                case .iPadWindow: openWindowed = true; mode = 1
                }
            })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Helix.caption("Games open in")
                    VStack(spacing: 0) {
                        ForEach(Array(HelixOpenIn.available.enumerated()), id: \.element) { i, option in
                            if i > 0 { Divider().overlay(.white.opacity(0.08)) }
                            Button { choice.wrappedValue = option } label: {
                                HStack(spacing: 14) {
                                    HelixSettingsIcon(symbol: icon(option), tint: option == .fullScreen ? .gray : (option == .helixWindow ? Helix.cream : .indigo))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(option.title).foregroundStyle(.white)
                                        Text(detail(option)).font(.caption).foregroundStyle(.white.opacity(0.5))
                                    }
                                    Spacer()
                                    if choice.wrappedValue == option {
                                        Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Helix.cream)
                                    }
                                }
                                .padding(.horizontal, 16).frame(minHeight: 62)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.06)))
                    Text("This is the default. Each game can choose for itself on its card (Open in). Games using built-in JIT always open full screen.")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                }

                VStack(alignment: .leading, spacing: 8) {
                    Helix.caption("Dock")
                    Button {
                        HelixWindows.shared.resetDock()
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        HStack(spacing: 14) {
                            HelixSettingsIcon(symbol: "dock.rectangle", tint: .teal)
                            Text("Reset dock position").foregroundStyle(.white)
                            Spacer()
                        }
                        .padding(.horizontal, 16).frame(minHeight: 52)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.06)))
                    }
                    .buttonStyle(HelixPressStyle())
                    Text("Drag the dock anywhere; near the left or right edge it stands up. Double-tap it to shrink or expand. A window you make full screen stays full screen for that game next time.")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 40)
        }
    }

    private func icon(_ option: HelixOpenIn) -> String {
        switch option {
        case .fullScreen: "rectangle.inset.filled"
        case .helixWindow: "macwindow.on.rectangle"
        case .iPadWindow: "rectangle.split.2x1.fill"
        }
    }

    private func detail(_ option: HelixOpenIn) -> String {
        switch option {
        case .fullScreen: "One game at a time, the whole screen"
        case .helixWindow: "Floating Helix windows with the dock"
        case .iPadWindow: "Separate iPadOS windows (Stage Manager, Split View)"
        }
    }
}
