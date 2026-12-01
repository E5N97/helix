//
//  HelixStorageView.swift
//  Helix
//
//  Settings → Storage in Helix's own style. The sizes come from LiveContainer's storage model
//  (LCStorageManagementModel); its own screen (LCStorageManagementView) is left as upstream.
//  Uninstalling goes through the Library's own uninstall (HelixUninstallRequest), so it behaves
//  exactly like uninstalling from a game's card.
//

import SwiftUI
import Observation

/// Asks the Library to uninstall a game. HelixHomeView owns the apps list and does the removal.
@Observable
final class HelixUninstallRequest {
    static let shared = HelixUninstallRequest()
    struct Request: Equatable { let id: String; let deleteData: Bool }
    var pending: Request?
}

struct HelixStorageView: View {
    @EnvironmentObject private var sharedModel: SharedModel
    @StateObject private var model = LCStorageManagementModel()
    @State private var open: LCAppStorageItem?
    @State private var loaded = false

    var body: some View {
        ZStack {
            if let open {
                HelixStorageDetail(item: open, back: { withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { self.open = nil } },
                                   removed: { Task { try? await Task.sleep(for: .milliseconds(900)); await refresh() }; withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { self.open = nil } })
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                list.transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .task { if !loaded { loaded = true; await refresh() } }
    }

    private func refresh() async { await model.refresh(apps: sharedModel.apps, hiddenApps: sharedModel.hiddenApps) }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                summary
                if let items = model.breakdown?.appItems, !items.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Helix.caption("Games and apps")
                        VStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                                if i > 0 { Divider().overlay(.white.opacity(0.08)).padding(.leading, 66) }
                                Button {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { open = item }
                                } label: { row(item) }
                                .buttonStyle(HelixPressStyle())
                                .modifier(HelixCascade(index: i))
                            }
                        }
                        .background(HelixStorageCard())
                    }
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 40)
        }
    }

    @ViewBuilder private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let b = model.breakdown {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(HelixStorageView.size(b.totalSize)).font(.system(size: 34, weight: .bold)).foregroundStyle(.white)
                    Text("used by Helix").font(.subheadline).foregroundStyle(.white.opacity(0.6))
                }
                let parts: [(String, Int64, Color)] = [
                    ("Games", b.appBundleSize, Helix.cream),
                    ("Saved data", b.containersSize, Helix.ready),
                    ("Shared data", b.appGroupSize + b.tweaksSize, .white.opacity(0.55)),
                    ("Other", b.otherSize + b.temporaryFilesSize, .white.opacity(0.25)),
                ]
                GeometryReader { g in
                    HStack(spacing: 3) {
                        ForEach(parts.filter { $0.1 > 0 }, id: \.0) { p in
                            Capsule().fill(p.2).frame(width: max(4, g.size.width * CGFloat(p.1) / CGFloat(max(b.totalSize, 1)) - 3))
                        }
                    }
                }
                .frame(height: 10)
                VStack(spacing: 8) {
                    ForEach(parts, id: \.0) { p in
                        HStack {
                            Circle().fill(p.2).frame(width: 8, height: 8)
                            Text(p.0).foregroundStyle(.white.opacity(0.85))
                            Spacer()
                            Text(HelixStorageView.size(p.1)).foregroundStyle(.white.opacity(0.55)).monospacedDigit()
                        }
                        .font(.system(size: 14))
                    }
                }
            } else if let error = model.errorInfo {
                Text(error).foregroundStyle(.orange)
            } else {
                HStack(spacing: 10) { ProgressView().tint(Helix.cream); Text("Measuring…").foregroundStyle(.white.opacity(0.6)) }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HelixStorageCard())
    }

    private func row(_ item: LCAppStorageItem) -> some View {
        HStack(spacing: 12) {
            Image(uiImage: item.appModel.helixIcon).resizable().scaledToFill()
                .frame(width: 42, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 42 * 0.2237, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.appModel.helixName).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(HelixStats.ago(item.appModel.appInfo.lastLaunched).map { "Played \($0)" } ?? "Not played yet")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(HelixStorageView.size(item.totalSize)).font(.system(size: 14, weight: .medium)).foregroundStyle(Helix.cream).monospacedDigit()
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.35))
        }
        .padding(.horizontal, 12).frame(minHeight: 64)
        .contentShape(Rectangle())
    }

    static func size(_ bytes: Int64) -> String { bytes > 0 ? ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) : "—" }
}

private struct HelixStorageCard: View {
    var body: some View { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(0.06)) }
}

/// One game: what it takes up, where, and the ways to remove it.
private struct HelixStorageDetail: View {
    let item: LCAppStorageItem
    let back: () -> Void
    let removed: () -> Void
    @State private var confirm: Bool? = nil   // nil: no question; false: keep data; true: delete data

    private var app: LCAppModel { item.appModel }
    private var canRemove: Bool { !app.uiIsShared && !(app.appInfo is BuiltInSideStoreAppInfo) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Button(action: back) {
                    Label("Storage", systemImage: "chevron.left").font(.system(size: 15, weight: .semibold)).foregroundStyle(Helix.cream)
                }
                .buttonStyle(HelixPressStyle())

                // Header: the game, big, the way the Library shows it.
                VStack(spacing: 10) {
                    Image(uiImage: app.helixIcon).resizable().scaledToFill()
                        .frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 96 * 0.2237, style: .continuous))
                        .shadow(color: Helix.cream.opacity(0.25), radius: 18)
                        .modifier(HelixCartridgeFloat(active: true))
                    Text(app.helixName).font(.system(size: 24, weight: .bold)).foregroundStyle(.white).multilineTextAlignment(.center)
                    Text(["v\(app.version)", app.appInfo.bundleIdentifier()].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.white.opacity(0.55)).lineLimit(1).truncationMode(.middle)
                    Text(HelixStorageView.size(item.totalSize)).font(.system(size: 30, weight: .bold)).foregroundStyle(Helix.cream).monospacedDigit()
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(HelixStorageCard())

                // Game vs saved data, as tiles with a share bar.
                HStack(spacing: 12) {
                    tile("Game", item.bundleSize ?? 0, Helix.cream, "shippingbox.fill")
                    tile("Saved data", item.containersSize, Helix.ready, "externaldrive.fill")
                }

                if !item.containerDetails.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Helix.caption("Data containers")
                        VStack(spacing: 0) {
                            ForEach(Array(item.containerDetails.enumerated()), id: \.element.id) { i, c in
                                if i > 0 { Divider().overlay(.white.opacity(0.08)) }
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(i == 0 ? "Save data" : "Save data \(i + 1)").foregroundStyle(.white)
                                        Text(c.name).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.4))
                                            .lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer(minLength: 12)
                                    Text(HelixStorageView.size(c.size)).foregroundStyle(.white.opacity(0.6)).monospacedDigit()
                                        .strikethrough(c.isExternalContainer)
                                }
                                .font(.system(size: 15))
                                .padding(.horizontal, 16).frame(minHeight: 56)
                            }
                        }
                        .background(HelixStorageCard())
                    }
                }

                if canRemove {
                    VStack(alignment: .leading, spacing: 8) {
                        Helix.caption("Remove")
                        VStack(spacing: 10) {
                            removeButton("Uninstall, keep saved data", "trash", .white, deleteData: false)
                            removeButton("Uninstall and delete saved data", "trash.fill", .red, deleteData: true)
                        }
                        Text("Keeping saved data lets you reinstall later and carry on where you left off.")
                            .font(.caption).foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 40)
        }
        .confirmationDialog(confirm == true ? "Delete \(app.helixName) and its saved data?" : "Uninstall \(app.helixName)?",
                            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button(confirm == true ? "Delete game and data" : "Uninstall", role: .destructive) {
                let deleteData = confirm == true
                confirm = nil
                HelixUninstallRequest.shared.pending = .init(id: app.helixId, deleteData: deleteData)
                removed()
            }
            Button("Cancel", role: .cancel) { confirm = nil }
        } message: {
            Text(confirm == true ? "Saves, settings and other files for this game are deleted too. This can't be undone." : "Its saved data stays, so you can reinstall it later.")
        }
    }

    private func tile(_ title: String, _ bytes: Int64, _ tint: Color, _ symbol: String) -> some View {
        let share = Double(bytes) / Double(max(item.totalSize, 1))
        return VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
            Text(HelixStorageView.size(bytes)).font(.system(size: 20, weight: .bold)).foregroundStyle(.white).monospacedDigit()
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.6))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule().fill(tint).frame(width: max(4, g.size.width * share))
                }
            }
            .frame(height: 6)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HelixStorageCard())
    }

    private func removeButton(_ title: String, _ symbol: String, _ tint: Color, deleteData: Bool) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            confirm = deleteData
        } label: {
            HStack {
                Image(systemName: symbol)
                Text(title)
                Spacer()
            }
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 16).frame(height: 52)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tint.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tint.opacity(0.25)))
        }
        .buttonStyle(HelixPressStyle())
    }
}
