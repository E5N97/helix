//
//  HelixHubRootView.swift
//  HelixHub
//
//  HelixHub's whole interface: the top bar with the bubble back to Helix, three sections, and one status banner.
//  LaunchViewController shows this instead of SideStore's tab bar (one hook, see HELIXHUB.md).
//

import SwiftUI

enum HelixHubRoot {
    @MainActor
    static func makeController() -> UIViewController {
        let host = HelixHubHostingController(rootView: HelixHubRootView(model: .shared))
        host.view.backgroundColor = .clear
        HelixHubModel.shared.presenter = host
        HelixHubModel.shared.start()
        HelixHubHost.startHidingLiveContainerOverlays()
        return host
    }

    @MainActor
    static func makeSplash(_ viewModel: SplashViewModel) -> UIViewController {
        let host = UIHostingController(rootView: HelixHubSplashView(viewModel: viewModel))
        host.view.backgroundColor = .clear
        return host
    }
}

final class HelixHubHostingController<Content: View>: UIHostingController<Content> {
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    // A hardware keyboard drives HelixHubFocus. Keys reach here only when nothing in front (a text field) took them,
    // so the screen stays first responder whenever no text field is being typed in.
    override var canBecomeFirstResponder: Bool { true }

    private var editingObservers: [NSObjectProtocol] = []

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
        guard editingObservers.isEmpty else { return }
        for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification] {
            editingObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self, self.view.window != nil, self.presentedViewController == nil else { return }
                    self.becomeFirstResponder()
                }
            })
        }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !HelixHubFocus.shared.keyboard(presses, down: true) { super.pressesBegan(presses, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !HelixHubFocus.shared.keyboard(presses, down: false) { super.pressesEnded(presses, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        _ = HelixHubFocus.shared.keyboard(presses, down: false)
        super.pressesCancelled(presses, with: event)
    }
}

enum HelixHubSection: String, CaseIterable, Identifiable {
    case home, apps, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: String(localized: "Home")
        case .apps: String(localized: "Apps")
        case .settings: String(localized: "Settings")
        }
    }
}

struct HelixHubRootView: View {
    @ObservedObject var model: HelixHubModel
    @ObservedObject private var appearance = HelixHubAppearance.shared
    @ObservedObject private var doctor = HelixHubDoctor.shared
    @State private var section: HelixHubSection = .home

    var body: some View {
        ZStack {
            // A change of colours in Settings redraws each part (keeping the page where it's scrolled to).
            HelixHubStainedBackdrop().id(appearance.revision)
            VStack(spacing: 0) {
                HelixHubTopBar(section: $section)
                    .id(appearance.revision)
                    .padding(.top, 6)
                ScrollView(showsIndicators: false) {
                    Group {
                        switch section {
                        case .home: HelixHubHomeView(model: model, section: $section)
                        case .apps: HelixHubAppsView(model: model)
                        case .settings: HelixHubSettingsView(model: model)
                        }
                    }
                    .id("\(section.rawValue)-\(appearance.revision)")
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 14)), removal: .opacity))
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 18)
                    .padding(.top, 18)
                    .padding(.bottom, 130)
                }
            }
            VStack(spacing: 10) {
                Spacer()
                HelixHubFocusHints()
                if doctor.isVisible {
                    HelixHubDoctorPanel(doctor: doctor)
                        .transition(.move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom)))
                } else {
                    HelixHubBanner(model: model)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
            .frame(maxWidth: 640)
            .id(appearance.revision)
            .animation(.spring(response: 0.45, dampingFraction: 0.85), value: doctor.isVisible)
        }
        .environment(\.helixHubGlass, appearance.liquidGlass)
        .animation(.easeInOut(duration: 0.35), value: appearance.liquidGlass)
        .preferredColorScheme(.dark)
        .tint(HH.accent)
        .onAppear {
            let focus = HelixHubFocus.shared
            focus.start()
            focus.switchSection = { step in
                let all = HelixHubSection.allCases
                guard let i = all.firstIndex(of: section) else { return }
                let next = all[(i + step + all.count) % all.count]
                UISelectionFeedbackGenerator().selectionChanged()
                withAnimation(.spring(response: 0.4, dampingFraction: 0.78)) { section = next }
            }
            focus.goBackOnRoot = {
                if case .idle = model.phase {
                    if section != .home { withAnimation(.spring(response: 0.4, dampingFraction: 0.78)) { section = .home } }
                } else {
                    withAnimation { model.dismissMessage() }
                }
            }
        }
        .onChange(of: section) { _ in HelixHubFocus.shared.reset() }
        .fileImporter(isPresented: $model.showsPairingPicker, allowedContentTypes: HelixHubModel.pairingFileTypes) { result in
            if case .success(let url) = result { model.importPairingFile(from: url) }
        }
    }
}

struct HelixHubTopBar: View {
    @Binding var section: HelixHubSection
    @Namespace private var pill
    /// A finger is on the bar: the pill grows into a lens over the option under it.
    @State private var pressing = false
    /// The option under the finger while it slides along the bar.
    @State private var hovered: HelixHubSection?
    @State private var frames: [HelixHubSection: CGRect] = [:]

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text("HELIXHUB")
                    .font(.system(size: 15, weight: .heavy)).tracking(3)
                    .foregroundStyle(HH.accent)
                    .shadow(color: HH.accent.opacity(0.35), radius: 8)
                Spacer()
                HelixHubSwitchBubble()
            }
            .frame(minHeight: 38)
            HelixHubGlassGroup(spacing: 10) {
                HStack(spacing: 2) {
                    ForEach(HelixHubSection.allCases) { item in
                        let lit = (hovered ?? section) == item
                        Text(item.title)
                            .font(.system(size: 14, weight: lit ? .bold : .medium))
                            .foregroundStyle(lit ? .white : .white.opacity(0.6))
                            .scaleEffect(pressing && lit ? 1.14 : 1)
                            .frame(maxWidth: .infinity, minHeight: 31)
                            .background {
                                if lit {
                                    Capsule()
                                        .fill(LinearGradient(colors: [HH.accent.opacity(pressing ? 0.28 : 0.42), HelixHubStained.amethyst.opacity(pressing ? 0.22 : 0.32)],
                                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                                        .overlay(Capsule().strokeBorder(.white.opacity(pressing ? 0.45 : 0.25), lineWidth: pressing ? 1.2 : 1))
                                        .shadow(color: HH.accent.opacity(0.35), radius: pressing ? 12 : 8)
                                        .matchedGeometryEffect(id: "pill", in: pill)
                                        .scaleEffect(x: pressing ? 1.1 : 1, y: pressing ? 1.32 : 1)
                                }
                            }
                            .background(GeometryReader { g in
                                Color.clear.preference(key: HelixHubTabFrames.self, value: [item: g.frame(in: .named("helixHubTabs"))])
                            })
                            .accessibilityElement()
                            .accessibilityLabel(Text(item.title))
                            .accessibilityAddTraits(section == item ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { select(item) }
                            .helixHubFocusable("helixhub.tab." + item.rawValue) { select(item) }
                    }
                }
                .padding(3)
                .coordinateSpace(name: "helixHubTabs")
                .onPreferenceChange(HelixHubTabFrames.self) { frames = $0 }
                .contentShape(Capsule())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named("helixHubTabs"))
                        .onChanged { value in
                            if !pressing { withAnimation(.spring(response: 0.28, dampingFraction: 0.68)) { pressing = true } }
                            let under = frames.min { abs($0.value.midX - value.location.x) < abs($1.value.midX - value.location.x) }?.key
                            if let under, under != hovered {
                                if hovered != nil { UISelectionFeedbackGenerator().selectionChanged() }
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { hovered = under }
                            }
                        }
                        .onEnded { _ in
                            let target = hovered
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.72)) { pressing = false; hovered = nil }
                            if let target { select(target) }
                        }
                )
                .helixHubGlass(Capsule())
            }
        }
        .padding(.horizontal, 18)
    }

    private func select(_ item: HelixHubSection) {
        guard section != item else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.78)) { section = item }
    }
}

/// Where each section sits in the top bar, so a finger sliding along it lands on the right one.
private struct HelixHubTabFrames: PreferenceKey {
    static var defaultValue: [HelixHubSection: CGRect] = [:]
    static func reduce(value: inout [HelixHubSection: CGRect], nextValue: () -> [HelixHubSection: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// The bubble that goes back to Helix. Helix has the matching one that opens HelixHub.
struct HelixHubSwitchBubble: View {
    @State private var tapped = 0

    var body: some View {
        SwiftUI.Button {
            tapped += 1
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            HelixHubHost.returnToHelix()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "gamecontroller.fill").font(.system(size: 13, weight: .bold)).helixHubBounce(tapped)
                Text("Helix").font(.system(size: 14, weight: .bold))
            }
            .foregroundStyle(HH.ink)
            .padding(.horizontal, 14).frame(height: 38)
            .contentShape(Capsule())
            .helixHubGlass(Capsule(), tint: HH.accent, interactive: true, prominent: true)
            .shadow(color: HH.accent.opacity(0.4), radius: 10)
        }
        .buttonStyle(HelixHubPressStyle())
        .accessibilityLabel(Text("Back to Helix"))
    }
}

/// The helper at work, kept slim: one line with a dot per check, and a row only for what needs you.
struct HelixHubDoctorPanel: View {
    @ObservedObject var doctor: HelixHubDoctor

    private var problems: [HelixHubDoctor.Step] {
        doctor.steps.filter { if case .needsYou = $0.state { return true }; if case .failed = $0.state { return true }; return false }
    }

    var body: some View {
        let compact = problems.isEmpty
        let content = VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: header.icon).font(.system(size: 14, weight: .bold)).foregroundStyle(header.tint)
                    .helixHubBounce(doctor.isRunning)
                Text(header.title).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .id(header.title).transition(.opacity)
                Spacer(minLength: 4)
                HStack(spacing: 3) {
                    ForEach(doctor.steps) { step in dot(step) }
                }
                if !doctor.isRunning {
                    SwiftUI.Button { withAnimation { doctor.hide() } } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.6))
                            .frame(width: 22, height: 22)
                    }
                    .accessibilityLabel(Text("Close"))
                }
            }
            ForEach(problems) { step in
                HelixHubDoctorRow(step: step)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, compact ? 9 : 12)

        Group {
            if compact {
                content.helixHubGlass(Capsule(), tint: header.tint)
            } else {
                content.helixHubGlass(RoundedRectangle(cornerRadius: 20, style: .continuous), tint: header.tint)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: doctor.steps)
    }

    private var header: (title: String, icon: String, tint: Color) {
        if doctor.isRunning {
            let current = doctor.steps.first { $0.state == .checking }?.check.title
            return (current.map { String(localized: "Checking · \($0)") } ?? String(localized: "Checking…"), "wand.and.stars", HelixHubStained.teal)
        }
        if problems.contains(where: { if case .failed = $0.state { return true }; return false }) {
            return (String(localized: "Something's wrong"), "xmark.circle.fill", HH.danger)
        }
        if !problems.isEmpty { return (String(localized: "One thing needs you"), "hand.point.up.left.fill", HH.warning) }
        let fixed = doctor.steps.filter { if case .fixed = $0.state { return true }; return false }.count
        if fixed > 0 { return (fixed == 1 ? String(localized: "Fixed 1 thing") : String(localized: "Fixed \(fixed) things"), "wrench.and.screwdriver.fill", HelixHubStained.teal) }
        return (String(localized: "Everything works"), "checkmark.circle.fill", HH.ready)
    }

    /// One small dot per check: grey while waiting, spinning while checked, then green, teal (fixed), amber or red.
    private func dot(_ step: HelixHubDoctor.Step) -> some View {
        ZStack {
            switch step.state {
            case .waiting: Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1.2)
            case .checking: ProgressView().scaleEffect(0.45).tint(.white)
            case .ok: Circle().fill(HH.ready)
            case .fixed: Circle().fill(HelixHubStained.teal)
            case .needsYou: Circle().fill(HH.warning)
            case .failed: Circle().fill(HH.danger)
            }
        }
        .frame(width: 9, height: 9)
        .frame(width: 12, height: 14)
        .accessibilityLabel(Text(step.check.title))
    }
}

struct HelixHubDoctorRow: View {
    let step: HelixHubDoctor.Step

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                switch step.state {
                case .waiting: Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1.5)
                case .checking: ProgressView().scaleEffect(0.75).tint(.white)
                case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(HH.ready)
                case .fixed: Image(systemName: "wrench.and.screwdriver.fill").foregroundStyle(HelixHubStained.teal)
                case .needsYou: Image(systemName: "hand.point.up.left.fill").foregroundStyle(HH.warning)
                case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(HH.danger)
                }
            }
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 20, height: 20)
            .transition(.scale.combined(with: .opacity))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: step.check.icon).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                    Text(step.check.title).font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(step.state == .waiting ? .white.opacity(0.45) : .white)
                }
                if let detail {
                    Text(detail).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.62))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var detail: String? {
        switch step.state {
        case .ok(let text): text
        case .fixed(let text): text
        case .needsYou(_, let text): text
        case .failed(let text): text
        default: nil
        }
    }
}

/// One line at the bottom for what just happened: progress, success, or a problem with its one fix.
struct HelixHubBanner: View {
    @ObservedObject var model: HelixHubModel
    @ObservedObject private var doctor = HelixHubDoctor.shared

    var body: some View {
        Group {
            switch model.phase {
            case .idle:
                EmptyView()
            case .working(let text):
                bar(icon: nil, tint: HelixHubStained.teal, title: workingText(text), message: nil) {
                    if let progress = model.progress, progress > 0 {
                        ProgressView(value: progress).tint(HH.accent)
                            .animation(.easeInOut(duration: 0.3), value: progress)
                    }
                }
            case .done(let text):
                bar(icon: "checkmark.circle.fill", tint: HH.ready, title: text, message: nil) { EmptyView() }
                    .task(id: text) {
                        try? await Task.sleep(nanoseconds: 2_800_000_000)
                        if case .done(let current) = model.phase, current == text {
                            withAnimation { model.dismissMessage() }
                        }
                    }
            case .failed(let message):
                bar(icon: "exclamationmark.triangle.fill", tint: HH.warning, title: message.title, message: message.message) {
                    HStack(spacing: 10) {
                        fixButton(for: message.fix)
                        HelixHubSecondaryButton(title: String(localized: "Copy details"), icon: "doc.on.doc") { model.copyDetails() }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: model.phase)
    }

    /// While the helper checks things before starting, say what it's looking at.
    private func workingText(_ text: String) -> String {
        guard doctor.isRunning, let current = doctor.steps.first(where: { $0.state == .checking }) else { return text }
        return String(localized: "Checking \(current.check.title.lowercased())…")
    }

    @ViewBuilder
    private func fixButton(for fix: HelixHubMessage.Fix) -> some View {
        switch fix {
        case .signIn: HelixHubSecondaryButton(title: String(localized: "Sign in"), icon: "person.crop.circle", tint: HH.accent) { model.signIn() }
        case .choosePairingFile: HelixHubSecondaryButton(title: String(localized: "Choose file"), icon: "doc.badge.plus", tint: HH.accent) { model.showsPairingPicker = true }
        case .tryAgain: HelixHubSecondaryButton(title: String(localized: "Let HelixHub fix it"), icon: "wand.and.stars", tint: HelixHubStained.teal) { model.runHelper() }
        case .turnOnVPN:
            HelixHubSecondaryButton(title: String(localized: "Connect VPN"), icon: "network.badge.shield.half.filled", tint: HelixHubStained.teal) {
                Task { if await model.presentVPNSetup() { model.dismissMessage() } }
            }
        case .none: EmptyView()
        }
    }

    /// Slim: a one-line capsule for progress and "done", a small card only when there's more to say or a fix to offer.
    @ViewBuilder
    private func bar<Extra: View>(icon: String?, tint: Color, title: String, message: String?, @ViewBuilder extra: () -> Extra) -> some View {
        let compact = message == nil
        let content = VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: compact ? .center : .top, spacing: 9) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
                        .helixHubBounce(title)
                } else {
                    ProgressView().scaleEffect(0.8).tint(tint).frame(width: 16, height: 16)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .lineLimit(compact ? 1 : nil).minimumScaleFactor(0.85)
                    if let message {
                        Text(message).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.7))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !compact { Spacer(minLength: 0) }
                if case .working = model.phase {} else {
                    SwiftUI.Button { withAnimation { model.dismissMessage() } } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.6))
                            .frame(width: 22, height: 22)
                    }
                    .accessibilityLabel(Text("Close"))
                }
            }
            extra()
        }
        .padding(.horizontal, 14).padding(.vertical, compact ? 9 : 12)
        let working: Bool = { if case .working = model.phase { true } else { false } }()

        Group {
            if compact {
                content.helixHubGlass(Capsule(), tint: tint)
            } else {
                content.helixHubGlass(RoundedRectangle(cornerRadius: 20, style: .continuous), tint: tint)
            }
        }
        .modifier(HelixHubPulse(active: working, color: tint))
        .transition(.move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.95, anchor: .bottom)))
    }
}

struct HelixHubSplashView: View {
    @ObservedObject var viewModel: SplashViewModel

    var body: some View {
        ZStack {
            HelixHubStainedBackdrop()
            VStack(spacing: 14) {
                Text("HELIXHUB")
                    .font(.system(size: 26, weight: .heavy)).tracking(5)
                    .foregroundStyle(HH.accent)
                    .shadow(color: HH.accent.opacity(0.4), radius: 12)
                Text(viewModel.status.isEmpty ? " " : viewModel.status)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .animation(.easeInOut, value: viewModel.status)
            }
        }
        .environment(\.helixHubGlass, HelixHubHost.liquidGlass)
        .preferredColorScheme(.dark)
    }
}
