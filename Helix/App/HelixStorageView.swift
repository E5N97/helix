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
import HelixCore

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
                    .helixFocusScope("page", onBack: { withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { self.open = nil } })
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
                        Helix.caption(String(localized: "Games and apps"))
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
                // The headline is what your games take (the game plus its saved data), the same figure
                // Settings shows. Helix's own files are counted separately below.
                let games = b.appBundleSize + b.containersSize
                let count = b.appItems.count
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(HelixStorageView.size(games)).font(.system(size: 34, weight: .bold)).foregroundStyle(.white)
                    Text("used by \(count) game\(count == 1 ? "" : "s")").font(.subheadline).foregroundStyle(.white.opacity(0.6))
                }
                let parts: [(String, Int64, Color)] = [
                    (String(localized: "Games"), b.appBundleSize, Helix.cream),
                    (String(localized: "Saved data"), b.containersSize, Helix.ready),
                ]
                GeometryReader { g in
                    HStack(spacing: 3) {
                        ForEach(parts.filter { $0.1 > 0 }, id: \.0) { p in
                            Capsule().fill(p.2).frame(width: max(4, g.size.width * CGFloat(p.1) / CGFloat(max(games, 1)) - 3))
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

        if let b = model.breakdown {
            HelixOwnFilesCard(breakdown: b)
        }
    }

    private func row(_ item: LCAppStorageItem) -> some View {
        HStack(spacing: 12) {
            Image(uiImage: item.appModel.helixIcon).resizable().scaledToFill()
                .frame(width: 42, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 42 * 0.2237, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.appModel.helixName).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(HelixStats.ago(item.appModel.appInfo.lastLaunched).map { String(localized: "Played \($0)") } ?? String(localized: "Not played yet"))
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

/// Everything Helix keeps besides your games: backups, unfinished imports, caches, shared data, the rest.
private struct HelixOwnFilesCard: View {
    let breakdown: LCStorageBreakdown
    @EnvironmentObject private var sharedModel: SharedModel
    @State private var backups: Int64?
    @State private var inbox: Int64?
    @State private var caches: Int64?
    @State private var leftovers: [HelixLeftoverData]?
    @State private var deleting: HelixLeftoverData?
    /// Bytes deleted here since the breakdown was measured, so the totals stay right without a re-scan.
    @State private var freed: Int64 = 0

    var body: some View {
        let b = breakdown
        let rest = b.otherSize + b.temporaryFilesSize
        let leftoverTotal = leftovers?.reduce(Int64(0)) { $0 + $1.size }
        let known = (backups ?? 0) + (inbox ?? 0) + (caches ?? 0) + (leftoverTotal ?? 0)
        let rows: [(String, String, Int64?)] = [
            (String(localized: "Saved data from removed games"), String(localized: "Kept when a game was uninstalled; not used by any installed game"), leftoverTotal),
            (String(localized: "Backups"), String(localized: "Data zipped before updates and from save history"), backups),
            (String(localized: "Unfinished imports"), String(localized: "IPAs set aside in the Inbox"), inbox),
            (String(localized: "Caches and temporary files"), String(localized: "Safe for iOS to clear"), caches),
            (String(localized: "Shared data and tweaks"), String(localized: "Shared app data and tweak libraries"), b.appGroupSize + b.tweaksSize),
            (String(localized: "Everything else"), String(localized: "Helix's own settings, logs and leftovers"), backups == nil ? nil : HelixStorageMath.everythingElse(rest: rest, known: known, freed: freed)),
        ]
        VStack(alignment: .leading, spacing: 8) {
            Helix.caption(String(localized: "Helix's own files"))
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(HelixStorageView.size(HelixStorageMath.helixOwn(total: b.totalSize, games: b.appBundleSize, gameData: b.containersSize, freed: freed)))
                        .font(.system(size: 22, weight: .bold)).foregroundStyle(.white).monospacedDigit()
                    Text("not counted above").font(.footnote).foregroundStyle(.white.opacity(0.55))
                    Spacer()
                }
                ForEach(rows, id: \.0) { r in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.0).font(.system(size: 14)).foregroundStyle(.white.opacity(0.85))
                            Text(r.1).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
                        }
                        Spacer()
                        if let v = r.2 { Text(HelixStorageView.size(v)).font(.system(size: 14)).foregroundStyle(.white.opacity(0.55)).monospacedDigit() }
                        else { ProgressView().controlSize(.small).tint(Helix.cream) }
                    }
                }
                if let leftovers, !leftovers.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(leftovers) { item in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                                    Text(item.subtitle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45)).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                                Text(HelixStorageView.size(item.size)).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).monospacedDigit()
                                Button { deleting = item } label: {
                                    Image(systemName: "trash").font(.system(size: 13, weight: .semibold)).foregroundStyle(.red)
                                        .frame(width: 30, height: 30).background(.red.opacity(0.12), in: Circle())
                                }
                                .buttonStyle(HelixPressStyle())
                            }
                            .padding(.vertical, 8)
                        }
                    }
                    .padding(.horizontal, 12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.05)))
                }
                Button {
                    sharedModel.panel = .backups
                } label: {
                    Label("Manage backups in Save history", systemImage: "clock.arrow.circlepath")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Helix.cream)
                }
                .buttonStyle(HelixPressStyle())
                Text("Helix in total: \(HelixStorageView.size(max(0, b.totalSize - freed)))").font(.caption).foregroundStyle(.white.opacity(0.45))
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HelixStorageCard())
        }
        .onChange(of: breakdown.totalSize) { freed = 0 }
        .task {
            let docs = LCPath.docPath
            let lib = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            async let b = Self.size(of: [docs.appendingPathComponent("Backups")])
            async let i = Self.size(of: [docs.appendingPathComponent("Inbox")])
            async let c = Self.size(of: [lib.appendingPathComponent("Caches"), FileManager.default.temporaryDirectory])
            let (bs, ins, cs) = await (b, i, c)
            backups = bs; inbox = ins; caches = cs
            await findLeftovers()
        }
        .confirmationDialog(deleting.map { String(localized: "Delete \($0.title)'s saved data?") } ?? "", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete saved data", role: .destructive) {
                if let item = deleting { delete(item) }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text("Saves, settings and other files from this removed game are deleted for good. Reinstalling it later starts fresh.")
        }
    }

    /// Data folders in Helix's own data area that no installed game uses (hidden games included).
    private func findLeftovers() async {
        var inUse = Set<String>()
        for app in sharedModel.apps + sharedModel.hiddenApps {
            for c in app.uiContainers { inUse.insert(c.folderName) }
        }
        for item in breakdown.appItems { for c in item.containerDetails { inUse.insert(c.name) } }
        // Never guess: if no installed game's data is known yet, list nothing.
        guard !inUse.isEmpty else { leftovers = []; return }
        let root = LCPath.dataPath
        let found = await Task.detached(priority: .utility) { () -> [HelixLeftoverData] in
            let fm = FileManager.default
            guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return [] }
            var out: [HelixLeftoverData] = []
            for name in HelixStorageMath.leftovers(folders: names, inUse: inUse) {
                let url = root.appendingPathComponent(name)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
                let info = NSDictionary(contentsOf: url.appendingPathComponent("LCContainerInfo.plist")) as? [String: Any]
                let bundle = info?["appIdentifier"] as? String
                let label = info?["name"] as? String
                out.append(HelixLeftoverData(folder: url, bundleId: bundle, label: label, size: 0))
            }
            return out
        }.value
        var sized: [HelixLeftoverData] = []
        for var item in found {
            item.size = await Self.size(of: [item.folder])
            if item.size > 0 { sized.append(item) }
        }
        leftovers = sized.sorted { $0.size > $1.size }
    }

    private func delete(_ item: HelixLeftoverData) {
        do {
            try FileManager.default.removeItem(at: item.folder)
            LCUtils.removeAppKeychain(dataUUID: item.folder.lastPathComponent)
            sharedModel.appDataFolderNames.removeAll { $0 == item.folder.lastPathComponent }
            HelixHaptics.unclick()
            freed += item.size
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { leftovers?.removeAll { $0.id == item.id } }
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    /// Bytes on disk under these folders, measured off the main thread.
    static func size(of urls: [URL]) async -> Int64 {
        await Task.detached(priority: .utility) {
            var total: Int64 = 0
            for url in urls {
                guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]) else { continue }
                for case let file as URL in e {
                    let v = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
                    if v?.isRegularFile == true { total += Int64(v?.totalFileAllocatedSize ?? 0) }
                }
            }
            return total
        }.value
    }
}

/// A data folder left behind by an uninstalled game.
struct HelixLeftoverData: Identifiable, Sendable {
    let folder: URL
    let bundleId: String?
    let label: String?
    var size: Int64
    var id: String { folder.lastPathComponent }
    var title: String {
        if let bundleId, let last = bundleId.split(separator: ".").last { return String(last).capitalized }
        return String(localized: "Unknown game")
    }
    var subtitle: String { [bundleId, folder.lastPathComponent].compactMap { $0 }.joined(separator: " · ") }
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
                    tile(String(localized: "Game"), item.bundleSize ?? 0, Helix.cream, "shippingbox.fill")
                    tile(String(localized: "Saved data"), item.containersSize, Helix.ready, "externaldrive.fill")
                }

                if !item.containerDetails.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Helix.caption(String(localized: "Data containers"))
                        VStack(spacing: 0) {
                            ForEach(Array(item.containerDetails.enumerated()), id: \.element.id) { i, c in
                                if i > 0 { Divider().overlay(.white.opacity(0.08)) }
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(i == 0 ? String(localized: "Save data") : String(localized: "Save data \(i + 1)")).foregroundStyle(.white)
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
                        Helix.caption(String(localized: "Remove"))
                        VStack(spacing: 10) {
                            removeButton(String(localized: "Uninstall, keep saved data"), "trash", .white, deleteData: false)
                            removeButton(String(localized: "Uninstall and delete saved data"), "trash.fill", .red, deleteData: true)
                        }
                        Text("Keeping saved data lets you reinstall later and carry on where you left off.")
                            .font(.caption).foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 40)
        }
        .confirmationDialog(confirm == true ? String(localized: "Delete \(app.helixName) and its saved data?") : String(localized: "Uninstall \(app.helixName)?"),
                            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button(confirm == true ? String(localized: "Delete game and data") : String(localized: "Uninstall"), role: .destructive) {
                let deleteData = confirm == true
                confirm = nil
                HelixUninstallRequest.shared.pending = .init(id: app.helixId, deleteData: deleteData)
                removed()
            }
            Button("Cancel", role: .cancel) { confirm = nil }
        } message: {
            Text(confirm == true ? String(localized: "Saves, settings and other files for this game are deleted too. This can't be undone.") : String(localized: "Its saved data stays, so you can reinstall it later."))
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
