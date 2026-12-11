//
//  HelixSettingsView.swift
//  Helix
//
//  Helix's Settings, in the style of iOS Settings. Based on LiveContainer's LCSettingsView
//  (by s s, 2024), which stays as upstream; its options live under More → Advanced here.
//

import Foundation
import SwiftUI
import UserNotifications

struct HelixSettingsView: View {
    @State var errorShow = false
    @State var errorInfo = ""
    @State var successShow = false
    @State var successInfo = ""

    @State private var certificateDataFound = false
    
    @StateObject private var certificateImportAlert = YesNoHelper()
    @StateObject private var certificateImportFromBuiltInSideStoreAlert = YesNoHelper()
    @StateObject private var certificateRemoveAlert = YesNoHelper()
    @StateObject private var certificateImportFileAlert = AlertHelper<URL>()
    @StateObject private var certificateImportPasswordAlert = InputHelper()
    
    @AppStorage("LCFrameShortcutIcons") var frameShortIcon = false
    @AppStorage("LCSwitchAppWithoutAsking") var silentSwitchApp = false
    @AppStorage("LCOpenWebPageWithoutAsking") var silentOpenWebPage = false
    @AppStorage("LCDontSignApp", store: LCUtils.appGroupUserDefault) var dontSignApp = false
    @AppStorage("LCStrictHiding", store: LCUtils.appGroupUserDefault) var strictHiding = false
    @AppStorage("dynamicColors", store: LCUtils.appGroupUserDefault) var dynamicColors = true
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) var darkModeIcon = false
    
    
    @State var store : Store = .Unknown
    
    @AppStorage("LCLoadTweaksToSelf") var injectToLCItelf = false
    @AppStorage("LCIgnoreJITOnLaunch") var ignoreJITOnLaunch = false
    @AppStorage("LCSelected32BitEmulator", store: LCUtils.appGroupUserDefault) var selected32BitEmulator : String = ""
    @AppStorage("LCKeepSelectedWhenQuit") var keepSelectedWhenQuit = false
    @AppStorage("LCWaitForDebugger") var waitForDebugger = false
    @AppStorage("LCSharePrivateDataWithLiveProcess") var sharePrivateDataWithLiveProcess = false
    @AppStorage("BKNoWatchdogs") var disableLiveProcessWatchdog = false
    
    @EnvironmentObject private var sharedModel : SharedModel
    
    @State private var isViewAppeared = false
    
    let storeName = LCUtils.getStoreName()
    
    init() {
        _certificateDataFound = State(initialValue: LCSharedUtils.certificatePassword() != nil)
        _store = State(initialValue: LCUtils.store())
    }
    
    @State private var showTweaks = false
    @State private var showAdvanced = false
    @ObservedObject private var health = HelixHealth.shared
    @State private var expiryReminders = HelixSigning.remindersOn
    @State private var autoGroups = HelixCategories.enabled
    @State private var recordUsage = HelixUsageStore.enabled
    @AppStorage(HelixControllerLayout.key) private var controllerLayout = HelixControllerLayout.standard.rawValue
    @AppStorage("helix.autoBackup") private var autoBackup = true
    @AppStorage("helix.perfOverlay.enabled") private var perfOverlay = false

    private var playTogetherDetail: String {
        guard HelixPlay.enabled else { return "Off" }
        let play = HelixPlay.shared
        switch play.state {
        case .hosting: return "Hosting"
        case .joined: return "Playing"
        case .joining: return "Joining…"
        default:
            let n = play.everyone.count
            return n == 0 ? "On" : n == 1 ? "1 nearby" : "\(n) nearby"
        }
    }

    var body: some View {
        NavigationView {
            Form {
                // Helix itself, like the account card at the top of iOS Settings.
                Section {
                    Button { sharedModel.panel = .health } label: { HelixSettingsHeader(health: health) }
                        .helixFocusable("header", .button { sharedModel.panel = .health })
                }
                .listRowBackground(Helix.panel)

                Section { HelixStorageSummary() }
                    .listRowBackground(Helix.panel)

                HelixThemeSection()

                Section {
                    HelixSettingsRow(icon: health.checks.isEmpty || health.overall.color == .green ? "checkmark.seal.fill" : "stethoscope",
                                     tint: .pink, title: String(localized: "Setup and health"), detail: health.summary) { sharedModel.panel = .health }
                    HelixSettingsRow(icon: "bolt.fill", tint: .yellow, title: "JIT",
                                     detail: HelixVPNStatus.shared.settingsDetail) { sharedModel.panel = .jit }
                    HelixSettingsRow(icon: "memorychip.fill", tint: .blue, title: String(localized: "Device and memory")) { sharedModel.panel = .device }
                    HelixSettingsRow(icon: "battery.75percent", tint: .green, title: String(localized: "Usage")) { sharedModel.panel = .usage }
                } header: {
                    HelixSettingsHeaderText(String(localized: "Games"))
                }
                .listRowBackground(Helix.panel)

                // Always visible: games can't run without the certificate, so it isn't tucked away in Advanced.
                Section {
                    if store == .AltStore || store == .SideStore {
                        HelixSettingsRow(icon: "arrow.down.doc.fill", tint: .purple,
                                         title: certificateDataFound ? "lc.settings.refreshCertificateFromStore %@".localizeWithFormat(storeName)
                                                                     : "lc.settings.importCertificateFromStore %@".localizeWithFormat(storeName),
                                         chevron: false) {
                            Task { await importCertificateFromSideStore() }
                        }
                    }
                    if !certificateDataFound {
                        HelixSettingsRow(icon: "doc.badge.plus", tint: .green, title: String(localized: "Import a certificate file"), chevron: false) {
                            Task { await importCertificate() }
                        }
                    } else {
                        HelixSettingsRow(icon: "trash.fill", tint: .red, title: "lc.settings.removeCertificate".loc, chevron: false) {
                            Task { await removeCertificate() }
                        }
                    }
                    HelixSettingsRow(icon: "stethoscope", tint: .gray, title: "lc.settings.jitlessDiagnose".loc) { sharedModel.panel = .diagnose }
                } header: {
                    HelixSettingsHeaderText(String(localized: "SideStore certificate"))
                } footer: {
                    Text(certificateDataFound
                         ? String(localized: "Imported. If games stop opening, refresh it here after SideStore refreshes, and check Setup and health.")
                         : String(localized: "Games need this to run. Import it once from \(storeName); it only takes a moment."))
                }
                .listRowBackground(Helix.panel)

                Section {
                    HelixSettingsToggle(icon: "square.grid.2x2.fill", tint: .purple, title: String(localized: "Sort into groups automatically"), isOn: $autoGroups)
                        .onChange(of: autoGroups) { _, on in
                            HelixCategories.enabled = on
                            HelixCategories.invalidate()
                            HelixStats.shared.objectWillChange.send()
                        }
                    HelixSettingsPicker(icon: "gamecontroller.fill", tint: .indigo, title: String(localized: "Controller layout"), selection: $controllerLayout,
                                        options: HelixControllerLayout.allCases.map { ($0.rawValue, $0.title) })
                    HelixSettingsRow(icon: "dpad.fill", tint: .indigo, title: String(localized: "Controllers"), detail: HelixInput.shared.controller.map(HelixInput.name(of:)) ?? (HelixInput.shared.keyboard ? HelixInput.shared.keyboardName : String(localized: "Test buttons and sticks"))) { sharedModel.panel = .controllers }
                    HelixSettingsRow(icon: "clock.arrow.circlepath", tint: .orange, title: String(localized: "Save history")) { sharedModel.panel = .backups }
                    HelixSettingsToggle(icon: "externaldrive.fill.badge.timemachine", tint: .teal, title: String(localized: "Back up before updating"), isOn: $autoBackup)
                    HelixSettingsRow(icon: "wrench.and.screwdriver.fill", tint: .gray, title: String(localized: "Library repair")) { sharedModel.panel = .repair }
                } header: {
                    HelixSettingsHeaderText(String(localized: "Library"))
                } footer: {
                    Text((HelixControllerLayout(rawValue: controllerLayout) ?? .standard).detail + " " + String(localized: "Before an update, a game's data is zipped; the newest three are kept."))
                }
                .listRowBackground(Helix.panel)

                Section {
                    HelixSettingsToggle(icon: "gauge.with.dots.needle.67percent", tint: .green, title: String(localized: "Performance overlay"), isOn: $perfOverlay)
                    if perfOverlay { HelixOverlayMenu() }
                    HelixGameBarMenu()
                } header: {
                    HelixSettingsHeaderText(String(localized: "In game"))
                } footer: {
                    Text("The performance overlay shows in every game. The Helix bar shows in every game too; switch it off for a game on its card, under While playing. In a game, tap the bar's frame rate button to turn the overlay on or off, or hold it to move the overlay.")
                }
                .listRowBackground(Helix.panel)
                .onAppear { HelixSharedPrefs.migratePerfOverlay() }

                Section {
                    HelixSettingsRow(icon: "person.2.fill", tint: .teal, title: String(localized: "Play Together (Beta)"), detail: playTogetherDetail) { sharedModel.panel = .playTogether }
                } header: {
                    HelixSettingsHeaderText("Play Together")
                } footer: {
                    Text("Play games together with friends nearby, or over Tailscale. Play Together is in beta: tell us on Discord if something goes wrong.")
                }
                .listRowBackground(Helix.panel)

                Section {
                    HelixSettingsToggle(icon: "thermometer.medium", tint: .mint, title: String(localized: "Record battery and heat"), isOn: $recordUsage)
                        .onChange(of: recordUsage) { _, on in HelixUsageStore.enabled = on }
                    HelixSettingsToggle(icon: "bell.badge.fill", tint: .red, title: String(localized: "Remind me before Helix expires"), isOn: $expiryReminders)
                        .onChange(of: expiryReminders) { _, on in
                            Task { if await !HelixSigning.setReminders(on) { expiryReminders = false } }
                        }
                    if let days = HelixSigning.daysLeft, days <= 2 {
                        HelixSettingsRow(icon: "arrow.triangle.2.circlepath", tint: .orange, title: String(localized: "Refresh Helix in SideStore"), chevron: false) {
                            HelixFix.openSideStore.perform()
                        }
                    }
                    HelixSettingsRow(icon: "list.number", tint: .cyan, title: String(localized: "Setup guide")) { sharedModel.panel = .welcome }
                } header: {
                    HelixSettingsHeaderText("Helix")
                } footer: {
                    if let days = HelixSigning.daysLeft {
                        Text(days == 1 ? String(localized: "This install of Helix expires in 1 day. Refresh it in SideStore before then.") : days > 0 ? String(localized: "This install of Helix expires in \(days) days. Refresh it in SideStore before then.") : String(localized: "This install of Helix has expired. Refresh it in SideStore."))
                    } else {
                        Text("Signing details aren't available for this install.")
                    }
                }
                .listRowBackground(Helix.panel)

                // LiveContainer's own options: kept, but out of the way.
                Section {
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showAdvanced.toggle() }
                    } label: {
                        HStack(spacing: 14) {
                            HelixSettingsIcon(symbol: "gearshape.2.fill", tint: .gray)
                            Text("Advanced").foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.35))
                                .rotationEffect(.degrees(showAdvanced ? 90 : 0))
                        }
                        .frame(minHeight: 36)
                    }
                    .helixFocusable("advanced", .button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showAdvanced.toggle() }
                    })
                    if showAdvanced {
                        HelixSettingsRow(icon: "puzzlepiece.extension.fill", tint: .brown, title: String(localized: "Tweaks")) { sharedModel.panel = .tweaks }
                        HelixSettingsRow(icon: "folder.fill", tint: .blue, title: String(localized: "Data and files")) { sharedModel.panel = .data }
                        HelixSettingsRow(icon: "rectangle.split.2x1.fill", tint: .indigo, title: "lc.appBanner.multitask".loc) { sharedModel.panel = .multitask }
                        HelixSettingsToggle(icon: "arrow.left.arrow.right", tint: .gray, title: "lc.settings.silentSwitchApp".loc, isOn: $silentSwitchApp)
                        HelixSettingsToggle(icon: "safari.fill", tint: .gray, title: "lc.settings.silentOpenWebPage".loc, isOn: $silentOpenWebPage)
                        HelixSettingsToggle(icon: "eye.slash.fill", tint: .gray, title: "lc.settings.strictHiding".loc, isOn: $strictHiding)
                        HelixSettingsToggle(icon: "signature", tint: .gray, title: "lc.settings.dontSign".loc, isOn: $dontSignApp)
                        HelixSettingsRow(icon: "arrow.counterclockwise", tint: .cyan, title: String(localized: "Redo first-time setup"), chevron: false) {
                            // Only the guide and the one-time setup prompts start over: games, data and the
                            // certificate stay.
                            UserDefaults.standard.set(false, forKey: HelixWelcomeView.shownKey)
                            UserDefaults.standard.set(false, forKey: "helix.setupShown")
                            sharedModel.panel = .welcome
                        }
                    }
                } header: {
                    HelixSettingsHeaderText(String(localized: "More"))
                } footer: {
                    if !showAdvanced { Text("Tweaks, files, multitasking, signing, redoing first-time setup and other options.") }
                }
                .listRowBackground(Helix.panel)


                Section {
                    HStack(spacing: 14) {
                        HelixSettingsIcon(symbol: "info", tint: Helix.cream)
                        Text("Version").foregroundStyle(.white)
                        Spacer()
                        Text(HelixBuild.display.replacingOccurrences(of: "Version ", with: "")).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 36)
                    Button {
                        UIApplication.shared.open(URL(string: "https://github.com/E5N97/helix")!)
                    } label: {
                        HStack(spacing: 14) {
                            Image("GitHub").resizable().scaledToFit().padding(5).frame(width: 30, height: 30)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            Text("E5N97 on GitHub").foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.35))
                        }
                        .frame(minHeight: 36)
                    }
                    .helixFocusable("github", .button { UIApplication.shared.open(URL(string: "https://github.com/E5N97/helix")!) })
                    Button {
                        UIApplication.shared.open(HelixLinks.discord)
                    } label: {
                        HStack(spacing: 14) {
                            HelixSettingsIcon(symbol: "bubble.left.and.bubble.right.fill", tint: Color(red: 0.345, green: 0.396, blue: 0.949))
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Join the Helix Discord").foregroundStyle(.white)
                                Text("Help, updates and requests").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.35))
                        }
                        .frame(minHeight: 36)
                    }
                    .helixFocusable("discord", .button { UIApplication.shared.open(HelixLinks.discord) })
                    HelixSettingsRow(icon: "doc.text.fill", tint: .gray, title: String(localized: "Open-source licences")) { sharedModel.panel = .legal }
                } header: {
                    HelixSettingsHeaderText(String(localized: "About"))
                } footer: {
                    VStack(spacing: 6) {
                        // Shown when Helix appears in another language.
                        if !(Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("en") {
                            Text("Helix is written in English first, so some translations may not be quite right.")
                                .multilineTextAlignment(.center)
                        }
                        Text(LCUtils.getVersionInfo())
                            .onTapGesture(count: 5) { sharedModel.developerMode = true }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                }
                .listRowBackground(Helix.panel)

                if sharedModel.developerMode {
                    Section {
                        Toggle(isOn: $injectToLCItelf) {
                            Text("lc.settings.injectLCItself".loc)
                        }
                        Toggle(isOn: $ignoreJITOnLaunch) {
                            Text("Ignore JIT on Launching App")
                        }
                        Toggle(isOn: $keepSelectedWhenQuit) {
                            Text("Keep Selected App when Quit")
                        }
                        Toggle(isOn: $waitForDebugger) {
                            Text("Wait For Debugger")
                        }
                        Toggle(isOn: $sharePrivateDataWithLiveProcess) {
                            Text("Allow Private Data access from LiveProcess")
                        }
                        Toggle(isOn: $disableLiveProcessWatchdog) {
                            Text("Disable LiveProcess watchdog termination")
                        }
                        Button { export() } label: { Text("Export Cert") }
                        Button { exportDyld() } label: { Text("Export Dyld") }
                        Button { Task { await nukeSideStore() } } label: { Text("Nuke SideStore") }
                        Button { exportMainBundle() } label: { Text("Export Main Bundle") }
                        Button { resetSymbolOffsets() } label: { Text("Reset Symbol Offsets") }
                        Button { presentFLEXOverlay() } label: { Text("Show FLEX Overlay") }
                            .disabled(NSClassFromString("FLEXManager") == nil)
                    } header: {
                        HelixSettingsHeaderText(String(localized: "Developer"))
                    } footer: {
                        Text("lc.settings.injectLCItselfDesc".loc)
                    }
                    .listRowBackground(Helix.panel)
                }
            }
            .listSectionSpacing(22)
            .navigationBarTitle("lc.tabView.settings".loc)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .background { HelixBackdrop(seed: String(localized: "Settings")) }
            .alert("lc.common.error".loc, isPresented: $errorShow){
            } message: {
                Text(errorInfo)
            }
            .alert("lc.common.success".loc, isPresented: $successShow){
            } message: {
                Text(successInfo)
            }
            .alert("lc.settings.importCertificate".loc, isPresented: $certificateImportAlert.show) {
                Button {
                    certificateImportAlert.close(result: true)
                } label: {
                    Text("lc.common.ok".loc)
                }

                Button("lc.common.cancel".loc, role: .cancel) {
                    certificateImportAlert.close(result: false)
                }
            } message: {
                Text("lc.settings.importCertificateDesc".loc)
            }
            .alert("lc.settings.removeCertificate".loc, isPresented: $certificateRemoveAlert.show) {
                Button(role: .destructive) {
                    certificateRemoveAlert.close(result: true)
                } label: {
                    Text("lc.common.ok".loc)
                }

                Button("lc.common.cancel".loc, role: .cancel) {
                    certificateRemoveAlert.close(result: false)
                }
            } message: {
                Text("lc.settings.removeCertificateDesc".loc)
            }
            .alert("lc.settings.importCertFromBuiltinSideStore".loc, isPresented: $certificateImportFromBuiltInSideStoreAlert.show) {
                Button {
                    certificateImportFromBuiltInSideStoreAlert.close(result: true)
                } label: {
                    Text("lc.common.ok".loc)
                }
                Button("lc.common.cancel".loc, role: .cancel) {
                    certificateImportFromBuiltInSideStoreAlert.close(result: false)
                }
            } message: {
                Text("lc.settings.importCertFromBuiltinSideStoreDesc".loc)
            }
            .betterFileImporter(isPresented: $certificateImportFileAlert.show, types: [.p12], multiple: false, callback: { fileUrls in
                certificateImportFileAlert.close(result: fileUrls[0])
            }, onDismiss: {
                certificateImportFileAlert.close(result: nil)
            })
            .textFieldAlert(
                isPresented: $certificateImportPasswordAlert.show,
                title: "lc.settings.importCertificateInputPassword".loc,
                text: $certificateImportPasswordAlert.initVal,
                placeholder: "",
                action: { newText in
                    certificateImportPasswordAlert.close(result: newText)
                },
                actionCancel: {_ in
                    certificateImportPasswordAlert.close(result: nil)
                    certificateImportPasswordAlert.show = false
                }
            )
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .scrollContentBackground(.hidden)
        .task { await HelixVPNStatus.shared.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await HelixVPNStatus.shared.refresh() }
        }
        .onAppear() {
            if !isViewAppeared {
                guard sharedModel.selectedTab == .settings, let link = sharedModel.deepLink else { return }
                sharedModel.deepLink = nil
                handleURL(url: link)
                isViewAppeared = true
            }
        }
        .onChange(of: sharedModel.deepLink) { link in
            guard sharedModel.selectedTab == .settings, let link else { return }
            sharedModel.deepLink = nil
            handleURL(url: link)
        }
    }
    
    func openGitHub() {
        UIApplication.shared.open(URL(string: "https://github.com/LiveContainer/LiveContainer")!)
    }
    
    func openGitHub2() {
        UIApplication.shared.open(URL(string: "https://github.com/hugeBlack")!)
    }
    
    func openTwitter() {
        UIApplication.shared.open(URL(string: "https://twitter.com/khanhduytran0")!)
    }

    func clearNotifications() {
        let notificationCenter = UNUserNotificationCenter.current()
        notificationCenter.removeAllDeliveredNotifications()
        notificationCenter.removeAllPendingNotificationRequests()
        if #available(iOS 16.0, *) {
            notificationCenter.setBadgeCount(0)
        } else {
            UIApplication.shared.applicationIconBadgeNumber = 0
        }
    }

    func export() {
        let fileManager = FileManager.default
        let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        
        // 1. Copy embedded.mobileprovision from the main bundle to Documents
        if let embeddedURL = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") {
            let destinationURL = documentsURL.appendingPathComponent("embedded.mobileprovision")
            do {
                try fileManager.copyItem(at: embeddedURL, to: destinationURL)
                print("Successfully copied embedded.mobileprovision to Documents.")
            } catch {
                print("Error copying embedded.mobileprovision: \(error)")
            }
        } else {
            print("embedded.mobileprovision not found in the main bundle.")
        }
        
        // 2. Read "certData" from UserDefaults and save to cert.p12 in Documents
        if let certData = LCUtils.certificateData() {
            let certFileURL = documentsURL.appendingPathComponent("cert.p12")
            do {
                try certData.write(to: certFileURL)
                print("Successfully wrote certData to cert.p12 in Documents.")
            } catch {
                print("Error writing certData to cert.p12: \(error)")
            }
        } else {
            print("certData not found in UserDefaults.")
        }
        
        // 3. Read "certPassword" from UserDefaults and save to pass.txt in Documents
        if let certPassword = LCSharedUtils.certificatePassword() {
            let passwordFileURL = documentsURL.appendingPathComponent("pass.txt")
            do {
                try certPassword.write(to: passwordFileURL, atomically: true, encoding: .utf8)
                print("Successfully wrote certPassword to pass.txt in Documents.")
            } catch {
                print("Error writing certPassword to pass.txt: \(error)")
            }
        } else {
            print("certPassword not found in UserDefaults.")
        }
    }
    
    func exportMainBundle() {
        let url = Bundle.main.bundleURL
        let fileManager = FileManager.default
        let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        do {
            let destinationURL = documentsURL.appendingPathComponent(url.lastPathComponent)
            try fileManager.copyItem(at: url, to: destinationURL)
            print("Successfully copied main bundle to Documents.")
        } catch {
            print("Error copying main bundle \(error)")
        }
    }
    
    func resetSymbolOffsets() {
        LCUtils.appGroupUserDefault.removeObject(forKey: "symbolOffsetCache")
    }
    
    func presentFLEXOverlay() {
        let manager = (NSClassFromString("FLEXManager") as? NSObject.Type)?.perform(NSSelectorFromString("sharedManager"))
            .takeUnretainedValue() as? NSObject
        manager?.perform(NSSelectorFromString("showExplorer"))
    }
    
    func importCertificate() async {
        guard let doImport = await certificateImportAlert.open(), doImport else {
            return
        }
        guard let certificateURL = await certificateImportFileAlert.open() else {
            return
        }
        guard let certificatePassword = await certificateImportPasswordAlert.open() else {
            return
        }
        let certificateData : Data
        do {
            certificateData = try Data(contentsOf: certificateURL)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            return
        }
        
        guard let _ = LCUtils.getCertTeamId(withKeyData: certificateData, password: certificatePassword) else {
            errorInfo = "lc.settings.invalidCertError".loc
            errorShow = true
            return
        }

        let result = HelixCertificateMatch.store(certificateData, password: certificatePassword)
        certificateDataFound = true
        if let note = HelixCertificateMatch.message(for: result) {
            errorInfo = note
            errorShow = true
        }

        UserDefaults.standard.set(LCSharedUtils.appGroupID(), forKey: "LCAppGroupID")
        Task { await HelixHealth.shared.run() }
    }
    
    func importCertificateFromSideStore() async {
        if UserDefaults.sideStoreExist() {
            if let ans = await certificateImportFromBuiltInSideStoreAlert.open(), ans {
                let query: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrAccount as String: "signingCertificate",
                    kSecReturnData as String: true,
                    kSecMatchLimit as String: kSecMatchLimitOne,
                    kSecAttrService as String: "com.E5N97.helix",
                    kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
                ]
                
                var item: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &item)
                
                guard status == errSecSuccess else {
                    if status == errSecItemNotFound {
                        errorInfo = "lc.settings.importCertFromBuiltinSideStore.certNotFounndErr".loc
                        errorShow = true
                    } else {
                        errorInfo = String(localized: "Keychain read error: \(status)")
                        errorShow = true
                    }
                    return
                }
                
                guard let data = item as? Data else {
                    errorInfo = String(localized: "Failed to decode certificate data")
                    errorShow = true
                    return
                }
                
                let passwordQuery: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrAccount as String: "signingCertificatePassword",
                    kSecReturnData as String: true,
                    kSecMatchLimit as String: kSecMatchLimitOne,
                    kSecAttrService as String: "com.E5N97.helix",
                    kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
                ]
                
                var passwordItem: CFTypeRef?
                let passwordStatus = SecItemCopyMatching(passwordQuery as CFDictionary, &passwordItem)
                var password = ""
                if passwordStatus == errSecSuccess,
                   let passwordData = passwordItem as? Data,
                   let pwd = String(data: passwordData, encoding: .utf8) {
                    password = pwd
                }
                
                onSideStoreCertificateCallback(certificateData: data, password: password)
                
                return
            }
        }
        
        if !(await HelixCertificateImport.requestFromStore()) {
            errorInfo = String(localized: "Couldn't open \(storeName). Make sure it's installed, then try again.")
            errorShow = true
        }
    }
    func onSideStoreCertificateCallback(certificateData: Data, password: String) {
        // Only keeps it if it's the certificate Helix is signed with, or Helix has nothing better.
        let result = HelixCertificateMatch.store(certificateData, password: password)
        certificateDataFound = true
        Task { @MainActor in
            switch result {
            case .stored(matches: true):
                HelixCertificateImport.rememberLastStore()
            case .stored(matches: false), .keptCurrent:
                // Wrong store answered (say, LiveContainer+SideStore instead of SideStore): ask the next one.
                if await HelixCertificateImport.tryNextStore() { return }
            default:
                break
            }
            if let note = HelixCertificateMatch.message(for: result) {
                errorInfo = note
                errorShow = true
            }
            // Update Setup and health, the banner and the setup guide straight away.
            await HelixHealth.shared.run()
        }
    }
    
    func removeCertificate() async {
        guard let doRemove = await certificateRemoveAlert.open(), doRemove else {
            return
        }

        LCUtils.appGroupUserDefault.set(nil, forKey: "LCCertificateData")
        LCUtils.appGroupUserDefault.set(nil, forKey: "LCCertificatePassword")
        LCUtils.appGroupUserDefault.set(nil, forKey: "LCCertificateUpdateDate")
        certificateDataFound = false

        UserDefaults.standard.set(nil, forKey: "LCAppGroupID")
    }
    
    func nukeSideStore() async {
        guard let doRemove = await certificateRemoveAlert.open(), doRemove else {
            return
        }
        do {
            let fm = FileManager.default
            let sidestoreAppGroupURL = LCPath.lcGroupDocPath.deletingLastPathComponent()
            try fm.removeItem(at: sidestoreAppGroupURL.appendingPathComponent("Database"))
            try fm.removeItem(at: sidestoreAppGroupURL.appendingPathComponent("Apps"))
        } catch {
            print("wtf \(error)")
        }
    }
    
    func exportDyld() {
        let url = URL(fileURLWithPath: "/usr/lib/dyld")
        let fileManager = FileManager.default
        let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        do {
            let destinationURL = documentsURL.appendingPathComponent(url.lastPathComponent)
            try fileManager.copyItem(at: url, to: destinationURL)
            print("Successfully copied dyld to Documents.")
        } catch {
            print("Error copying dyld \(error)")
        }
    }
    
    func handleURL(url: URL) {
        if url.host == "certificate" {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                let queryItems = components.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
                guard let encodedCert = queryItems["cert"]?.removingPercentEncoding,
                      let password = queryItems["password"],
                      let certData = Data(base64Encoded: encodedCert)
                else { return }
                
                onSideStoreCertificateCallback(certificateData: certData, password: password)
                
            }
        }
    }
}


// MARK: - Certificate import

enum HelixLinks {
    static let discord = URL(string: "https://discord.gg/vtvraWMEdE")!
}

enum HelixCertificateImport {
    /// Standalone SideStore and LiveContainer+SideStore both answer sidestore://, so with both installed iOS picks
    /// one, and it may not be the one that installed Helix. Each also has a link of its own, so Helix asks them in
    /// turn and keeps the certificate Helix is signed with (see HelixCertificateMatch). The plain link comes last,
    /// for SideStore builds with another bundle ID.
    private static var schemes: [String] {
        if LCUtils.store() == .AltStore { return ["altstore-classic"] }
        let all = ["sidestore-com.SideStore.SideStore", "sidestore-com.kdt.livecontainer", "sidestore"]
        // The one that last sent the right certificate goes first.
        guard let preferred = UserDefaults.standard.string(forKey: preferredKey), all.contains(preferred) else { return all }
        return [preferred] + all.filter { $0 != preferred }
    }
    private static let preferredKey = "helix.certificate.preferredScheme"
    private static let triedKey = "helix.certificate.triedSchemes"
    private static let roundKey = "helix.certificate.roundStarted"
    private static let lastKey = "helix.certificate.lastScheme"

    /// Asks SideStore (or AltStore) for its signing certificate. The store sends it back through
    /// helix://certificate, which the root view routes to Settings, and Settings stores it.
    @MainActor static func requestFromStore() async -> Bool {
        UserDefaults.standard.set([String](), forKey: triedKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: roundKey)
        return await askNext()
    }

    /// After a certificate arrives that isn't the one Helix is signed with: asks the next store, if there's one
    /// left to ask in this round. False when every store has been asked (or the round is old).
    @MainActor static func tryNextStore() async -> Bool {
        guard Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: roundKey) < 300 else { return false }
        return await askNext()
    }

    /// The certificate from the last store asked was the right one: ask that store first next time.
    static func rememberLastStore() {
        if let last = UserDefaults.standard.string(forKey: lastKey) { UserDefaults.standard.set(last, forKey: preferredKey) }
    }

    @MainActor private static func askNext() async -> Bool {
        var tried = UserDefaults.standard.stringArray(forKey: triedKey) ?? []
        for scheme in schemes where !tried.contains(scheme) {
            tried.append(scheme)
            UserDefaults.standard.set(tried, forKey: triedKey)
            guard let url = URL(string: "\(scheme)://certificate?callback_template=helix%3A%2F%2Fcertificate%3Fcert%3D%24%28BASE64_CERT%29%26password%3D%24%28PASSWORD%29") else { continue }
            // open(_:) is false when no app answers that link, so stores that aren't installed are skipped.
            if await UIApplication.shared.open(url) {
                UserDefaults.standard.set(scheme, forKey: lastKey)
                return true
            }
        }
        return false
    }
}

// MARK: - Settings rows, iOS style

/// The rounded colour tile with a white symbol that iOS Settings puts before each row.
struct HelixSettingsIcon: View {
    let symbol: String
    let tint: Color
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(tint == Helix.cream ? Helix.ink : .white)
            .frame(width: 30, height: 30)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

struct HelixSettingsHeaderText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.55)).textCase(nil)
    }
}

/// A row that opens something: tile, title, optional detail, chevron.
struct HelixSettingsRow: View {
    let icon: String
    let tint: Color
    let title: String
    var detail: String? = nil
    var chevron = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                HelixSettingsIcon(symbol: icon, tint: tint)
                Text(title).foregroundStyle(.white).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 8)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.45)).lineLimit(1).truncationMode(.tail)
                }
                if chevron {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.35))
                }
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .helixFocusable("row." + title, .button(action))
    }
}

struct HelixSettingsToggle: View {
    let icon: String
    let tint: Color
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 14) {
                HelixSettingsIcon(symbol: icon, tint: tint)
                Text(title).foregroundStyle(.white).lineLimit(2)
            }
        }
        .tint(Helix.cream)
        .frame(minHeight: 36)
        .sensoryFeedback(.selection, trigger: isOn)
        .helixFocusable("toggle." + title, .toggle($isOn))
    }
}

struct HelixSettingsPicker: View {
    let icon: String
    let tint: Color
    let title: String
    @Binding var selection: String
    let options: [(String, String)]

    var body: some View {
        Picker(selection: $selection) {
            ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
        } label: {
            HStack(spacing: 14) {
                HelixSettingsIcon(symbol: icon, tint: tint)
                Text(title).foregroundStyle(.white)
            }
        }
        .tint(.white.opacity(0.55))
        .frame(minHeight: 36)
        .helixFocusable("picker." + title, .choice(next: { step(1) }, previous: { step(-1) }))
    }

    private func step(_ by: Int) {
        guard !options.isEmpty else { return }
        let i = options.firstIndex { $0.0 == selection } ?? 0
        selection = options[(i + by + options.count) % options.count].0
    }
}

/// The card at the top: Helix, its version, and how setup is looking.
struct HelixSettingsHeader: View {
    @ObservedObject var health: HelixHealth

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [Helix.cream, HelixThemeStore.shared.current.glow], startPoint: .topLeading, endPoint: .bottomTrailing))
                Text("H").font(.system(size: 30, weight: .heavy)).foregroundStyle(Helix.ink)
            }
            .frame(width: 62, height: 62)
            .overlay { HelixSweep(strength: 0.5, pause: 4).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)) }
            .shadow(color: Helix.cream.opacity(0.3), radius: 10)
            VStack(alignment: .leading, spacing: 4) {
                Text("Helix").font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
                Text(HelixBuild.display).font(.subheadline).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(health.checks.isEmpty ? .gray : health.overall.color).frame(width: 7, height: 7)
                    Text(health.summary).font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.35))
        }
        .padding(.vertical, 8)
    }
}
