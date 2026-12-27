//
//  HelixRootView.swift (Helix's root screen; LCTabView.swift stays as upstream)
//  LiveContainerSwiftUI
//
//  Created by s s on 2024/8/21.
//

import Foundation
import SwiftUI
import HelixCore

struct HelixRootView: View {
    @State var errorShow = false
    @State var crashReportShow = false
    @State var errorInfo = ""
    
    @EnvironmentObject var sharedModel : SharedModel
    @EnvironmentObject var sceneDelegate: SceneDelegate
    @State var shouldToggleMainWindowOpen = false
    @Environment(\.scenePhase) var scenePhase
    @StateObject var downloadHelper = DownloadHelper()

    let pub = NotificationCenter.default.publisher(for: UIScene.didDisconnectNotification)
    
    private func helixPage<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack(alignment: .top) {
            content()
                .contentMargins(.top, 128, for: .scrollContent)
                .ignoresSafeArea(edges: .top)
            HelixTopBar(tab: $sharedModel.selectedTab) { EmptyView() }
                .padding(.bottom, 16)
                .background {
                    // Content scrolls under the header, so it needs a soft backing to read.
                    LinearGradient(stops: [.init(color: Helix.ink.opacity(0.92), location: 0), .init(color: Helix.ink.opacity(0.7), location: 0.75),
                                           .init(color: Helix.ink.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                        // Edge to edge: in landscape the header sits inside the side margins, and a backing
                        // that stopped there showed as a hard-edged box.
                        .ignoresSafeArea(edges: [.top, .horizontal])
                        .allowsHitTesting(false)
                }
        }
        .background(Helix.ink.ignoresSafeArea())
        .transition(.opacity)
    }

    var body: some View {
        ZStack {
            // Library stays alive: it owns installs, deep links and JIT prompts.
            HelixHomeView()
                .opacity(sharedModel.selectedTab == .library ? 1 : 0)
                .allowsHitTesting(sharedModel.selectedTab == .library)
                .accessibilityHidden(sharedModel.selectedTab != .library)
            switch sharedModel.selectedTab {
            case .settings: helixPage { HelixSettingsView() }
                .helixFocusScope("settings", coveredTop: 128, onBack: { withAnimation(.snappy) { sharedModel.selectedTab = .library } })
            default: EmptyView()
            }
        }
        .background(Helix.ink.ignoresSafeArea())
        .overlay {
            if sharedModel.panel == .controllers {
                // The controller test needs the whole screen (it's too big for a side panel in landscape).
                HelixControllerTestView(onClose: { withAnimation(.easeOut(duration: 0.2)) { sharedModel.panel = nil } })
                    .helixFocusScope("panel", hints: false, onBack: { withAnimation(.easeOut(duration: 0.2)) { sharedModel.panel = nil } })
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else if let panel = sharedModel.panel {
                HelixPanelCard(title: panel.title, back: sharedModel.selectedTab == .library ? String(localized: "Library") : String(localized: "Settings"), showsNavBar: panel == .tweaks, onClose: { sharedModel.panel = nil }) {
                    switch panel {
                    case .storage: HelixStorageView()
                    case .data: LCDataManagementView()
                    case .legal: HelixLegalView()
                    case .diagnose: LCJITLessDiagnoseView()
                    case .multitask: HelixMultitaskSettingsView()
                    case .tweaks: LCTweakFolderView(baseUrl: LCPath.tweakPath, isRoot: true)
                    case .health: HelixHealthView()
                    case .device: HelixDeviceView()
                    case .backups: HelixSaveHistorySettingsView()
                    case .welcome: HelixWelcomeView()
                    case .repair: HelixRepairView()
                    case .usage: HelixUsageView()
                    case .jit: HelixJITSettingsView()
                    case .controllers: EmptyView()
                    case .playTogether: HelixPlayTogetherView()
                    }
                }
                .helixFocusScope("panel", onBack: { sharedModel.panel = nil })
                .id(panel.id)
            }
        }
        .alert(sharedModel.pendingIssue?.title ?? "", isPresented: Binding(
            get: { sharedModel.pendingIssue != nil },
            set: { if !$0 { sharedModel.pendingIssue = nil } }
        )) {
            if let fix = sharedModel.pendingIssue?.fix {
                Button(fix.title) { fix.perform() }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(sharedModel.pendingIssue?.advice ?? "")
        }
        // Drop Helix's view of apps that are gone (uninstalled, or replaced by a library reload).
        .onChange(of: (sharedModel.apps + sharedModel.hiddenApps).map(ObjectIdentifier.init)) { _, _ in
            HelixLibrary.prune(keeping: sharedModel.apps + sharedModel.hiddenApps)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                HelixSafeLaunch.restoreIfNeeded(apps: HelixLibrary.games(for: sharedModel.apps), force: false)
                Task {
                    await HelixHealth.shared.run()
                    await HelixCertificateMatch.refreshIfStale()
                    if sharedModel.pendingIssue == nil, let issue = HelixUsageStore.shared.reviewEndings() { sharedModel.pendingIssue = issue }
                    await HelixResign.runIfNeeded()
                }
            }
        }
        .modifier(HelixPlayRequestAlert())
        .modifier(HelixPlayVersionAlert())
        .task { HelixPlay.shared.activate() }
        .overlay { HelixJITCard() }
        .overlay { HelixBuiltInJITCard() }
        .animation(.easeOut(duration: 0.2), value: HelixJITSession.shared.appName)
        .preferredColorScheme(.dark)
        .tint(Helix.cream)
        .downloadAlert(helper: downloadHelper)
        .environmentObject(downloadHelper)
        .alert("lc.common.error".loc, isPresented: $errorShow){
            Button("lc.common.ok".loc, action: {
            })
            Button("lc.common.copy".loc, action: {
                copyError()
            })
        } message: {
            Text(errorInfo)
        }
        .sheet(isPresented: $crashReportShow) {
            NavigationView {
                ScrollView {
                    Text(errorInfo)
                        .font(.system(size: 12).monospaced())
                        .fixedSize(horizontal: false, vertical: false)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if #available(iOS 16.0, *) {
                            if let log = UserDefaults.lcShared().url(forKey: "LC32BitTranslationLayerLogFile") {
                                ShareLink(item: log)
                            } else {
                                ShareLink(item: errorInfo)
                            }
                        } else {
                            Button("lc.common.copy".loc) {
                                copyError()
                            }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("lc.common.ok".loc, action: {
                            crashReportShow = false
                        })
                    }
                }
                .navigationTitle("lc.common.error".loc)
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .task {
            HelixFocus.shared.start()
            HelixKeyGuard.start()
#if targetEnvironment(simulator) && DEBUG
            HelixDebugKeys.install()
#endif
            closeDuplicatedWindow()
            checkLastLaunchError()
            // A save restore cut off by Helix closing mid-swap: put the data back before anything reads it.
            HelixDataSwap.cleanUp(in: LCPath.dataPath)
            HelixDataSwap.cleanUp(in: LCPath.lcGroupDataPath)
            // Let the Library draw first; checks and housekeeping can wait a moment.
            try? await Task.sleep(for: .milliseconds(800))
            if sharedModel.pendingIssue == nil, let issue = HelixUsageStore.shared.reviewEndings() { sharedModel.pendingIssue = issue }
            await HelixHealth.shared.run()
            await HelixCertificateMatch.refreshIfStale()
            HelixSafeLaunch.restoreIfNeeded(apps: HelixLibrary.games(for: sharedModel.apps), force: true)
            if HelixWelcomeView.shouldShowAtLaunch, sharedModel.panel == nil {
                // First run, and every launch until a certificate is imported: the setup guide.
                UserDefaults.standard.set(true, forKey: HelixWelcomeView.shownKey)
                sharedModel.panel = .welcome
            } else if !UserDefaults.standard.bool(forKey: "helix.setupShown"), HelixHealth.shared.overall == .fail {
                // First time something is wrong: open the setup assistant once.
                UserDefaults.standard.set(true, forKey: "helix.setupShown")
                sharedModel.panel = .health
            }
            checkTeamId()
            checkAndSaveBundleId()
            checkGetTaskAllow()
            checkPrivateContainerBookmark()
            try? await Task.sleep(for: .seconds(3))
            await HelixResign.runIfNeeded()
        }
        .onReceive(pub) { out in
            if let scene1 = sceneDelegate.window?.windowScene, let scene2 = out.object as? UIWindowScene, scene1 == scene2 {
                if shouldToggleMainWindowOpen {
                    DataManager.shared.model.mainWindowOpened = false
                }
            }
        }
        .onOpenURL { url in
            dispatchURL(url: url)
        }
    }
    
    func dispatchURL(url: URL) {
        repeat {
            if url.isFileURL {
                sharedModel.selectedTab = .library
                break
            }
            if url.scheme?.lowercased() == "sidestore" {
                sharedModel.selectedTab = .library
                break
            }
            
            guard let host = url.host?.lowercased() else {
                return
            }
            
            switch host {
            case "livecontainer-launch", "install", "open-web-page", "open-url", "hub":
                sharedModel.selectedTab = .library
            case "certificate":
                sharedModel.selectedTab = .settings
            case "source":
                sharedModel.selectedTab = .sources
            default:
                return
            }
            
        } while(false)

        sharedModel.deepLink = url
    }
    
    func closeDuplicatedWindow() {
        if let session = sceneDelegate.window?.windowScene?.session, DataManager.shared.model.mainWindowOpened {
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil) { e in
                print(e)
            }
        } else {
            shouldToggleMainWindowOpen = true
            HelixWindows.mainScene = sceneDelegate.window?.windowScene
        }
        DataManager.shared.model.mainWindowOpened = true
    }
    
    func checkLastLaunchError() {
        if HelixDebugger.takeStuck() {
            // The JIT script stopped the game: it kept running code iOS won't execute.
            UserDefaults.standard.removeObject(forKey: "error")
            sharedModel.pendingIssue = HelixIssue(
                title: String(localized: "This game's JIT doesn't work on this iOS"),
                advice: String(localized: "It ran JIT code without asking Helix to prepare the memory first, which iOS 26 and later require, so it froze and Helix stopped it. Turn off Launch with JIT for it, or use its own non-JIT option (in PPSSPP: Settings, System, CPU core, IR Interpreter). Settings → JIT shows the last JIT log to send to the game's developer."))
            return
        }
        var errorStr = UserDefaults.standard.string(forKey: "error")
        
        if errorStr == nil && UserDefaults.standard.bool(forKey: "SigningInProgress") {
            errorStr = "lc.signer.crashDuringSignErr".loc
            UserDefaults.standard.removeObject(forKey: "SigningInProgress")
        }
        
        guard let errorStr else {
            return
        }
        UserDefaults.standard.removeObject(forKey: "error")
        HelixLaunchLog.shared.recordLateError(errorStr)
        let issue = HelixExplain.issue(for: errorStr)
        if issue.title != String(localized: "The app couldn't open") {
            // A problem Helix understands: explain it and offer the fix instead of the raw crash text.
            sharedModel.pendingIssue = issue
            return
        }
        errorInfo = errorStr
        crashReportShow = true
    }
    
    func copyError() {
        UIPasteboard.general.string = errorInfo
    }
    
    func checkTeamId() {
        if UserDefaults.standard.string(forKey: "LCCertificateTeamId") != nil {
            return
        }
        
        guard let currentTeamId = LCSharedUtils.teamIdentifier() else {
            print("Failed to determine team id.")
            return
        }
        
        UserDefaults.standard.set(currentTeamId, forKey: "LCCertificateTeamId")
    }
    
    func checkAndSaveBundleId() {
#if targetEnvironment(simulator)
        return
#endif
        if UserDefaults.standard.bool(forKey: "LCBundleIdChecked") {
            return
        }
        
        let task = SecTaskCreateFromSelf(nil)
        guard let value = SecTaskCopyValueForEntitlement(task, "application-identifier" as CFString, nil), let appIdentifier = value.takeRetainedValue() as? String else {
            errorInfo = String(localized: "Unable to determine application-identifier")
            errorShow = true
            return
        }
        
        guard let bundleId = Bundle.main.bundleIdentifier else {
            return
        }
        
        var correctBundleId = ""
        if appIdentifier.count > 11 {
            let startIndex = appIdentifier.index(appIdentifier.startIndex, offsetBy: 11)
            correctBundleId = String(appIdentifier[startIndex...])
        }
        
        if(bundleId != correctBundleId) {
            errorInfo = "lc.settings.bundleIdMismatch %@ %@".localizeWithFormat(bundleId, correctBundleId)
            errorShow = true
        }
        UserDefaults.standard.set(true, forKey: "LCBundleIdChecked")
    }
    
    func checkGetTaskAllow() {
#if targetEnvironment(simulator)
        return
#endif
        let task = SecTaskCreateFromSelf(nil)
        guard let value = SecTaskCopyValueForEntitlement(task, "get-task-allow" as CFString, nil), (value.takeRetainedValue() as? NSNumber)?.boolValue ?? false else {
            errorInfo = "lc.settings.notDevCert".loc
            errorShow = true
            return
        }
    }
    
    func checkPrivateContainerBookmark() {
        if LCUtils.appGroupUserDefault.object(forKey: "LCLaunchExtensionPrivateDocBookmark") != nil {
            return
        }
        
        guard let bookmark = LCUtils.bookmark(for: LCPath.docPath) else {
            errorInfo = String(localized: "Failed to create bookmark for Documents folder?")
            errorShow = true
            return
        }
        LCUtils.appGroupUserDefault.set(bookmark, forKey: "LCLaunchExtensionPrivateDocBookmark")
    }
}
