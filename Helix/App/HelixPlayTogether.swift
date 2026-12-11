//
//  HelixPlayTogether.swift
//  Helix
//
//  Play Together in Helix itself: the setting, the Play Together panel (your name, hosting from Helix,
//  joining, Tailscale), the Nearby / Tailscale section on the Library, the Accept / Decline prompt, and
//  opening a game already hosting or joining. The networking is HelixPlayTogetherCore.m, shared with games.
//

import SwiftUI
import Observation
import UniformTypeIdentifiers

/// What a game declares in its Info.plist (HelixPlayTogether: { mode, players }).
struct HelixPlaySupport {
    let mode: String        // "game", "lockstep" or "stream"
    let players: Int

    var summary: String { "\(players) players" + (mode == "stream" ? " · others join without the game" : "") }
}

extension HelixGame {
    var playTogether: HelixPlaySupport? {
        let declaredInfo = engine.appInfo.info()?["HelixPlayTogether"] as? [String: Any]
        if let bundle = engine.appInfo.bundleIdentifier(), HelixPlay.streamTest(bundle) {
            return HelixPlaySupport(mode: "stream", players: min(4, max(2, (declaredInfo?["players"] as? Int) ?? 2)))
        }
        guard let declared = declaredInfo else { return nil }
        let declaredMode = declared["mode"] as? String
        let mode = ["game", "stream"].contains(declaredMode ?? "") ? declaredMode! : "lockstep"
        let players = min(4, max(2, (declared["players"] as? Int) ?? 2))
        return HelixPlaySupport(mode: mode, players: players)
    }
}

/// Helix's view of Play Together: a copy of the core's state, refreshed when it changes.
@MainActor @Observable
final class HelixPlay {
    static let shared = HelixPlay()
    let core = HelixPlayTogether.shared()

    private(set) var state: HelixPlayState = .off
    private(set) var nearby: [HelixPlayPeer] = []
    private(set) var tailscalePeers: [HelixPlayPeer] = []
    private(set) var tailscaleConnected = false
    private(set) var tailscaleAddress: String?
    private(set) var tailscaleName: String?
    private(set) var port: UInt16 = 0
    private(set) var sessionName: String?
    private(set) var members: [HelixPlayMember] = []
    private(set) var requests: [HelixPlayRequest] = []
    private(set) var status: String?
    private(set) var controlPing: Int?
    private(set) var dataPing: Int?
    private(set) var sessionGame: String?
    /// A join that can't work because the two Helix builds differ: shown as a pop-up.
    var versionMismatch: [String: String]?

    private init() {
        NotificationCenter.default.addObserver(forName: .HelixPlayTogetherChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { HelixPlay.shared.sync() }
        }
        NotificationCenter.default.addObserver(forName: .HelixPlayTogetherVersionMismatch, object: nil, queue: .main) { note in
            let info = note.object as? [String: String]
            MainActor.assumeIsolated { HelixPlay.shared.versionMismatch = info }
        }
    }

    /// Join, or explain why not when the host is on a different Helix build.
    func joinOrExplain(_ peer: HelixPlayPeer, join: (HelixPlayPeer) -> Void) {
        if peer.compatible { join(peer); return }
        versionMismatch = ["name": peer.name, "theirs": peer.helixVersion, "mine": HelixPlayTogether.helixVersion, "role": "guest"]
        // Still knock, so the host sees who couldn't join and why. Only hosts that check builds too (they show
        // "(build …)"): older ones only compared the protocol and would let this through.
        if peer.helixVersion.contains("(build") { core.join(peer) }
    }

    static var enabled: Bool { HelixPlayTogether.enabled }

    /// Everyone Helix can see: nearby first.
    var everyone: [HelixPlayPeer] { nearby + tailscalePeers }
    var inSession: Bool { state == .hosting || state == .joined }

    /// How this Helix is reached over Tailscale ("name" or "name:port").
    var tailscaleJoinName: String? {
        guard let host = tailscaleName ?? tailscaleAddress else { return nil }
        return port != 0 && port != HelixPlayPort ? "\(host):\(port)" : host
    }

    /// Starts advertising and browsing when Play Together is on (at launch, and when it's switched on).
    func activate() {
        if Self.enabled { core.start(withGame: nil, bundle: nil, mode: nil, players: 0) } else { core.stop() }
        sync()
    }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: HelixPlayEnabledKey)
        LCUtils.appGroupUserDefault.set(on, forKey: HelixPlayEnabledKey)
        activate()
    }

    /// "Stream to guests (test)": Helix streams this game as if it declared mode "stream". Kept in both places
    /// the game's process reads (Helix's settings, and the app group for games in the helper process).
    nonisolated static func streamTest(_ bundle: String) -> Bool {
        let mine = UserDefaults.standard.stringArray(forKey: HelixPlayStreamTestKey) ?? []
        let shared = LCUtils.appGroupUserDefault.stringArray(forKey: HelixPlayStreamTestKey) ?? []
        return mine.contains(bundle) || shared.contains(bundle)
    }

    nonisolated static func setStreamTest(_ bundle: String, _ on: Bool) {
        for defaults in [UserDefaults.standard, LCUtils.appGroupUserDefault] {
            var list = defaults.stringArray(forKey: HelixPlayStreamTestKey) ?? []
            list.removeAll { $0 == bundle }
            if on { list.append(bundle) }
            defaults.set(list, forKey: HelixPlayStreamTestKey)
        }
    }

    func setName(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(trimmed, forKey: HelixPlayNameKey)
        LCUtils.appGroupUserDefault.set(trimmed, forKey: HelixPlayNameKey)
        core.refresh()
    }

    private func sync() {
        state = core.state
        nearby = core.nearby
        tailscalePeers = core.tailscalePeers
        tailscaleConnected = core.tailscaleConnected
        tailscaleAddress = core.tailscaleAddress
        tailscaleName = core.tailscaleName
        port = core.port
        sessionName = core.sessionName
        members = core.members
        requests = core.requests
        status = core.status
        controlPing = core.controlPing?.intValue
        dataPing = core.dataPing?.intValue
        sessionGame = core.sessionGame
    }

    /// When a launch intent was last set, so the plain launch that follows doesn't replace it.
    private var intentSetAt = Date.distantPast

    /// The game opens hosting, or joining `peer` (HelixPlayTogetherGameWillStart picks this up).
    func prepareLaunch(_ game: HelixGame, join peer: HelixPlayPeer? = nil) {
        var intent: [String: Any] = ["app": game.key, "action": peer == nil ? "host" : "join", "at": Date().timeIntervalSince1970]
        if let peer {
            if peer.viaTailscale { intent["address"] = peer.address } else { intent["service"] = peer.address; intent["name"] = peer.name }
        }
        setIntent(intent)
    }

    /// The game opens joining `deviceID` as soon as that device hosts it.
    func prepareLaunch(_ game: HelixGame, followDevice deviceID: String, name: String) {
        setIntent(["app": game.key, "action": "join", "device": deviceID, "name": name, "at": Date().timeIntervalSince1970])
    }

    /// Any game launch from Helix: a Play Together game takes the session with it, so two copies never run side by
    /// side with their own sound.
    /// - Hosting in Helix: guests are told to follow, and the game opens hosting.
    /// - Joined in Helix: the game opens as a guest, joining the host as soon as it hosts the game.
    /// - Not in a session, and the last host joined is hosting this game nearby: it opens joining them.
    func prepareGameLaunch(_ game: HelixGame) {
        guard Self.enabled, Date().timeIntervalSince(intentSetAt) > 10,
              let support = game.playTogether, support.mode == "game" || support.mode == "lockstep" else { return }
        switch state {
        case .hosting where core.sessionGame == nil:
            core.follow(toGame: game.bundleId, name: game.name)
            prepareLaunch(game)
        case .joined where core.sessionGame == nil:
            if let host = core.lastHostDevice { prepareLaunch(game, followDevice: host, name: sessionName ?? "the host") }
        case .idle:
            if let host = core.lastHostDevice,
               let peer = everyone.first(where: { $0.deviceID == host && $0.hosting && $0.gameBundle == game.bundleId && $0.compatible }) {
                prepareLaunch(game, join: peer)
            }
        default: break
        }
    }

    private func setIntent(_ intent: [String: Any]) {
        intentSetAt = Date()
        UserDefaults.standard.set(intent, forKey: HelixPlayLaunchKey)
        LCUtils.appGroupUserDefault.set(intent, forKey: HelixPlayLaunchKey)
        // Leaving Helix: a session hosted in Helix itself would end with it.
        if state != .idle && state != .off { core.leave() }
    }

    /// One line about a peer, for lists.
    static func line(for peer: HelixPlayPeer) -> String {
        if !peer.compatible { return "On Helix \(peer.helixVersion) · you're on \(HelixPlayTogether.helixVersion)" }
        if peer.hosting {
            return "Hosting \(peer.game ?? "a session") · \(peer.joined) of \(max(2, peer.players))"
        }
        if let game = peer.game { return "Playing \(game)" }
        return "In Helix"
    }
}

/// What Join does for a peer, given what's installed here.
enum HelixPlayJoin {
    case inHelix                       // Helix's own test session, or a stream game (no game needed)
    case launch(HelixGame)             // open the same game, joining
    case needsGame(String)             // a lockstep game that isn't installed here

    static func plan(_ peer: HelixPlayPeer, games: [HelixGame]) -> HelixPlayJoin {
        guard peer.mode == "lockstep" || peer.mode == "game" else {
            // Stream games and test sessions: join from Helix.
            return .inHelix
        }
        if let bundle = peer.gameBundle, let game = games.first(where: { $0.bundleId == bundle }) { return .launch(game) }
        return .needsGame(peer.game ?? "the same game")
    }
}

// MARK: - Settings → Play Together

struct HelixPlayTogetherView: View {
    @State private var play = HelixPlay.shared
    @State private var enabled = HelixPlay.enabled
    @State private var name = UserDefaults.standard.string(forKey: HelixPlayNameKey) ?? ""
    @State private var address = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        Form {
            Section {
                Toggle("Play Together", isOn: Binding(get: { enabled }, set: { enabled = $0; play.setEnabled($0) }))
                    .tint(Helix.cream)
                    .helixFocusable("toggle.playTogether", .toggle(Binding(get: { enabled }, set: { enabled = $0; play.setEnabled($0) })))
                if enabled {
                    HStack {
                        Text("Your name").foregroundStyle(.white)
                        Spacer()
                        TextField(UIDevice.current.name, text: $name)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(.white.opacity(0.8))
                            .focused($nameFocused)
                            .submitLabel(.done)
                            .onSubmit { play.setName(name) }
                    }
                    .onChange(of: nameFocused) { _, focused in if !focused { play.setName(name) } }
                }
            } footer: {
                Text(enabled
                     ? "Others with Play Together on see you under Nearby, with the game you're playing. Games that support it can be hosted and joined; in other games, a test session checks the connection."
                     : "Play games together with friends nearby, or anywhere over Tailscale. When you turn this on, iOS asks to let Helix use your local network.")
            }
            .listRowBackground(Helix.panel)

            if enabled {
                sessionSection
                if !play.inSession && play.state != .joining {
                    peersSection(title: "Nearby", peers: play.nearby,
                                 empty: "No one nearby yet. They need Play Together on in Helix, on the same Wi-Fi or close by.")
                }
                tailscaleSection
            }
            logSection
        }
        .scrollContentBackground(.hidden)
        .onAppear {
            play.activate()
            play.core.refresh()   // look again for others whenever this opens
        }
    }

    @State private var logCopied = false

    private var logSection: some View {
        Section {
            ShareLink(item: HelixPlayLogFile(), preview: SharePreview("Helix Play Together log")) {
                Label("Share log", systemImage: "square.and.arrow.up").foregroundStyle(Helix.cream)
            }
            Button {
                UIPasteboard.general.string = HelixPlayTogetherLogText()
                logCopied = true
            } label: {
                Label(logCopied ? "Copied" : "Copy log", systemImage: "doc.on.doc").foregroundStyle(Helix.cream)
            }
            Button(role: .destructive) {
                HelixPlayTogetherClearLog()
                logCopied = false
            } label: {
                Label("Clear log", systemImage: "trash").foregroundStyle(.red)
            }
        } header: {
            Text("Log")
        } footer: {
            Text("What Play Together did, in Helix and in games: finding others, joining, pings and how much data went each way. Clear it before a test, then share it to iCloud or paste it in a message.")
        }
        .listRowBackground(Helix.panel)
    }

    @ViewBuilder
    private var sessionSection: some View {
        Section {
            switch play.state {
            case .hosting, .joined:
                Text(play.sessionName ?? "Session").foregroundStyle(.white)
                ForEach(play.members, id: \.player) { member in
                    HStack {
                        Text(member.isMe ? "\(member.name) (you)" : member.name).foregroundStyle(.white)
                        Spacer()
                        Text(member.player == 0 ? "Host" : "Player \(member.player + 1)").foregroundStyle(.white.opacity(0.45))
                    }
                }
                ForEach(play.requests, id: \.requestID) { request in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(request.name).foregroundStyle(.white)
                            Text("Wants to join").font(.caption).foregroundStyle(.white.opacity(0.5))
                        }
                        Spacer()
                        Button("Decline") { play.core.declineRequest(request.requestID) }.foregroundStyle(.white.opacity(0.7))
                        Button("Accept") { play.core.acceptRequest(request.requestID) }.fontWeight(.semibold).foregroundStyle(Helix.cream)
                    }
                    .buttonStyle(.borderless)
                }
                Button {
                    play.core.sendPing()
                } label: {
                    HStack {
                        Text("Send test ping").foregroundStyle(Helix.cream)
                        Spacer()
                        Text(pingText).font(.subheadline).foregroundStyle(.white.opacity(0.5))
                    }
                }
                Button(play.state == .hosting ? "End session" : "Leave", role: .destructive) { play.core.leave() }
            case .joining:
                HStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text(play.status ?? "Asking to join…").foregroundStyle(.white.opacity(0.8))
                }
                Button("Cancel", role: .destructive) { play.core.leave() }
            default:
                Button {
                    play.core.hostGame(nil, bundle: nil, mode: nil, players: 4)
                } label: {
                    Label("Host a test session", systemImage: "antenna.radiowaves.left.and.right").foregroundStyle(Helix.cream)
                }
            }
        } header: {
            Text("Session")
        } footer: {
            if play.state == .idle || play.state == .off {
                if let status = play.status, play.state == .idle { Text(status).foregroundStyle(.white.opacity(0.8)) }
                Text("To play a game together, hold it in the Library and choose Host Play Together, or start hosting from the Helix bar in the game. A test session from here checks that two devices can reach each other.")
            } else if let status = play.status {
                Text(status)
            }
        }
        .listRowBackground(Helix.panel)
    }

    private var pingText: String {
        guard play.controlPing != nil || play.dataPing != nil else { return "Control and data" }
        return "Control \(play.controlPing.map { "\($0) ms" } ?? "–") · Data \(play.dataPing.map { "\($0) ms" } ?? "–")"
    }

    private func peersSection(title: String, peers: [HelixPlayPeer], empty: String) -> some View {
        Section {
            if peers.isEmpty {
                Text(empty).font(.subheadline).foregroundStyle(.white.opacity(0.5))
            }
            ForEach(peers, id: \.peerID) { peer in
                HelixPlayPeerRow(peer: peer)
            }
        } header: {
            Text(title)
        }
        .listRowBackground(Helix.panel)
    }

    @ViewBuilder
    private var tailscaleSection: some View {
        Section {
            HStack(spacing: 10) {
                Circle().fill(play.tailscaleConnected ? Helix.ready : Color.white.opacity(0.3)).frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 2) {
                    Text(play.tailscaleConnected ? "Tailscale connected" : "Tailscale off").foregroundStyle(.white)
                    if let name = play.tailscaleJoinName {
                        Text("Friends join you with \(name)").font(.caption).foregroundStyle(.white.opacity(0.55)).textSelection(.enabled)
                    }
                }
                Spacer()
                if !play.tailscaleConnected {
                    Button("Open") {
                        UIApplication.shared.open(URL(string: "tailscale://")!) { opened in
                            if !opened { UIApplication.shared.open(URL(string: "https://apps.apple.com/app/id1470499037")!) }
                        }
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Helix.cream).buttonStyle(.borderless)
                }
            }
            if !play.inSession && play.state != .joining {
                ForEach(play.tailscalePeers, id: \.peerID) { peer in
                    HelixPlayPeerRow(peer: peer)
                        .swipeActions { Button("Forget", role: .destructive) { play.core.forgetTailscaleAddress(peer.address) } }
                }
                HStack {
                    TextField("Name or 100.x address", text: $address)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .submitLabel(.join)
                        .onSubmit(joinAddress)
                    Button("Join", action: joinAddress)
                        .fontWeight(.semibold).foregroundStyle(Helix.cream).buttonStyle(.borderless)
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        } header: {
            Text("Tailscale")
        } footer: {
            Text("Play with friends on other networks: both turn on the Tailscale app (free) on the same tailnet, then one joins the other by their Tailscale name or 100.x address. Helix remembers who you've joined and lists them here when they're online.")
        }
        .listRowBackground(Helix.panel)
    }

    private func joinAddress() {
        let text = address.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        play.core.joinAddress(text)
        address = ""
    }
}

/// A peer in a list: name, what it's doing, and Join when it's hosting.
struct HelixPlayPeerRow: View {
    let peer: HelixPlayPeer
    var onJoin: ((HelixPlayPeer) -> Void)? = nil
    private var play: HelixPlay { .shared }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: peer.viaTailscale ? "network" : "wifi")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.6)).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(peer.name).foregroundStyle(.white).lineLimit(1)
                Text(HelixPlay.line(for: peer)).font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(2)
            }
            Spacer()
            if peer.hosting {
                Button("Join") { play.joinOrExplain(peer) { if let onJoin { onJoin($0) } else { play.core.join($0) } } }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Helix.cream).buttonStyle(.borderless)
            }
        }
        .frame(minHeight: 44)
    }
}

// MARK: - Library: Nearby and Tailscale

/// On the Library (portrait): who's around, with Join for those hosting. Only when Play Together is on and
/// there's someone to show or a session going.
struct HelixPlayShelf: View {
    let onJoin: (HelixPlayPeer) -> Void
    let onOpen: () -> Void
    private var play: HelixPlay { .shared }

    var body: some View {
        if HelixPlay.enabled && (!play.everyone.isEmpty || play.inSession) {
            VStack(alignment: .leading, spacing: 10) {
                Button(action: onOpen) {
                    HStack(spacing: 6) {
                        Helix.caption(play.inSession ? "Play Together" : (play.tailscalePeers.isEmpty ? "Nearby" : play.nearby.isEmpty ? "Tailscale" : "Nearby · Tailscale"))
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.45))
                    }
                    .padding(.horizontal, 18).contentShape(Rectangle())
                }
                .buttonStyle(HelixPlainStyle())
                VStack(spacing: 0) {
                    if play.inSession {
                        row(icon: "person.2.fill", title: play.sessionName ?? "Session",
                            detail: play.members.map(\.name).joined(separator: ", "), button: "Open") { onOpen() }
                    } else {
                        ForEach(play.everyone.prefix(4), id: \.peerID) { peer in
                            row(icon: peer.viaTailscale ? "network" : "wifi", title: peer.game.map { "\(peer.name) is playing \($0)" } ?? "\(peer.name) is in Helix",
                                detail: peer.compatible ? (peer.hosting ? "Hosting · \(peer.joined) of \(max(2, peer.players))" : nil) : HelixPlay.line(for: peer),
                                button: peer.hosting ? "Join" : nil) { play.joinOrExplain(peer, join: onJoin) }
                        }
                    }
                }
                .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.1)))
                .padding(.horizontal, 18)
            }
        }
    }

    private func row(icon: String, title: String, detail: String?, button: String?, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.6)).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                if let detail { Text(detail).font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1) }
            }
            Spacer()
            if let button {
                Button(button, action: action)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Helix.ink)
                    .padding(.horizontal, 14).frame(height: 30)
                    .background(Helix.cream, in: Capsule())
                    .buttonStyle(HelixPressStyle())
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 54)
    }
}

// MARK: - Accept / Decline in Helix

/// When hosting from Helix: someone asked to join.
struct HelixPlayRequestAlert: ViewModifier {
    @State private var play = HelixPlay.shared

    func body(content: Content) -> some View {
        let request = play.requests.first
        content.alert("\(request?.name ?? "Someone") wants to join", isPresented: Binding(
            get: { request != nil && play.state == .hosting },
            set: { _ in }
        )) {
            Button("Accept") { if let request { play.core.acceptRequest(request.requestID) } }
            Button("Decline", role: .cancel) { if let request { play.core.declineRequest(request.requestID) } }
        } message: {
            Text("Helix \(request?.helixVersion ?? "") · \(play.sessionName ?? "Play Together")")
        }
    }
}

/// A join that can't work because the two Helix builds differ (either side).
struct HelixPlayVersionAlert: ViewModifier {
    @State private var play = HelixPlay.shared

    func body(content: Content) -> some View {
        let info = play.versionMismatch
        let name = info?["name"] ?? "The other player"
        content.alert(info?["role"] == "host" ? "\(name) couldn't join" : "Different Helix versions", isPresented: Binding(
            get: { info != nil },
            set: { if !$0 { play.versionMismatch = nil } }
        )) {
            Button("OK", role: .cancel) { play.versionMismatch = nil }
        } message: {
            Text(HelixPlayVersionMessage(name, info?["theirs"] ?? "", info?["mine"] ?? HelixPlayTogether.helixVersion))
        }
    }
}

/// The Play Together log as a text file, written when it's shared.
struct HelixPlayLogFile: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { _ in
            let stamp = Date().formatted(.iso8601.year().month().day().dateSeparator(.dash).time(includingFractionalSeconds: false).timeSeparator(.omitted))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Helix Play Together log \(stamp).txt")
            try HelixPlayTogetherLogText().write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}

/// Nearby on the iPad's cover flow (landscape), where the portrait shelf has no room: one compact card.
struct HelixPlayPill: View {
    let onJoin: (HelixPlayPeer) -> Void
    let onOpen: () -> Void
    private var play: HelixPlay { .shared }

    var body: some View {
        if HelixPlay.enabled && (!play.everyone.isEmpty || play.inSession) {
            let peers = play.everyone.sorted { $0.hosting && !$1.hosting }
            HStack(spacing: 12) {
                Image(systemName: play.inSession ? "person.2.fill" : "wifi")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                VStack(alignment: .leading, spacing: 2) {
                    if play.inSession {
                        Text(play.sessionName ?? "Play Together").font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                        Text(play.members.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    } else if let peer = peers.first {
                        Text(peer.game.map { "\(peer.name) is playing \($0)" } ?? "\(peer.name) is in Helix")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                        Text([peer.hosting ? "Hosting · \(peer.joined) of \(max(2, peer.players))" : nil,
                              peers.count > 1 ? "\(peers.count - 1) more nearby" : nil].compactMap { $0 }.joined(separator: " · ").ifEmpty("Nearby"))
                            .font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                }
                if !play.inSession, let peer = peers.first, peer.hosting {
                    Button("Join") { play.joinOrExplain(peer, join: onJoin) }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Helix.ink)
                        .padding(.horizontal, 14).frame(height: 30).background(Helix.cream, in: Capsule())
                        .buttonStyle(HelixPressStyle())
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: 380, alignment: .leading)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.1)))
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
        }
    }
}

private extension String {
    func ifEmpty(_ other: String) -> String { isEmpty ? other : self }
}
