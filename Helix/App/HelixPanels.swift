//
//  HelixPanels.swift
//  Helix
//
//  Card contents: Setup and health, Device, and the launch log list.
//

import SwiftUI

private func panelBackground() -> some View {
    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.06))
}

// MARK: - Setup and health

struct HelixHealthView: View {
    @ObservedObject private var health = HelixHealth.shared
    @ObservedObject private var log = HelixLaunchLog.shared
    @State private var copied = false
    @State private var sharing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: health.checks.isEmpty ? "hourglass" : health.overall.icon)
                        .font(.system(size: 22)).foregroundStyle(health.checks.isEmpty ? .white.opacity(0.6) : health.overall.color)
                    Text(health.summary).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    Spacer()
                    if health.running { ProgressView().tint(Helix.cream) }
                }
                .padding(.bottom, 2)

                if let note = health.migrationNote {
                    Label(note, systemImage: "arrow.triangle.2.circlepath")
                        .font(.footnote).foregroundStyle(Helix.ready)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(panelBackground())
                }

                ForEach(health.checks) { check in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: check.status.icon).foregroundStyle(check.status.color).font(.system(size: 18)).padding(.top, 1)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(check.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            Text(check.detail).font(.footnote).foregroundStyle(.white.opacity(0.66)).fixedSize(horizontal: false, vertical: true)
                            if let fix = check.fix {
                                Button { fix.perform() } label: {
                                    Text(fix.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Helix.ink)
                                        .padding(.horizontal, 14).frame(height: 30).background(Helix.cream, in: Capsule())
                                }
                                .buttonStyle(HelixPressStyle())
                                .padding(.top, 3)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .background(panelBackground())
                }

                HStack(spacing: 10) {
                    pill("arrow.clockwise", String(localized: "Check again")) { Task { await health.run() } }
                    pill("square.and.arrow.up", String(localized: "Share report")) {
                        Task { if let url = await health.reportFile() { HelixBackup.share(url) } }
                    }
                    pill(copied ? "checkmark" : "doc.on.doc", copied ? String(localized: "Copied") : String(localized: "Copy")) {
                        Task {
                            UIPasteboard.general.string = await health.diagnostics()
                            copied = true
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    }
                }
                .padding(.top, 4)
                Text("Diagnostics list your iOS and Helix versions, which checks pass, and recent launches. They leave out your team ID, device ID and Apple ID, so they're safe to paste into a bug report.")
                    .font(.caption2).foregroundStyle(.white.opacity(0.45))

                if !log.entries.isEmpty {
                    Helix.caption(String(localized: "Recent launches")).padding(.top, 10)
                    HelixLaunchRows(entries: Array(log.entries.prefix(8)), showApp: true)
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 40)
        }
        .task { await health.run() }
    }

    private func pill(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 14).frame(height: 36).background(.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(HelixPressStyle())
    }
}

// MARK: - Launch log rows

struct HelixLaunchRows: View {
    let entries: [HelixLaunchEntry]
    var showApp = false

    var body: some View {
        VStack(spacing: 10) {
            ForEach(entries) { e in
                let issue = e.message.map { HelixExplain.issue(for: $0) }
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Image(systemName: e.ok ? "play.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(e.ok ? Helix.ready : .red)
                        Text(showApp ? e.appName : (e.ok ? String(localized: "Started") : String(localized: "Couldn't open")))
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        Spacer()
                        Text(DateFormatter.localizedString(from: e.date, dateStyle: .short, timeStyle: .short))
                            .font(.caption2).foregroundStyle(.white.opacity(0.45))
                    }
                    Text((e.mode == "multitask" ? String(localized: "Multitask window") : String(localized: "Full screen")) + (e.jit ? " · JIT" : "") + (e.ok ? "" : " · " + String(localized: "failed")))
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                    if let issue {
                        Text(issue.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.orange)
                        Text(issue.advice).font(.footnote).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
                        if let fix = issue.fix {
                            Button { fix.perform() } label: {
                                Text(fix.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Helix.ink)
                                    .padding(.horizontal, 12).frame(height: 28).background(Helix.cream, in: Capsule())
                            }
                            .buttonStyle(HelixPressStyle())
                        }
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(panelBackground())
            }
        }
    }
}

// MARK: - Device

struct HelixDeviceView: View {
    @State private var tick = 0
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        let _ = tick
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section(String(localized: "This device"), [
                    (String(localized: "Model"), HelixDevice.model),
                    (String(localized: "Memory (RAM)"), HelixDevice.bytes(HelixDevice.ramBytes)),
                    (String(localized: "Available to Helix now"), HelixDevice.bytes(HelixDevice.availableBytes)),
                    (String(localized: "Temperature"), HelixDevice.thermal),
                    (String(localized: "Battery"), HelixDevice.batteryText()),
                    (String(localized: "Low Power Mode"), HelixDevice.lowPower ? String(localized: "On") : String(localized: "Off")),
                ])

                headroom

                VStack(alignment: .leading, spacing: 8) {
                    Helix.caption(String(localized: "Memory permissions"))
                    VStack(spacing: 0) {
                        ForEach(Array(HelixDevice.memoryEntitlements.enumerated()), id: \.offset) { i, item in
                            if i > 0 { Divider().overlay(.white.opacity(0.08)) }
                            let value = HelixDevice.entitlement(item.0)
                            HStack {
                                Text(item.1).foregroundStyle(.white)
                                Spacer()
                                Text(value == true ? String(localized: "Granted") : String(localized: "Not granted"))
                                    .foregroundStyle(value == true ? Helix.ready : .white.opacity(0.5))
                            }
                            .font(.system(size: 15))
                            .padding(.horizontal, 16).frame(minHeight: 50)
                        }
                    }
                    .background(panelBackground())
                    Text("Helix asks for the increased memory limit. Whether iOS grants it depends on how SideStore signed this install. Apps running inside Helix share its limit. The figure above is what iOS will let Helix use right now, and it's the one that counts.")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                    if HelixDevice.entitlement("com.apple.developer.kernel.increased-memory-limit") != true {
                        Text("To try for more: in SideStore, open the App IDs page, find Helix, add the Increased Memory Limit capability, then reinstall Helix. A free Apple ID may not be allowed to add it.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 40)
        }
        .onReceive(timer) { _ in tick += 1 }
    }

    /// How much of this device's memory Helix can still use. Low headroom is what usually kills an emulator.
    private var headroom: some View {
        let ram = Double(max(HelixDevice.ramBytes, 1))
        let free = Double(HelixDevice.availableBytes)
        let share = min(1, max(0, free / ram))
        let tone: Color = free < 800_000_000 ? .red : (free < 1_800_000_000 ? .orange : Helix.ready)
        return VStack(alignment: .leading, spacing: 8) {
            Helix.caption(String(localized: "Memory headroom"))
            VStack(alignment: .leading, spacing: 10) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.1))
                        Capsule().fill(tone).frame(width: max(8, g.size.width * share))
                    }
                }
                .frame(height: 10)
                Text(free < 800_000_000 ? String(localized: "Very low. Close other apps before starting anything heavy.")
                     : free < 1_800_000_000 ? String(localized: "Getting tight. Heavy emulators may be closed by iOS.")
                     : String(localized: "Plenty of room."))
                    .font(.footnote).foregroundStyle(.white.opacity(0.7))
            }
            .padding(16)
            .background(panelBackground())
        }
    }

    private func section(_ title: String, _ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Helix.caption(title)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    if i > 0 { Divider().overlay(.white.opacity(0.08)) }
                    HStack {
                        Text(row.0).foregroundStyle(.white)
                        Spacer()
                        Text(row.1).foregroundStyle(.white.opacity(0.65))
                    }
                    .font(.system(size: 15))
                    .padding(.horizontal, 16).frame(minHeight: 50)
                }
            }
            .background(panelBackground())
        }
    }
}
