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
                    Helix.caption(String(localized: "Games open in"))
                    VStack(spacing: 0) {
                        ForEach(Array(HelixOpenIn.available.enumerated()), id: \.element) { i, option in
                            if i > 0 { Divider().overlay(.white.opacity(0.08)) }
                            Button { choice.wrappedValue = option } label: {
                                HStack(alignment: .top, spacing: 14) {
                                    HelixSettingsIcon(symbol: icon(option), tint: option == .fullScreen ? .gray : (option == .helixWindow ? Helix.cream : .indigo))
                                        .padding(.top, 12)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(option.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                                        Text(option.summary).font(.subheadline).foregroundStyle(.white.opacity(0.75))
                                        VStack(alignment: .leading, spacing: 3) {
                                            ForEach(option.details, id: \.self) { line in
                                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                                    Text("•").foregroundStyle(Helix.cream.opacity(0.8))
                                                    Text(line).fixedSize(horizontal: false, vertical: true)
                                                }
                                            }
                                        }
                                        .font(.caption).foregroundStyle(.white.opacity(0.5))
                                        .padding(.top, 2)
                                    }
                                    .padding(.vertical, 12)
                                    Spacer()
                                    if choice.wrappedValue == option {
                                        Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Helix.cream)
                                            .padding(.top, 16)
                                    }
                                }
                                .padding(.horizontal, 16).frame(minHeight: 62)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(HelixPlainStyle())
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.06)))
                    Text("This is the default for every game. Any game can choose differently on its card, under Launch → Open in.")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                }

                VStack(alignment: .leading, spacing: 8) {
                    Helix.caption(String(localized: "Dock"))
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

}
