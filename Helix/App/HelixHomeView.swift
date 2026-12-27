//
//  ContentView.swift
//  LiveContainerSwiftUI
//
//  Created by s s on 2024/8/21.
//

import Combine
import SwiftUI
import UniformTypeIdentifiers

class SearchContext: ObservableObject {
    @Published var query: String = ""
    @Published var debouncedQuery: String = ""
    @Published var isTyping: Bool = false

    private var cancellables = Set<AnyCancellable>()

    init() {
        $query
            .debounce(for: .seconds(0.2), scheduler: DispatchQueue.main)
            .sink { [weak self] value in
                self?.isTyping = true
                self?.debouncedQuery = value
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    self?.isTyping = false
                }
            }
            .store(in: &cancellables)
    }
}

struct AppReplaceOption : Hashable {
    var isReplace: Bool
    var nameOfFolderToInstall: String
    var appToReplace: LCAppModel?
}

struct HelixHomeView : View, LCAppModelDelegate {
    @State var didAppear = false
    // ipa choosing stuff
    @State var choosingIPA = false
    @State private var safeOffer: HelixGame?
    @State private var vpnOffer: HelixGame?
    @State private var collectionText = ""
    @State private var collectionForApp: HelixGame?
    @State var errorShow = false
    @State var errorInfo = ""
    
    // ipa installing stuff
    @State var installprogressVisible = false
    @State var installProgressPercentage : Float = 0.0
    @State var installObserver : NSKeyValueObservation?
    
    @State var installOptions: [AppReplaceOption]
    @StateObject var installReplaceAlert = AlertHelper<AppReplaceOption>()
    @StateObject var updateMismatchAlert = AlertHelper<Bool>()
    @State private var updateMismatchText = ""
    @State private var updateTarget: HelixGame?
    // Install progress: what's happening, whether the percentage is real, and how it ended.
    @State private var installTitle = String(localized: "Installing")
    @State private var installStage = ""
    @State private var installDeterminate = true
    @State private var installResult: (ok: Bool, text: String)?
    
    @State var webViewOpened = false
    @State var webViewURL : URL = URL(string: "about:blank")!
    @StateObject private var webViewUrlInput = InputHelper()
    
    @EnvironmentObject var downloadHelper: DownloadHelper
    @StateObject private var installUrlInput = InputHelper()
    
    
    @StateObject private var runWhenMultitaskAlert = YesNoHelper()
    
    @StateObject private var generatedIconStyleSelector = AlertHelper<GeneratedIconStyle>()
    
    @State var safariViewOpened = false
    @State var safariViewURL = URL(string: "https://google.com")!
    
    @State private var sheetView : AnyView?
    @State private var selectedID: String?
    @State private var recents: [String: Date] = HelixRecents.all()
    @State private var uninstallTarget: HelixGame?
    @State private var askDeleteData = false
    @State private var detailApp: HelixGame?
    @State private var detailStartsInSettings = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var queueTotal = 0
    @State private var queueIndex = 0
    @State private var homeScreenApp: HelixGame?
    @ObservedObject private var helixStats = HelixStats.shared
    @ObservedObject private var health = HelixHealth.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage(HelixLandscapeStyle.key) private var landscapeStyle = HelixLandscapeStyle.console.rawValue
    @State private var showSearch = false
    @State private var bannerDismissTick = 0
    @FocusState private var searchFocused: Bool
    @State private var scrolled = false
    
    @State private var helpPresent = false
    
    @State private var customSortViewPresent = false
    
    @EnvironmentObject private var sharedModel : SharedModel
    @EnvironmentObject private var sharedAppSortManager : LCAppSortManager
    
    @AppStorage("LCMultitaskMode", store: LCUtils.appGroupUserDefault) var multitaskMode: MultitaskMode = .virtualWindow
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkModeIcon = false
    
    @State private var isViewAppeared = false
    
    @ObservedObject var searchContext: SearchContext = SearchContext()
    var sortedApps: [HelixGame] {
        return HelixLibrary.games(for: sharedAppSortManager.sortedApps)
    }
    
    var sortedHiddenApps: [HelixGame] {
        return HelixLibrary.games(for: sharedAppSortManager.sortedHiddenApps)
    }
    
    private var groups: [String: String] { HelixCategories.map(for: HelixLibrary.games(for: sharedModel.apps + sharedModel.hiddenApps)) }
    private func group(_ app: HelixGame) -> String? { groups[app.key] }
    private func groupNames(in apps: [HelixGame]) -> [String] {
        Array(Set(apps.compactMap(group))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var filteredApps: [HelixGame] {
        let apps = sortedApps
        if searchContext.debouncedQuery.isEmpty {
            return apps
        } else {
            return apps.filter { app in
                HelixHomeView.matches(app, searchContext.debouncedQuery)
            }
        }
    }
    
    var filteredHiddenApps: [HelixGame] {
        let apps = sortedHiddenApps
        if searchContext.debouncedQuery.isEmpty || !sharedModel.isHiddenAppUnlocked {
            return apps
        } else {
            return apps.filter { app in
                HelixHomeView.matches(app, searchContext.debouncedQuery)
            }
        }
    }
    
    /// Name, bundle ID, version or folder, so a duplicate copy can always be found.
    static func matches(_ app: HelixGame, _ q: String) -> Bool {
        let fields = [app.originalName ?? "", app.installedBundleId ?? "",
                      app.version ?? "", app.key]
        return fields.contains { $0.localizedCaseInsensitiveContains(q) }
    }

    init() {
        _installOptions = State(initialValue: [])
    }
    
    var body: some View {
        helixContent
        .alert("lc.common.error".loc, isPresented: $errorShow){
            Button("lc.common.ok".loc, action: {
            })
            Button("lc.common.copy".loc, action: {
                copyError()
            })
        } message: {
            Text(errorInfo)
        }
        .betterFileImporter(isPresented: $choosingIPA, types: [.ipa, .tipa], multiple: true, callback: { fileUrls in
            Task { await startInstallQueue(fileUrls) }
        }, onDismiss: {
            choosingIPA = false
        })
        .betterFileImporter(isPresented: Binding(get: { updateTarget != nil }, set: { if !$0 { updateTarget = nil } }),
                            types: [.ipa, .tipa], multiple: false, callback: { fileUrls in
            guard let url = fileUrls.first, let target = updateTarget else { return }
            updateTarget = nil
            Task { await startInstallApp(url, replacing: target.engine) }
        }, onDismiss: {
            updateTarget = nil
        })
        .alert("Update with a different app?", isPresented: $updateMismatchAlert.show) {
            Button("Replace it", role: .destructive) { updateMismatchAlert.close(result: true) }
            Button("Cancel", role: .cancel) { updateMismatchAlert.close(result: false) }
        } message: { Text(updateMismatchText) }
        .alert("lc.appList.installation".loc, isPresented: $installReplaceAlert.show) {
            ForEach(installOptions, id: \.self) { installOption in
                Button(role: installOption.isReplace ? .destructive : nil, action: {
                    installReplaceAlert.close(result: installOption)
                }, label: {
                    Text(installOption.isReplace ? installOption.nameOfFolderToInstall : "lc.appList.installAsNew".loc)
                })
            
            }
            Button(role: .cancel, action: {
                installReplaceAlert.close(result: nil)
            }, label: {
                Text("lc.appList.abortInstallation".loc)
            })
        } message: {
            Text("lc.appList.installReplaceTip".loc)
        }
        .alert("lc.webView.runApp".loc, isPresented: $runWhenMultitaskAlert.show) {
            Button(role: .destructive) {
                runWhenMultitaskAlert.close(result: true)
            } label: {
                Text("lc.common.continue".loc)
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                runWhenMultitaskAlert.close(result: false)
            }
        } message: {
            Text("lc.appBanner.confirmRunWhenMultitasking".loc)
        }
        .alert("lc.appList.generatedIconStyleSelector.title".loc, isPresented:$generatedIconStyleSelector.show) {
            Button {
                generatedIconStyleSelector.close(result: .Light)
            } label: {
                Text("lc.appList.generatedIconStyleSelector.light".loc)
            }
            Button {
                generatedIconStyleSelector.close(result: .Dark)
            } label: {
                Text("lc.appList.generatedIconStyleSelector.dark".loc)
            }
            Button {
                generatedIconStyleSelector.close(result: .Original)
            } label: {
                Text("lc.appList.generatedIconStyleSelector.original".loc)
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                generatedIconStyleSelector.close(result: nil)
            }
        }
        .textFieldAlert(
            isPresented: $webViewUrlInput.show,
            title:  "lc.appList.enterUrlTip".loc,
            text: $webViewUrlInput.initVal,
            placeholder: "scheme://",
            action: { newText in
                webViewUrlInput.close(result: newText)
            },
            actionCancel: {_ in
                webViewUrlInput.close(result: nil)
            }
        )
        .textFieldAlert(
            isPresented: $installUrlInput.show,
            title:  "lc.appList.installUrlInputTip".loc,
            text: $installUrlInput.initVal,
            placeholder: "https://",
            action: { newText in
                installUrlInput.close(result: newText)
            },
            actionCancel: {_ in
                installUrlInput.close(result: nil)
            }
        )
        .fullScreenCover(isPresented: $webViewOpened) {
            LCWebView(url: $webViewURL, isPresent: $webViewOpened, itmsServicesHandler: { urlStr in
                await installFromPlist(urlStr: urlStr)
            })
        }
        .fullScreenCover(isPresented: $safariViewOpened) {
            SafariView(url: $safariViewURL)
        }
        .sheet(isPresented: Binding(get: { sheetView != nil }, set: { if !$0 { sheetView = nil } })) {
            NavigationStack { sheetView }.preferredColorScheme(.dark).helixFocusScope("sheet", onBack: { sheetView = nil })
        }
        .sheet(isPresented: $helpPresent) {
            LCHelpView(isPresent: $helpPresent).helixFocusScope("sheet", onBack: { helpPresent = false })
        }
        .sheet(isPresented: $customSortViewPresent) {
            LCCustomSortView().helixFocusScope("sheet", onBack: { customSortViewPresent = false })
        }
        .onAppear() {
            HelixUpdates.shared.check()
            HelixWidgetData.publish(HelixLibrary.games(for: sharedModel.apps))
            if !isViewAppeared {
                if let webpageUrlStr = UserDefaults.standard.string(forKey: "webPageToOpen") {
                    Task { await openWebView(urlString: webpageUrlStr) }
                    UserDefaults.standard.set(nil, forKey: "webPageToOpen")
                }
                
                guard sharedModel.selectedTab == .library, let link = sharedModel.deepLink else { return }
                sharedModel.deepLink = nil
                handleURL(url: link)
                isViewAppeared = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            HelixUpdates.shared.check()
            HelixWidgetData.publish(HelixLibrary.games(for: sharedModel.apps))
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            HelixWidgetData.publish(HelixLibrary.games(for: sharedModel.apps))
        }
        .onChange(of: sharedModel.deepLink) { link in
            guard sharedModel.selectedTab == .library, let link else { return }
            sharedModel.deepLink = nil
            handleURL(url: link)
        }
        .onDrop(of: [.url], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                guard let url else { return }
                Task {
                    guard let urlToOpen = await webViewUrlInput.open(initVal: url.absoluteString), urlToOpen != "" else {
                        return
                    }
                    await openWebView(urlString: urlToOpen)
                }
            }
            return true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.InstallAppNotification)) { obj in
            if let obj2 = obj.object as? [String: Any], let installUrl = obj2["url"] as? URL {
                Task { await installFromUrl(urlStr: installUrl.absoluteString) }
            }
        }

    }
    

    
    // MARK: - Helix UI

    private var helixSelected: HelixGame? {
        let all = filteredApps + (sharedModel.isHiddenAppUnlocked ? filteredHiddenApps : [])
        return all.first { $0.id == selectedID } ?? filteredApps.first
    }

    private var helixFavourites: [HelixGame] {
        filteredApps.filter { HelixStats.shared.favourites.contains($0.id) }
    }

    private var helixRunning: [HelixGame] { filteredApps.filter { $0.isRunning } }

    @ViewBuilder
    /// Split in two so the type checker copes on slower machines (CI).
    private var helixContentCore: some View {
        GeometryReader { g in
            let landscape = g.size.width > g.size.height
            ZStack {
                if landscape && !filteredApps.isEmpty {
                    HelixCoverFlow(apps: filteredApps, selectedID: $selectedID,
                                   onPlay: { launchApp($0) }, onDetails: { detailApp = $0 },
                                   topBar: { helixTopBar }, menu: { helixMenu($0) })
                } else {
                    helixPortrait
                }
                if landscape && !filteredApps.isEmpty && detailApp == nil {
                    VStack {
                        Spacer()
                        HStack {
                            HelixPlayPill(onJoin: { joinPlayTogether($0) }, onOpen: { sharedModel.panel = .playTogether })
                            Spacer()
                        }
                    }
                    // Clear of the layout's bottom row (HelixLandscapeStyle.pillLift).
                    .padding(.leading, 20).padding(.bottom, HelixLandscapeStyle.pillLift(landscapeStyle, wide: sizeClass == .regular && g.size.width > 900))
                }
                if !landscape || detailApp != nil {
                    VStack {
                        Spacer()
                        HelixControllerHints(items: detailApp != nil
                            ? [(.up, String(localized: "Move")), (.select, HelixFocus.shared.focused == nil ? String(localized: "Play") : String(localized: "Select")), (.left, String(localized: "Previous / next game")), (.back, String(localized: "Back"))]
                            : [(.select, String(localized: "Play")), (.details, String(localized: "Details")), (.left, String(localized: "Browse")), (.tabNext, String(localized: "Settings"))])
                            .padding(.bottom, 14)
                    }
                    .animation(.smooth, value: detailApp?.id)
                }
                if installprogressVisible || installResult != nil {
                    VStack {
                        Spacer()
                        HelixInstallHUD(title: queueTotal > 1 ? String(localized: "\(installTitle) (\(queueIndex) of \(queueTotal))") : installTitle,
                                        stage: installStage, progress: Double(installProgressPercentage),
                                        determinate: installDeterminate, result: installResult)
                            .padding(.horizontal, 18).padding(.bottom, 24)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
                }
                if let app = detailApp {
                    HelixSlideCard(
                        app: app, back: String(localized: "Library"),
                        onPlay: { launchApp(app) },
                        onFolder: { openDataFolder(app) },
                        onCopyLink: { copyLaunchLink(app) },
                        onHomeScreen: { homeScreenApp = app },
                        onUninstall: app.isShared ? nil : { uninstallTarget = app },
                        onClose: { detailApp = nil; detailStartsInSettings = false },
                        startInSettings: detailStartsInSettings,
                        onUpdate: app.isShared ? nil : {
                            if app.isRunning { errorInfo = String(localized: "Close \(app.name) before updating it."); errorShow = true; return }
                            detailApp = nil; detailStartsInSettings = false
                            updateTarget = app
                        },
                        onSourceUpdate: app.isShared ? nil : { url in
                            detailApp = nil; detailStartsInSettings = false
                            Task { await updateFromSource(app, url: url) }
                        },
                        onStep: { stepCard($0) }
                    )
                    .id(app.id)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .background(Helix.ink)
        .background {
            // Keyboard shortcuts (iPad keyboards, Mac): search, Settings, Library.
            Group {
                Button("") { withAnimation(.smooth) { showSearch.toggle() } }.keyboardShortcut("f", modifiers: .command)
                Button("") { sharedModel.selectedTab = .settings }.keyboardShortcut(",", modifiers: .command)
                Button("") { sharedModel.selectedTab = .library }.keyboardShortcut("1", modifiers: .command)
            }
            .opacity(0).frame(width: 0, height: 0).allowsHitTesting(false)
        }
        .alert("\(safeOffer?.name ?? "This app") keeps failing", isPresented: Binding(get: { safeOffer != nil }, set: { if !$0 { safeOffer = nil } })) {
            Button("Launch in safe mode") {
                if let app = safeOffer { HelixSafeLaunch.begin(app); launchApp(app, skipSafeCheck: true) }
            }
            Button("Launch normally") {
                if let app = safeOffer { HelixAppStats.clearStreak(app.key); launchApp(app, skipSafeCheck: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It didn't open the last two times. Safe mode starts it once with its own tweaks and JIT switched off; your settings come back afterwards.")
        }
        .modifier(HelixVPNAlert(app: $vpnOffer) { launchApp($0, skipSafeCheck: true, skipVPNCheck: true) })
        .task { HelixStartup.libraryAppeared(); await HelixHubLink.adoptCertificate(); await installFromInbox() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await HelixHubLink.adoptCertificate(); await installFromInbox() } }
        }
        .alert("New collection", isPresented: Binding(get: { collectionForApp != nil }, set: { if !$0 { collectionForApp = nil } })) {
            TextField("Name", text: $collectionText)
            Button("Add") { if let app = collectionForApp { HelixCollections.set(collectionText, for: app) }; collectionForApp = nil }
            Button("Cancel", role: .cancel) { collectionForApp = nil }
        } message: { Text("Collections group apps into their own shelf and filter.") }
        .onChange(of: sharedModel.requestAddApp) { _, want in
            if want { choosingIPA = true; sharedModel.requestAddApp = false }
        }
    }

    var helixContent: some View {
        helixContentCore
        .dropDestination(for: URL.self) { urls, _ in
            let ipas = urls.filter { ["ipa", "tipa"].contains($0.pathExtension.lowercased()) }
            guard !ipas.isEmpty else { return false }
            Task { await installDropped(ipas) }
            return true
        }
        .preferredColorScheme(.dark)
        .tint(Helix.cream)
        .onAppear {
            if !didAppear { onAppear() }
        }
        .onReceive(HelixInput.shared.events) { handleKey($0) }
        // The host is opening a game and taking the session with it: open the same game here, joining.
        .onReceive(NotificationCenter.default.publisher(for: .HelixPlayTogetherFollow)) { note in
            followPlayTogether(note.object as? [String: String] ?? [:])
        }
        // Uninstalls asked for elsewhere (Settings → Storage) run through the same code as the card's.
        .onChange(of: HelixUninstallRequest.shared.pending) { _, request in
            guard let request else { return }
            HelixUninstallRequest.shared.pending = nil
            if let app = HelixLibrary.games(for: sharedModel.apps + sharedModel.hiddenApps).first(where: { $0.id == request.id }) {
                Task { await uninstall(app, deleteData: request.deleteData) }
            }
        }
        .task(id: (sharedModel.apps + sharedModel.hiddenApps).map(\.helixId)) {
            HelixDuplicates.shared.update(HelixLibrary.games(for: sharedModel.apps + sharedModel.hiddenApps))
            HelixStats.shared.migrateKeys(HelixLibrary.games(for: sharedModel.apps + sharedModel.hiddenApps))
        }
        .task(id: filteredApps.map(\.id)) {
            // Keep a real selection so the first tap on the highlighted tile opens its card.
            let ids = filteredApps.map(\.id)
            if selectedID == nil || !ids.contains(selectedID ?? "") { selectedID = ids.first }
        }
        .alert("Uninstall \(uninstallTarget?.name ?? "app")?", isPresented: Binding(
            get: { uninstallTarget != nil && !askDeleteData },
            set: { if !$0 && !askDeleteData { uninstallTarget = nil } }
        )) {
            Button("Uninstall", role: .destructive) {
                if let t = uninstallTarget, !t.installedContainers.isEmpty {
                    askDeleteData = true
                } else if let t = uninstallTarget {
                    uninstallTarget = nil
                    Task { await uninstall(t, deleteData: false) }
                }
            }
            Button("Cancel", role: .cancel) { uninstallTarget = nil }
        } message: {
            Text("The app is removed from Helix. You can keep or delete its saved data next.")
        }
        .alert("Add \(homeScreenApp?.name ?? "app") to your Home Screen", isPresented: Binding(
            get: { homeScreenApp != nil },
            set: { if !$0 { homeScreenApp = nil } }
        )) {
            Button("Continue") {
                if let app = homeScreenApp { Task { await addToHomeScreen(app) } }
                homeScreenApp = nil
            }
            Button("Cancel", role: .cancel) { homeScreenApp = nil }
        } message: {
            Text("Safari will download a small profile. Open Settings, then General, then VPN & Device Management, tap the profile and choose Install. The icon appears on your Home Screen and opens the app in Helix.")
        }
        .alert("Delete its data too?", isPresented: $askDeleteData) {
            Button("Delete data", role: .destructive) {
                let t = uninstallTarget
                uninstallTarget = nil
                if let t { Task { await uninstall(t, deleteData: true) } }
            }
            Button("Keep data") {
                let t = uninstallTarget
                uninstallTarget = nil
                if let t { Task { await uninstall(t, deleteData: false) } }
            }
        } message: {
            Text("Saves, settings and other files for this app.")
        }
    }

    // MARK: Portrait

    @ViewBuilder
    private var helixPortrait: some View {
        ZStack(alignment: .bottom) {
            HelixBackdrop(seed: helixSelected?.name ?? "Helix")
            if filteredApps.isEmpty && !(sharedModel.isHiddenAppUnlocked && !filteredHiddenApps.isEmpty) {
                helixEmptyState
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 26) {
                        if let app = helixSelected {
                            // The artwork reaches up behind the banner, which sits above the hero.
                            HelixHero(app: app, topInset: (helixBanner != nil ? 48 : 0) + (showSearch ? 48 : 0)) { launchApp(app) }
                                .contentShape(Rectangle())
                                .onTapGesture { detailApp = app }
                        }
                        HelixPlayShelf(onJoin: { joinPlayTogether($0) }, onOpen: { sharedModel.panel = .playTogether })
                        // Every app sits in exactly one shelf: Running, then Favourites, then its group.
                        if !shelfRunning.isEmpty {
                            HelixShelfView(title: String(localized: "Running"), apps: shelfRunning, selectedID: $selectedID,
                                           onOpen: { detailApp = $0 }, menu: { helixMenu($0) })
                        }
                        if !shelfFavourites.isEmpty {
                            HelixShelfView(title: String(localized: "Favourites"), apps: shelfFavourites, selectedID: $selectedID,
                                           onOpen: { detailApp = $0 }, menu: { helixMenu($0) })
                        }
                        ForEach(groupNames(in: shelfRemaining), id: \.self) { name in
                            HelixShelfView(title: name, apps: shelfRemaining.filter { group($0) == name }, selectedID: $selectedID,
                                           onOpen: { detailApp = $0 }, menu: { helixMenu($0) })
                        }
                        if !shelfRest.isEmpty {
                            HelixShelfView(title: shelfRestTitle, apps: shelfRest, selectedID: $selectedID,
                                           onOpen: { detailApp = $0 }, menu: { helixMenu($0) })
                        }
                        if sharedModel.isHiddenAppUnlocked && !filteredHiddenApps.isEmpty {
                            HelixShelfView(title: String(localized: "Hidden"), apps: filteredHiddenApps, selectedID: $selectedID,
                                           onOpen: { detailApp = $0 }, menu: { helixMenu($0) })
                        }
                    }
                    .padding(.bottom, 60)
                }
                .ignoresSafeArea(edges: .top)
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 40 } action: { _, past in
                    withAnimation(.easeOut(duration: 0.2)) { scrolled = past }
                }
            }

            helixTopBar
                .padding(.bottom, 22)
                .background {
                    // Scrolled content passes under here, so it needs a backing to read.
                    LinearGradient(stops: [.init(color: Helix.ink, location: 0), .init(color: Helix.ink, location: 0.9),
                                           .init(color: Helix.ink.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea(edges: .top)
                        .opacity(scrolled ? 1 : 0)
                        .allowsHitTesting(false)
                }
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var helixTopBar: some View {
        VStack(spacing: 10) {
            HelixTopBar(tab: $sharedModel.selectedTab) { helixBarActions }
            if let banner = helixBanner {
                Button { sharedModel.panel = .health } label: {
                    HStack(spacing: 8) {
                        Image(systemName: banner.status.icon)
                        Text(banner.text).lineLimit(1)
                        Spacer(minLength: 0)
                        Text("Fix").fontWeight(.bold)
                        Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                        if banner.status == .warn {
                            // Its own tap target inside the banner, so it doesn't open Health.
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.6))
                                .frame(width: 30, height: 38).contentShape(Rectangle())
                                .onTapGesture {
                                    if let e = HelixSigning.expiry {
                                        UserDefaults.standard.set(e.timeIntervalSince1970, forKey: "helix.expiryBannerDismissedFor")
                                    }
                                    withAnimation(.smooth) { bannerDismissTick += 1 }
                                }
                                .accessibilityLabel("Dismiss")
                                .padding(.trailing, -8)
                        }
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(banner.status.color)
                    .padding(.horizontal, 14).frame(height: 38)
                    .background(.black.opacity(0.55), in: Capsule())
                    .overlay(Capsule().strokeBorder(banner.status.color.opacity(0.4)))
                }
                .buttonStyle(HelixPressStyle())
                .padding(.horizontal, 18)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if showSearch {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.6))
                    TextField("Search apps", text: $searchContext.query)
                        .textFieldStyle(.plain).foregroundStyle(.white)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .focused($searchFocused)
                        .submitLabel(.search)
                    if !searchContext.query.isEmpty {
                        Button { searchContext.query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.5))
                        }
                        .buttonStyle(HelixPlainStyle()).accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 14).frame(height: 38)
                .background(.black.opacity(0.5), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.14)))
                // The whole capsule takes the tap, so nothing behind it (the artwork) can.
                .contentShape(Capsule())
                .onTapGesture { searchFocused = true }
                .padding(.horizontal, 18)
                .onAppear { searchFocused = true }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    @ViewBuilder
    private var helixBarActions: some View {
        if HelixHubLink.isAvailable {
            HelixHubBubble { HelixHubLink.open(delegate: self) }
        }
        if installprogressVisible {
            ProgressView().tint(.white).frame(width: 38, height: 38)
        } else {
            Menu {
                Button("lc.appList.installFromIpa".loc, systemImage: "doc.badge.plus") { choosingIPA = true }
                Button("lc.appList.installFromUrl".loc, systemImage: "link.badge.plus") {
                    Task { await startInstallFromUrl() }
                }
            } label: {
                HelixRoundLabel(icon: "plus")
            }
        }
        if HelixPlay.enabled {
            HelixRoundButton(icon: HelixPlay.shared.inSession ? "person.2.fill" : "person.2") { sharedModel.panel = .playTogether }
                .accessibilityLabel("Play Together")
        }
        HelixRoundButton(icon: "link") { Task { await onOpenWebViewTapped() } }
        HelixRoundButton(icon: showSearch ? "xmark" : "magnifyingglass") {
            withAnimation(.smooth) {
                showSearch.toggle()
                if !showSearch { searchContext.query = ""; searchFocused = false }
            }
        }
        Menu {
            Picker("Sort by", selection: $sharedAppSortManager.appSortType) {
                ForEach(AppSortType.allCases, id: \.self) { sortType in
                    Label(sortType.displayName, systemImage: sortType.systemImage).tag(sortType)
                }
            }
            .onChange(of: sharedAppSortManager.appSortType) { _, newValue in
                if newValue == .custom { customSortViewPresent = true }
            }
            if sharedAppSortManager.appSortType == .custom {
                Divider()
                Button {
                    customSortViewPresent = true
                } label: {
                    Label("lc.appList.sort.customManage".loc, systemImage: "slider.horizontal.3")
                }
            }
            if !sharedModel.hiddenApps.isEmpty {
                Divider()
                Button {
                    Task { await authenticateUser() }
                } label: {
                    Label(sharedModel.isHiddenAppUnlocked ? String(localized: "Hidden apps shown") : String(localized: "Show hidden apps"),
                          systemImage: sharedModel.isHiddenAppUnlocked ? "lock.open" : "lock")
                }
            }
        } label: {
            HelixRoundLabel(icon: "arrow.up.arrow.down")
        }
    }

    private var shelfRunning: [HelixGame] { helixRunning }
    private var shelfFavourites: [HelixGame] { helixFavourites.filter { !$0.isRunning } }

    /// Apps not already shown in Running or Favourites.
    private var shelfRemaining: [HelixGame] {
        let placed = Set((shelfRunning + shelfFavourites).map(\.id))
        return filteredApps.filter { !placed.contains($0.id) }
    }

    /// The apps no group claimed.
    private var shelfRest: [HelixGame] {
        guard !groupNames(in: shelfRemaining).isEmpty else { return shelfRemaining }
        return shelfRemaining.filter { group($0) == nil }
    }

    private var shelfRestTitle: String {
        groupNames(in: shelfRemaining).isEmpty && shelfRunning.isEmpty && shelfFavourites.isEmpty ? String(localized: "All apps") : String(localized: "Other")
    }

    /// Dismissing the expiry warning holds until the expiry date changes (a refresh) or the last 24 hours.
    private var expiryBannerDismissed: Bool {
        _ = bannerDismissTick
        guard let e = HelixSigning.expiry else { return false }
        let dismissedFor = UserDefaults.standard.double(forKey: "helix.expiryBannerDismissedFor")
        return abs(dismissedFor - e.timeIntervalSince1970) < 60 && e.timeIntervalSinceNow > 86_400
    }

    /// The Library banner: shown for something broken, or when Helix is about to expire.
    private var helixBanner: (status: HelixStatus, text: String)? {
        if let fail = health.checks.first(where: { $0.status == .fail }) { return (.fail, String(localized: "\(fail.title) needs attention")) }
        if health.checks.contains(where: { $0.id == "sign" && $0.status == .warn }), !expiryBannerDismissed {
            return (.warn, String(localized: "Helix expires soon: refresh it in SideStore"))
        }
        return nil
    }

    private var helixEmptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.stack.3d.up.slash").font(.system(size: 46, weight: .light))
            Text(searchContext.debouncedQuery.isEmpty ? "No apps yet" : "No matches").font(.title2.weight(.semibold))
            if searchContext.debouncedQuery.isEmpty {
                Text("Tap + to install an IPA.").font(.subheadline).foregroundStyle(.white.opacity(0.6))
            }
        }
        .foregroundStyle(Helix.cream)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Controller input, only while the Library is in front.
    /// The card is open and Left / Right was pressed: show the neighbouring game without closing it.
    private func stepCard(_ by: Int) {
        let apps = filteredApps
        guard let open = detailApp, let j = apps.firstIndex(where: { $0.id == open.id }) else { return }
        let k = min(max(j + by, 0), apps.count - 1)
        guard k != j else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        selectedID = apps[k].id
        detailStartsInSettings = false
        detailApp = apps[k]
    }

    private func handleKey(_ key: HelixKey) {
        guard sharedModel.selectedTab == .library, sheetView == nil, !choosingIPA else { return }
        // A card or panel is open: Helix's focus engine (HelixFocus) has the keys.
        guard detailApp == nil, HelixFocus.shared.activeScope == nil else { return }
        let apps = filteredApps
        guard !apps.isEmpty else { return }
        let i = apps.firstIndex { $0.id == selectedID } ?? 0
        switch key {
        case .left, .up: withAnimation(.snappy) { selectedID = apps[max(i - 1, 0)].id }
        case .right, .down: withAnimation(.snappy) { selectedID = apps[min(i + 1, apps.count - 1)].id }
        case .select: launchApp(apps[i])
        case .details: detailApp = apps[i]
        default: break
        }
    }

    /// Builds a Home Screen web-clip profile (icon, name, launch link) and hands it to Safari.
    func addToHomeScreen(_ app: HelixGame) async {
        guard let style = await promptForGeneratedIconStyle() else { return }
        let container = app.containers.count > 1 ? app.selectedContainer?.folderName : nil
        let config = app.webClipConfig(container: container, style: style)
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: config, format: .xml, options: 0)
            installMdm(data: data)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }

    private func openDataFolder(_ app: HelixGame) {
        // Wherever the folder lives (Helix's own data, or the shared App Group folder).
        guard let folder = app.selectedContainer?.containerURL,
              let url = URL(string: "shareddocuments://\(folder.path)") else { return }
        UIApplication.shared.open(url)
    }

    private func copyLaunchLink(_ app: HelixGame) {
        guard let path = app.bundleFolder else { return }
        var s = "helix://livecontainer-launch?bundle-name=\(path)"
        if let folder = app.selectedContainer?.folderName { s += "&container-folder-name=\(folder)" }
        UIPasteboard.general.string = s
    }

    @ViewBuilder
    private func helixMenu(_ app: HelixGame) -> some View {
        Button {
            launchApp(app)
        } label: {
            Label(app.isRunning ? "Resume" : "Play", systemImage: "play.fill")
        }
        if HelixPlay.enabled, app.playTogether != nil, !app.isRunning {
            Button {
                HelixPlay.shared.prepareLaunch(app)
                launchApp(app)
            } label: {
                Label("Host Play Together", systemImage: "person.2.fill")
            }
        }
        Button {
            detailStartsInSettings = true
            detailApp = app
        } label: {
            Label("Settings", systemImage: "gearshape")
        }
        Button {
            HelixStats.shared.toggleFavourite(app.id)
        } label: {
            Label(HelixStats.shared.favourites.contains(app.id) ? "Remove from favourites" : "Add to favourites",
                  systemImage: HelixStats.shared.favourites.contains(app.id) ? "star.slash" : "star")
        }
        Menu {
            Button("Automatic") { HelixCollections.set(nil, for: app) }
            ForEach(Array(Set(HelixCollections.allNames() + groupNames(in: HelixLibrary.games(for: sharedModel.apps)))).sorted(), id: \.self) { name in
                Button {
                    HelixCollections.set(name, for: app)
                } label: {
                    if HelixCollections.name(for: app) == name { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
            }
            Button("New collection…") { collectionText = ""; collectionForApp = app }
        } label: {
            Label("Collection", systemImage: "rectangle.stack")
        }
        if !app.isShared {
            Divider()
            Button(role: .destructive) {
                uninstallTarget = app
            } label: {
                Label("Uninstall", systemImage: "trash")
            }
        }
    }

    /// Join from the Library: the same game opens joining, or Helix joins itself (test sessions, stream games).
    func joinPlayTogether(_ peer: HelixPlayPeer) {
        switch HelixPlayJoin.plan(peer, games: HelixLibrary.games(for: sharedModel.apps + sharedModel.hiddenApps)) {
        case .launch(let game):
            HelixPlay.shared.prepareLaunch(game, join: peer)
            launchApp(game)
        case .inHelix:
            HelixPlay.shared.core.join(peer)
            sharedModel.panel = .playTogether
        case .needsGame(let name):
            errorInfo = "\(peer.name) is playing \(name). Add it to Helix to join them."
            errorShow = true
        }
    }

    func followPlayTogether(_ follow: [String: String]) {
        guard let bundle = follow["b"], let host = follow["id"], !host.isEmpty else { return }
        let name = follow["name"] ?? "The host"
        guard let game = HelixLibrary.games(for: sharedModel.apps + sharedModel.hiddenApps).first(where: { $0.bundleId == bundle }) else {
            errorInfo = "\(name) is playing \(follow["g"] ?? "a game"). Add it to Helix to join them."
            errorShow = true
            return
        }
        HelixPlay.shared.prepareLaunch(game, followDevice: host, name: name)
        launchApp(game)
    }

    func launchApp(_ app: HelixGame, skipSafeCheck: Bool = false, skipVPNCheck: Bool = false) {
        // However Play was pressed, the cartridge drops and clicks first; then this runs again for real.
        if !HelixLaunchDrop.shared.takeClearance(app.id) {
            HelixLaunchDrop.shared.drop(app.id) { launchApp(app, skipSafeCheck: skipSafeCheck, skipVPNCheck: skipVPNCheck) }
            return
        }
        if let folder = app.selectedContainer?.folderName, MultitaskManager.isUsing(container: folder) {
            // Already open in a Helix window (or one of LiveContainer's separate iPad windows): show it.
            if HelixWindows.shared.bringToFront(dataUUID: folder) || MultitaskWindowManager.openExistingAppWindow(dataUUID: folder) { return }
        }
        HelixPlay.shared.prepareGameLaunch(app)
        Task { @MainActor in
            if app.isLocked && !sharedModel.isHiddenAppUnlocked {
                do {
                    if !(try await LCUtils.authenticateUser()) { return }
                } catch {
                    errorInfo = error.localizedDescription
                    errorShow = true
                    return
                }
            }
            if app.alwaysSafe {
                // Safe mode every time: tweaks and JIT off for this launch, put back when Helix is in front again.
                HelixSafeLaunch.begin(app, keepJIT: app.safeKeepsJIT)
            } else if !skipSafeCheck, HelixSafeLaunch.shouldOffer(app) {
                safeOffer = app
                return
            }
            let multitask = app.launchesInMultitask
            let mode = multitask ? "multitask" : "classic"
            HelixLaunchLog.shared.record(app: app, mode: mode, ok: true)
            if let issue = HelixHealth.shared.preflight(app, multitask: multitask) {
                // A known problem: explain it now instead of failing inside the app.
                HelixLaunchLog.shared.markLastFailed(issue.raw)
                sharedModel.pendingIssue = issue
                return
            }
            if !skipVPNCheck, app.usesBuiltInJIT, !(await HelixVPN.isReachable()).helixRecordVPN() {
                // JIT would time out inside the game: say so here, while it's easy to fix.
                HelixLaunchLog.shared.markLastFailed("LocalDevVPN not connected")
                vpnOffer = app
                return
            }
            do {
                HelixRecents.mark(app.id)
                HelixStats.shared.recordLaunch(app.id)
                recents = HelixRecents.all()
                await HelixResign.waitIfSigning(app)
                if let container = app.selectedContainer {
                    let box = HelixContainerBox(container)
                    await Task.detached(priority: .userInitiated) { HelixSnapshots.takeIfDue(box.container) }.value
                }
                if let folder = app.selectedContainer?.folderName, !MultitaskManager.isUsing(container: folder),
                   HelixWindows.forgetStaleIPadWindows(dataUUID: folder) {
                    try? await Task.sleep(for: .milliseconds(500))
                }
                let began = Date()
                try await app.run()
                HelixAppStats.started(app.key, seconds: -began.timeIntervalSinceNow)
            } catch {
                let text = error.localizedDescription
                HelixLaunchLog.shared.markLastFailed(text)
                let issue = HelixExplain.issue(for: text)
                if issue.title == String(localized: "The app couldn't open") {
                    errorInfo = text
                    errorShow = true
                } else {
                    sharedModel.pendingIssue = issue
                }
            }
        }
    }

    func uninstall(_ app: HelixGame, deleteData: Bool) async {
        let containers = app.installedContainers
        do {
            guard let bundlePath = app.bundlePath else { throw CocoaError(.fileNoSuchFile) }
            let fm = FileManager.default
            try fm.removeItem(atPath: bundlePath)
            HelixHaptics.unclick()
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { removeApp(app: app.engine) }
            if deleteData {
                for container in containers {
                    let dataUUID = container.folderName
                    try fm.removeItem(at: LCPath.dataPath.appendingPathComponent(dataUUID))
                    LCUtils.removeAppKeychain(dataUUID: dataUUID)
                    sharedModel.appDataFolderNames.removeAll { $0 == dataUUID }
                }
            }
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }

    func onOpenWebViewTapped() async {
        guard let urlToOpen = await webViewUrlInput.open(), urlToOpen != "" else {
            return
        }
        await openWebView(urlString: urlToOpen)
        
    }
    func onAppear() {
        for app in sharedModel.apps {
            app.delegate = self
        }
        for app in sharedModel.hiddenApps {
            app.delegate = self
        }
        didAppear = true
    }
    
    
    func openWebView(urlString: String) async {
        guard var urlToOpen = URLComponents(string: urlString), urlToOpen.url != nil else {
            errorInfo = "lc.appList.urlInvalidError".loc
            errorShow = true
            return
        }
        if urlToOpen.scheme == nil || urlToOpen.scheme! == "" {
            urlToOpen.scheme = "https"
        }
        
        if urlToOpen.scheme?.lowercased() == "itms-services" {
            await installFromPlist(urlStr: urlString)
            return
        }
        
        if urlToOpen.scheme != "https" && urlToOpen.scheme != "http" {
            var appToLaunch : LCAppModel? = nil
            var appListsToConsider = [sharedModel.apps]
            if sharedModel.isHiddenAppUnlocked || !LCUtils.appGroupUserDefault.bool(forKey: "LCStrictHiding") {
                appListsToConsider.append(sharedModel.hiddenApps)
            }
            appLoop:
            for appList in appListsToConsider {
                for app in appList {
                    if let schemes = app.appInfo.urlSchemes() {
                        for scheme in schemes {
                            if let scheme = scheme as? String, scheme == urlToOpen.scheme {
                                appToLaunch = app
                                break appLoop
                            }
                        }
                    }
                }
            }


            guard let appToLaunch = appToLaunch else {
                errorInfo = "lc.appList.schemeCannotOpenError %@".localizeWithFormat(urlToOpen.scheme!)
                errorShow = true
                return
            }
            
            if appToLaunch.appInfo.isLocked && !sharedModel.isHiddenAppUnlocked {
                do {
                    if !(try await LCUtils.authenticateUser()) {
                        return
                    }
                } catch {
                    errorInfo = error.localizedDescription
                    errorShow = true
                    return
                }
            }
            
            do {
                try await appToLaunch.runApp(urlStr: urlToOpen.url!.absoluteString)
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
            }
            
            return
        }
        webViewURL = urlToOpen.url!
        if webViewOpened {
            webViewOpened = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: {
                webViewOpened = true
            })
        } else {
            webViewOpened = true
        }
    }


    
    /// IPAs dropped onto the Library: copied first, because installing removes its source file.
    func installDropped(_ urls: [URL]) async {
        var copies: [URL] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let copy = dir.appendingPathComponent(url.lastPathComponent)
            if (try? FileManager.default.copyItem(at: url, to: copy)) != nil { copies.append(copy) }
        }
        if !copies.isEmpty { await startInstallQueue(copies) }
    }

    /// Installs several IPAs one after another, with a running count.
    /// Installs IPAs waiting in the "To Install" folder (Files app, AirDrop).
    func installFromInbox() async {
        guard queueTotal == 0, !installprogressVisible else { return }
        let files = HelixInbox.pending()
        if !files.isEmpty { await startInstallQueue(files) }
        if let link = HelixHubLink.takePendingInstall() { await installFromUrl(urlStr: link) }
    }

    func startInstallQueue(_ urls: [URL]) async {
        queueTotal = urls.count
        for (i, url) in urls.enumerated() {
            queueIndex = i + 1
            await startInstallApp(url)
        }
        queueTotal = 0
        queueIndex = 0
    }

    func startInstallApp(_ fileUrl:URL, replacing target: LCAppModel? = nil) async {
        installTitle = target.map { String(localized: "Updating \($0.helixName)") } ?? String(localized: "Installing")
        installStage = String(localized: "Getting ready")
        installDeterminate = false
        installResult = nil
        withAnimation(.smooth) { self.installprogressVisible = true }
        do {
            try await installIpaFile(fileUrl, replacing: target)
            try? FileManager.default.removeItem(at: fileUrl)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            self.installprogressVisible = false
            finishInstall(ok: false, text: target == nil ? String(localized: "Couldn't install") : String(localized: "Couldn't update \(target!.helixName)"))
            HelixInbox.setAside(fileUrl)
        }
    }

    /// Shows the outcome for a moment, then hides the indicator.
    private func finishInstall(ok: Bool, text: String, updated: Bool = false) {
        withAnimation(.smooth) { installResult = (ok, text) }
        if ok && updated { HelixHaptics.doubleClick() }
        else { UINotificationFeedbackGenerator().notificationOccurred(ok ? .success : .error) }
        Task {
            try? await Task.sleep(for: .seconds(ok ? 2 : 3))
            withAnimation(.smooth) { installResult = nil }
        }
    }
    
    nonisolated func decompress(_ path: String, _ destination: String ,_ progress: Progress) async -> Int32 {
        helix_extract(path, destination, progress)
    }
    
    func installIpaFile(_ url:URL, replacing target: LCAppModel? = nil) async throws {
        let fm = FileManager()
        installStage = String(localized: "Unpacking")
        installDeterminate = true
        
        let installProgress = Progress.discreteProgress(totalUnitCount: 100)
        self.installProgressPercentage = 0.0
        self.installObserver = installProgress.observe(\.fractionCompleted) { p, v in
            DispatchQueue.main.async {
                self.installProgressPercentage = Float(p.fractionCompleted)
            }
        }
        let decompressProgress = Progress.discreteProgress(totalUnitCount: 100)
        installProgress.addChild(decompressProgress, withPendingUnitCount: 80)
        let payloadPath = fm.temporaryDirectory.appendingPathComponent("Payload")
        if fm.fileExists(atPath: payloadPath.path) {
            try fm.removeItem(at: payloadPath)
        }
        
        // decompress
        guard await decompress(url.path, fm.temporaryDirectory.path, decompressProgress) == 0 else {
            throw "lc.appList.urlFileIsNotIpaError".loc
        }
        installStage = String(localized: "Checking")
        installDeterminate = false

        let payloadContents = try fm.contentsOfDirectory(atPath: payloadPath.path)
        var appBundleName : String? = nil
        for fileName in payloadContents {
            if fileName.hasSuffix(".app") {
                appBundleName = fileName
                break
            }
        }
        guard let appBundleName = appBundleName else {
            throw "lc.appList.bundleNotFondError".loc
        }

        let appFolderPath = payloadPath.appendingPathComponent(appBundleName)
        
        guard let newAppInfo = LCAppInfo(bundlePath: appFolderPath.path) else {
            throw "lc.appList.infoPlistCannotReadError".loc
        }
        if let problem = HelixInspector.blocker(forAppAt: appFolderPath) {
            try? fm.removeItem(at: payloadPath)
            throw problem
        }

        var appRelativePath = "\(newAppInfo.bundleIdentifier()!.sanitizeNonACSII()).app"
        var outputFolder = LCPath.bundlePath.appendingPathComponent(appRelativePath)
        var appToReplace : LCAppModel? = nil
        // Folder exist! show alert for user to choose which bundle to replace
        var sameBundleIdApp = sharedModel.apps.filter { app in
            return app.appInfo.bundleIdentifier()! == newAppInfo.bundleIdentifier()
        }
        if sameBundleIdApp.count == 0 {
            sameBundleIdApp = sharedModel.hiddenApps.filter { app in
                return app.appInfo.bundleIdentifier()! == newAppInfo.bundleIdentifier()
            }
            
            // we found a hidden app, we need to authenticate before proceeding
            if sameBundleIdApp.count > 0 && !sharedModel.isHiddenAppUnlocked {
                do {
                    if !(try await LCUtils.authenticateUser()) {
                        self.installprogressVisible = false
                        return
                    }
                } catch {
                    errorInfo = error.localizedDescription
                    errorShow = true
                    self.installprogressVisible = false
                    return
                }
            }
            
        }
        
        var oldAside: URL? = nil
        if let target, let targetPath = target.appInfo.relativeBundlePath {
            // Update in place: same folder, same settings, no duplicate.
            if newAppInfo.bundleIdentifier() != target.appInfo.bundleIdentifier() {
                updateMismatchText = String(localized: "This IPA is \(newAppInfo.displayName() ?? "another app") (\(newAppInfo.bundleIdentifier() ?? "unknown")), not \(target.helixName) (\(target.appInfo.bundleIdentifier() ?? "unknown")). Its saves and settings will be kept either way.")
                guard await updateMismatchAlert.open() == true else {
                    self.installprogressVisible = false
                    try? fm.removeItem(at: payloadPath)
                    return
                }
            }
            outputFolder = (target.uiIsShared ? LCPath.lcGroupBundlePath : LCPath.bundlePath).appendingPathComponent(targetPath)
            appRelativePath = targetPath
            appToReplace = target
            HelixBackup.autoBackup(app: target.game)
            if fm.fileExists(atPath: outputFolder.path) {
                let aside = outputFolder.deletingLastPathComponent().appendingPathComponent(".helix-old-\(UUID().uuidString)")
                try fm.moveItem(at: outputFolder, to: aside)
                oldAside = aside
            }
        } else if fm.fileExists(atPath: outputFolder.path) || sameBundleIdApp.count > 0 {
            appRelativePath = "\(newAppInfo.bundleIdentifier()!)_\(Int(CFAbsoluteTimeGetCurrent())).app"
            
            self.installOptions = [AppReplaceOption(isReplace: false, nameOfFolderToInstall: appRelativePath)]
            
            for app in sameBundleIdApp {
                self.installOptions.append(AppReplaceOption(isReplace: true, nameOfFolderToInstall: app.appInfo.relativeBundlePath, appToReplace: app))
            }

            guard let installOptionChosen = await installReplaceAlert.open() else {
                // user cancelled
                self.installprogressVisible = false
                try fm.removeItem(at: payloadPath)
                return
            }
            
            if let appToReplace = installOptionChosen.appToReplace, appToReplace.uiIsShared {
                outputFolder = LCPath.lcGroupBundlePath.appendingPathComponent(installOptionChosen.nameOfFolderToInstall)
            } else {
                outputFolder = LCPath.bundlePath.appendingPathComponent(installOptionChosen.nameOfFolderToInstall)
            }
            appRelativePath = installOptionChosen.nameOfFolderToInstall
            appToReplace = installOptionChosen.appToReplace
            if installOptionChosen.isReplace {
                if let old = appToReplace { HelixBackup.autoBackup(app: old.game) }
                let aside = outputFolder.deletingLastPathComponent().appendingPathComponent(".helix-old-\(UUID().uuidString)")
                try fm.moveItem(at: outputFolder, to: aside)
                oldAside = aside
            }
        }
        // Move it! The old copy is only deleted once the new one is in place; if the move fails, it goes back.
        do {
            try fm.moveItem(at: appFolderPath, to: outputFolder)
        } catch {
            if let oldAside { try? fm.moveItem(at: oldAside, to: outputFolder) }
            throw error
        }
        if let oldAside { try? fm.removeItem(at: oldAside) }
        let finalNewApp = LCAppInfo(bundlePath: outputFolder.path)
        finalNewApp?.relativeBundlePath = appRelativePath
        
        guard let finalNewApp else {
            errorInfo = "lc.appList.appInfoInitError".loc
            errorShow = true
            return
        }
        
        // patch and sign it
        installStage = String(localized: "Signing")
        installDeterminate = false
        var signError : String? = nil
        var signSuccess = false
        await withUnsafeContinuation({ c in
            if appToReplace?.uiDontSign ?? false || LCUtils.appGroupUserDefault.bool(forKey: "LCDontSignApp") {
                finalNewApp.dontSign = true
            }
            finalNewApp.patchExecAndSignIfNeed(completionHandler: { success, error in
                signError = error
                signSuccess = success
                c.resume()
            }, progressHandler: { signProgress in
                installProgress.addChild(signProgress!, withPendingUnitCount: 20)
                DispatchQueue.main.async { self.installDeterminate = true }
            }, forceSign: false)
        })
        
        // we leave it unsigned even if signing failed
        if let signError {
            if signSuccess {
                errorInfo = "\("lc.appList.signSuccessWithError".loc)\n\n\(signError)"
            } else {
                errorInfo = signError.loc
            }
            errorShow = true
        }
        
        if let appToReplace {
            // copy previous configration to new app
            finalNewApp.autoSaveDisabled = true
            finalNewApp.isLocked = appToReplace.appInfo.isLocked
            finalNewApp.isHidden = appToReplace.appInfo.isHidden
            finalNewApp.isJITNeeded = appToReplace.appInfo.isJITNeeded
            finalNewApp.isShared = appToReplace.appInfo.isShared
            finalNewApp.spoofSDKVersion = appToReplace.appInfo.spoofSDKVersion
            finalNewApp.doSymlinkInbox = appToReplace.appInfo.doSymlinkInbox
            finalNewApp.containerInfo = appToReplace.appInfo.containerInfo
            finalNewApp.tweakFolder = appToReplace.appInfo.tweakFolder
            finalNewApp.selectedLanguage = appToReplace.appInfo.selectedLanguage
            finalNewApp.dataUUID = appToReplace.appInfo.dataUUID
            finalNewApp.orientationLock = appToReplace.appInfo.orientationLock
            finalNewApp.dontInjectTweakLoader = appToReplace.appInfo.dontInjectTweakLoader
            finalNewApp.hideLiveContainer = appToReplace.appInfo.hideLiveContainer
            finalNewApp.dontLoadTweakLoader = appToReplace.appInfo.dontLoadTweakLoader
            finalNewApp.doUseLCBundleId = appToReplace.appInfo.doUseLCBundleId
            finalNewApp.fixFilePickerNew = appToReplace.appInfo.fixFilePickerNew
            finalNewApp.fixLocalNotification = appToReplace.appInfo.fixLocalNotification
            finalNewApp.fixBackgroundTaskIdentifiers = appToReplace.appInfo.fixBackgroundTaskIdentifiers
            finalNewApp.helperProcessesSupport = appToReplace.appInfo.helperProcessesSupport
            finalNewApp.lastLaunched = appToReplace.appInfo.lastLaunched
            finalNewApp.jitLaunchScriptJs = appToReplace.appInfo.jitLaunchScriptJs
            finalNewApp.multitaskSpecified = appToReplace.appInfo.multitaskSpecified
            finalNewApp.classicMode = appToReplace.appInfo.classicMode
            finalNewApp.autoSaveDisabled = false
            finalNewApp.save()
            // Helix's own launch options live in the app's info file too.
            for key in ["helixLanguage", "helixArgs", "helixEnv"] {
                finalNewApp.setHelixOption(appToReplace.appInfo.helixOption(forKey: key), forKey: key)
            }
        } else {
            // enable SDK version spoof by defalut
            finalNewApp.spoofSDKVersion = true
        }
        finalNewApp.installationDate = Date.now
        installStage = String(localized: "Finishing")
        installDeterminate = false
        let doneText = appToReplace != nil ? String(localized: "Updated \(finalNewApp.displayName() ?? "app")") : String(localized: "Installed \(finalNewApp.displayName() ?? "app")")
        
        DispatchQueue.main.async {
            if let appToReplace {
                let newAppModel = LCAppModel(appInfo: finalNewApp, delegate: self)
                
                if appToReplace.uiIsHidden {
                    sharedModel.hiddenApps.removeAll { $0 == appToReplace }
                    sharedModel.hiddenApps.append(newAppModel)
                } else {
                    sharedModel.apps.removeAll { $0 == appToReplace }
                    sharedModel.apps.append(newAppModel)
                }

            } else {
                let newAppModel = LCAppModel(appInfo: finalNewApp, delegate: self)
                sharedModel.apps.append(newAppModel)
                
                // add url schemes
                if let urlSchemes = finalNewApp.urlSchemes(), urlSchemes.count > 0 {
                    UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                        .addObjects(from: urlSchemes as! [Any])
                }
            }

            self.installprogressVisible = false
            self.finishInstall(ok: signError == nil, text: signError == nil ? doneText : doneText + String(localized: ", with a signing warning"), updated: appToReplace != nil)
        }
    }
    
    func startInstallFromUrl() async {
        guard var installUrlStr = await installUrlInput.open()?.trimmingCharacters(in: .whitespacesAndNewlines),
              installUrlStr.count > 0 else {
            return
        }
        // An install link copied from another tool (helix://install?url=… or livecontainer://install?url=…, as
        // BariStore and others make them) installs the IPA it points to.
        if let link = URLComponents(string: installUrlStr), link.host?.lowercased() == "install",
           let scheme = link.scheme?.lowercased(), scheme == "helix" || scheme.hasPrefix("livecontainer"),
           let target = link.queryItems?.first(where: { $0.name == "url" })?.value, !target.isEmpty {
            installUrlStr = target
        }
        if let url = URL(string:installUrlStr), url.scheme?.lowercased() == "itms-services" {
            await installFromPlist(urlStr: installUrlStr)
            return
        }
        await installFromUrl(urlStr: installUrlStr)
    }
    
    func installFromPlist(urlStr: String) async {
        if self.installprogressVisible {
            return
        }
        

        
        var plistUrlStr = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
        
        if plistUrlStr.lowercased().hasPrefix("itms-services://") {
            if let urlComponents = URLComponents(string: plistUrlStr),
               let queryItems = urlComponents.queryItems,
               let urlParam = queryItems.first(where: { $0.name == "url" })?.value {
                plistUrlStr = urlParam
            } else {
                errorInfo = "lc.appList.plistInvalidError".loc
                errorShow = true
                return
            }
        }
        
        guard let plistUrl = URL(string: plistUrlStr) else {
            errorInfo = "lc.appList.urlInvalidError".loc
            errorShow = true
            return
        }
        
        do {
            let (data, _) = try await URLSession.shared.data(from: plistUrl)
            
            guard let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let items = plist["items"] as? [[String: Any]],
                  let firstItem = items.first,
                  let assets = firstItem["assets"] as? [[String: Any]] else {
                errorInfo = "lc.appList.plistParseError".loc
                errorShow = true
                return
            }
            
            var ipaUrlStr: String?
            for asset in assets {
                if let kind = asset["kind"] as? String, kind == "software-package",
                   let url = asset["url"] as? String {
                    ipaUrlStr = url
                    break
                }
            }
            
            guard let ipaUrlStr else {
                errorInfo = "lc.appList.plistNoIpaError".loc
                errorShow = true
                return
            }
            
            await installFromUrl(urlStr: ipaUrlStr)
            
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }
    
    func installFromUrl(urlStr: String) async {
        // ignore any install request if we are installing another app
        if self.installprogressVisible {
            return
        }
        

        
        guard var installUrl = URL(string: urlStr) else {
            errorInfo = "lc.appList.urlInvalidError".loc
            errorShow = true
            return
        }
        
        self.installprogressVisible = true
        defer {
            self.installprogressVisible = false
        }
        
        if installUrl.isFileURL {
            // install from local, we directly call local install method
            let fileExtension = installUrl.pathExtension.lowercased()
            if fileExtension != "ipa" && fileExtension != "tipa" {
                errorInfo = "lc.appList.urlFileIsNotIpaError".loc
                errorShow = true
                return
            }
            
            let fm = FileManager.default
            var didStartAccessing = false
            if !fm.isReadableFile(atPath: installUrl.path),
               let bookmarkData = LCUtils.appGroupUserDefault.data(forKey: "LCLaunchExtensionFileBookmark") {
                do {
                    var isStale = false
                    let resolvedURL = try URL(
                        resolvingBookmarkData: bookmarkData,
                        options: URL.BookmarkResolutionOptions(rawValue: 1 << 10),
                        relativeTo: nil,
                        bookmarkDataIsStale: &isStale
                    )
                    installUrl = resolvedURL
                    didStartAccessing = resolvedURL.startAccessingSecurityScopedResource()
                } catch {
                    errorInfo =  String(localized: "Failed to resolve shared IPA bookmark: \(error.localizedDescription)")
                    errorShow = true
                    return
                }
            }

            if !fm.isReadableFile(atPath: installUrl.path) && !didStartAccessing {
                didStartAccessing = installUrl.startAccessingSecurityScopedResource()
            }

            if !fm.isReadableFile(atPath: installUrl.path) && !didStartAccessing {
                errorInfo = "lc.appList.ipaAccessError".loc
                errorShow = true
                return
            }
            
            defer {
                if didStartAccessing {
                    installUrl.stopAccessingSecurityScopedResource()
                }
            }
            
            do {
                try await installIpaFile(installUrl)
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
            }
            
            do {
                // delete ipa if it's in inbox
                var shouldDelete = false
                if let documentsDirectory = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
                    let inboxURL = documentsDirectory.appendingPathComponent("Inbox")
                    shouldDelete = installUrl.deletingLastPathComponent().standardizedFileURL == inboxURL.standardizedFileURL
                }
                if shouldDelete {
                    try fm.removeItem(at: installUrl)
                }
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
            }
            return
        }
        
        do {
            let fileManager = FileManager.default
            let destinationURL = fileManager.temporaryDirectory.appendingPathComponent(installUrl.lastPathComponent)
            if fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }
            
            try await downloadHelper.download(url: installUrl, to: destinationURL)
            if downloadHelper.cancelled {
                return
            }
            try await installIpaFile(destinationURL)
            try fileManager.removeItem(at: destinationURL)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
        
    }
    
    /// Update alerts: download the newer version from a source and install it in place (data kept).
    func updateFromSource(_ app: HelixGame, url: URL) async {
        if app.isRunning { errorInfo = String(localized: "Close \(app.name) before updating it."); errorShow = true; return }
        if installprogressVisible { return }
        let name = url.pathExtension.lowercased() == "ipa" ? url.lastPathComponent : "\(app.bundleId).ipa"
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: destination)
        do {
            if url.isFileURL {
                try FileManager.default.copyItem(at: url, to: destination)   // a source on this device
            } else {
                try await downloadHelper.download(url: url, to: destination)
                if downloadHelper.cancelled { return }
            }
        } catch {
            errorInfo = String(localized: "Couldn't download the update: \(error.localizedDescription)")
            errorShow = true
            return
        }
        await startInstallApp(destination, replacing: app.engine)
    }

    func removeApp(app: LCAppModel) {
        DispatchQueue.main.async {
            sharedModel.apps.removeAll { now in
                return app == now
            }
            sharedModel.hiddenApps.removeAll { now in
                return app == now
            }
            
        }
    }
    
    func changeAppVisibility(app: LCAppModel) {
        DispatchQueue.main.async {
            if app.appInfo.isHidden {
                sharedModel.apps.removeAll { now in
                    return app == now
                }
                if !sharedModel.hiddenApps.contains(app) {
                    sharedModel.hiddenApps.append(app)
                }
                UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                    .removeObjects(in: app.appInfo.urlSchemes() as! [Any])
            } else {
                sharedModel.hiddenApps.removeAll { now in
                    return app == now
                }
                if !sharedModel.apps.contains(app) {
                    sharedModel.apps.append(app)
                }
                UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                    .addObjects(from: app.appInfo.urlSchemes() as! [Any])
            }
            
        }
    }
    
    func launchAppWithBundleId(bundleId : String, container : String?, urlStr: String? = nil, forceJIT: Bool? = nil) async {
        if bundleId == "" {
            return
        }
        var appFound : LCAppModel? = nil
        var isFoundAppLocked = false
        for app in sharedModel.apps {
            if app.appInfo.relativeBundlePath == bundleId {
                appFound = app
                if app.appInfo.isLocked {
                    isFoundAppLocked = true
                }
                break
            }
        }
        if appFound == nil && !LCUtils.appGroupUserDefault.bool(forKey: "LCStrictHiding") {
            for app in sharedModel.hiddenApps {
                if app.appInfo.relativeBundlePath == bundleId {
                    appFound = app
                    isFoundAppLocked = true
                    break
                }
            }
        }
        
        if appFound == nil && bundleId == "builtinSideStore" {
            appFound = LCAppModel(appInfo: BuiltInSideStoreAppInfo.shared)
        }
        
        if isFoundAppLocked && !sharedModel.isHiddenAppUnlocked {
            do {
                let result = try await LCUtils.authenticateUser()
                if !result {
                    return
                }
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
                return
            }
        }
        
        guard let appFound else {
            errorInfo = "lc.appList.appNotFoundError".loc
            errorShow = true
            return
        }

        do {
            try await appFound.runApp(multitask: nil, containerFolderName: container, urlStr: urlStr, forceJIT: forceJIT)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
        
    }
    
    func authenticateUser() async {
        do {
            if !(try await LCUtils.authenticateUser()) {
                return
            }
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            return
        }
    }
    
    func jitLaunch(appName: String, classicMode: UInt) async {
        await jitLaunch(withScript: "", appName: appName, classicMode: classicMode)
    }

    func jitLaunch(withScript script: String, appName: String, classicMode: UInt) async {
        let ok = await HelixJITSession.shared.run(script: script.isEmpty ? nil : script, appName: appName)
        guard ok else {
            UserDefaults.standard.removeObject(forKey: "selected")
            return
        }
        LCSharedUtils.launchToGuestApp(withClassicMode: classicMode)
    }
    
    func jitLaunch(withPID pid: Int, withScript script: String? = nil, appName: String) async {
        await MainActor.run {
            if let url = HelixJIT.stikDebugURL(bundleID: Bundle.main.bundleIdentifier!, pid: pid, script: script) {
                UIApplication.shared.open(url)
            }
        }
    }

    func showRunWhenMultitaskAlert() async -> Bool? {
        return await runWhenMultitaskAlert.open()
    }
    
    func installMdm(data: Data) {
        safariViewURL = URL(string:"data:application/x-apple-aspen-config;base64,\(data.base64EncodedString())")!
        safariViewOpened = true
    }
    
    func openNavigationView(view: AnyView) {
        sheetView = view
    }
    
    func promptForGeneratedIconStyle() async -> GeneratedIconStyle? {
        if #available(iOS 18.0, *) {
            return await generatedIconStyleSelector.open()
        } else {
            return .Light
        }
        
    }
    
    func closeNavigationView() {
        sheetView = nil
    }
    
    func copyError() {
        UIPasteboard.general.string = errorInfo
    }
    
    func handleURL(url : URL) {
        if url.isFileURL {
            Task { await installFromUrl(urlStr: url.absoluteString) }
            return
        }
        
        // helix://hub/refresh (the HelixHub widget and Lock Screen control): open HelixHub, which takes it from there.
        if url.host == "hub" && HelixHubLink.isAvailable {
            let action = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            LCUtils.openSideStore(delegate: self, urlStr: action.isEmpty ? nil : "sidestore://helixhub-\(action)")
            return
        }

        if url.scheme == "sidestore" && UserDefaults.sideStoreExist() {
            UserDefaults.standard.setValue(url.absoluteString, forKey: "launchAppUrlScheme")
            LCUtils.openSideStore(delegate: self)
            return
        }
        
        if url.host == "open-web-page" || url.host == "open-url" {
            if let urlComponent = URLComponents(url: url, resolvingAgainstBaseURL: false), let queryItem = urlComponent.queryItems?.first {
                if queryItem.value?.isEmpty ?? true {
                    return
                }
                
                if let decodedData = Data(base64Encoded: queryItem.value ?? ""),
                   let decodedUrl = String(data: decodedData, encoding: .utf8) {
                    Task { await openWebView(urlString: decodedUrl) }
                }
            }
        } else if url.host == "livecontainer-launch" {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                var bundleId : String? = nil
                var containerName : String? = nil
                var forceJIT: Bool? = nil
                var urlStr: String? = nil
                for queryItem in components.queryItems ?? [] {
                    if queryItem.name == "bundle-name", let bundleId1 = queryItem.value {
                        bundleId = bundleId1
                    } else if queryItem.name == "container-folder-name", let containerName1 = queryItem.value {
                        containerName = containerName1
                    } else if queryItem.name == "jit", let forceJIT1 = queryItem.value {
                        if forceJIT1 == "true" {
                            forceJIT = true
                        } else if forceJIT1 == "false" {
                            forceJIT = false
                        }
                    } else if queryItem.name == "open-url" {
                        if let decodedData = Data(base64Encoded: queryItem.value ?? ""),
                           let decodedUrl = String(data: decodedData, encoding: .utf8) {
                            urlStr = decodedUrl
                        }
                    }
                }
                if let bundleId, bundleId != "ui"{
                    Task { await launchAppWithBundleId(bundleId: bundleId, container: containerName, urlStr: urlStr, forceJIT: forceJIT) }
                }
            }
        } else if url.host == "install" {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                var installUrl : String? = nil
                for queryItem in components.queryItems ?? [] {
                    if queryItem.name == "url", let installUrl1 = queryItem.value {
                        installUrl = installUrl1
                    }
                }
                if let installUrl {
                    Task { await installFromUrl(urlStr: installUrl) }
                }
            }
        }
    }
    
}

extension View {
    func apply<V: View>(@ViewBuilder _ block: (Self) -> V) -> V { block(self) }
}

/// Lets a container be snapshotted off the main thread.
final class HelixContainerBox: @unchecked Sendable {
    let container: LCContainer
    init(_ container: LCContainer) { self.container = container }
}
