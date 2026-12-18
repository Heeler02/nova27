import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

enum HomeIconTheme: String, CaseIterable, Codable {
    case standard = "Default"
    case dark = "Dark"
    case clear = "Clear"
    case tinted = "Tinted"
}

enum WallpaperPreset: String, CaseIterable, Codable {
    case liquidBlue = "Liquid Blue"
    case obsidianAurora = "Obsidian"
    case sunsetGlass = "Sunset"
    case emeraldDepth = "Emerald"
    case customPhoto = "Photo"
}

struct InstalledApp: Identifiable, Codable, Equatable {
    var id: String { bundleID }
    let name: String
    let bundleID: String
    let isSystem: Bool
    let category: String
}

final class NowPlayingManager: ObservableObject {
    static let shared = NowPlayingManager()

    @Published var isPlaying: Bool = false
    @Published var trackTitle: String = "Not Playing"
    @Published var artistName: String = "YouTube & Apple Music"
    @Published var artwork: UIImage? = nil

    private var mrBundle: CFBundle?
    private var getInfoFn: (@convention(c) (DispatchQueue, @escaping ([String: Any]) -> Void) -> Void)?
    private var getPlayingFn: (@convention(c) (DispatchQueue, @escaping (Bool) -> Void) -> Void)?
    private var sendCmdFn: (@convention(c) (UInt32, UnsafeRawPointer?) -> Bool)?

    init() {
        let url = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/MediaRemote.framework") as CFURL
        if let bundle = CFBundleCreate(kCFAllocatorDefault, url) {
            mrBundle = bundle
            if let p1 = CFBundleGetFunctionPointerForName(bundle, "MRMediaRemoteGetNowPlayingInfo" as CFString) {
                getInfoFn = unsafeBitCast(p1, to: (@convention(c) (DispatchQueue, @escaping ([String: Any]) -> Void) -> Void).self)
            }
            if let p2 = CFBundleGetFunctionPointerForName(bundle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying" as CFString) {
                getPlayingFn = unsafeBitCast(p2, to: (@convention(c) (DispatchQueue, @escaping (Bool) -> Void) -> Void).self)
            }
            if let p3 = CFBundleGetFunctionPointerForName(bundle, "MRMediaRemoteSendCommand" as CFString) {
                sendCmdFn = unsafeBitCast(p3, to: (@convention(c) (UInt32, UnsafeRawPointer?) -> Bool).self)
            }
        }
    }

    func startIfAuthorized() {
        refreshState()
    }

    func refreshState() {
        getPlayingFn?(DispatchQueue.main) { [weak self] playing in
            self?.isPlaying = playing
        }
        getInfoFn?(DispatchQueue.main) { [weak self] info in
            guard let self = self else { return }
            if let title = info["kMRMediaRemoteNowPlayingInfoTitle"] as? String, !title.isEmpty {
                self.trackTitle = title
                self.artistName = (info["kMRMediaRemoteNowPlayingInfoArtist"] as? String) ?? "Now Playing"
                if let artData = info["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data,
                   let img = UIImage(data: artData) {
                    self.artwork = img
                } else {
                    self.artwork = nil
                }
            } else {
                self.trackTitle = "Not Playing"
                self.artistName = "YouTube & Apple Music"
                self.artwork = nil
            }
        }
    }

    func togglePlayPause() {
        _ = sendCmdFn?(2, nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.refreshState() }
    }

    func nextTrack() {
        _ = sendCmdFn?(4, nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.refreshState() }
    }

    func previousTrack() {
        _ = sendCmdFn?(5, nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.refreshState() }
    }
}

final class AppScanner: ObservableObject {
    static let shared = AppScanner()
    private var iconCache: [String: UIImage] = [:]
    private var darkGlyphCache: [String: UIImage] = [:]
    private var appStoreFetchInProgress = Set<String>()
    private let ciContext = CIContext()

    @Published var iconRefreshTrigger = UUID()

    func getAllInstalledApps() -> [InstalledApp] {
        var proxies: [NSObject] = []
        if let workspaceClass = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type,
           let workspace = workspaceClass.perform(NSSelectorFromString("defaultWorkspace"))?.takeUnretainedValue() as? NSObject {
            if let list1 = workspace.perform(NSSelectorFromString("allInstalledApplications"))?.takeUnretainedValue() as? [NSObject] {
                proxies.append(contentsOf: list1)
            }
            if proxies.isEmpty, let list2 = workspace.perform(NSSelectorFromString("allApplications"))?.takeUnretainedValue() as? [NSObject] {
                proxies.append(contentsOf: list2)
            }
            let typeSel = NSSelectorFromString("applicationsOfType:")
            if workspace.responds(to: typeSel) {
                typealias TypeMethod = @convention(c) (AnyObject, Selector, UInt) -> [NSObject]?
                let imp = workspace.method(for: typeSel)
                let method = unsafeBitCast(imp, to: TypeMethod.self)
                if let userApps = method(workspace, typeSel, 0) { proxies.append(contentsOf: userApps) }
                if let sysApps = method(workspace, typeSel, 1) { proxies.append(contentsOf: sysApps) }
            }
        }

        var results: [InstalledApp] = []
        var seenIDs = Set<String>()

        for proxy in proxies {
            let bundleID = (proxy.perform(NSSelectorFromString("applicationIdentifier"))?.takeUnretainedValue() as? String) ?? ""
            let appType = (proxy.perform(NSSelectorFromString("applicationType"))?.takeUnretainedValue() as? String) ?? ""
            let localizedName = (proxy.perform(NSSelectorFromString("localizedName"))?.takeUnretainedValue() as? String) ?? bundleID

            if bundleID.isEmpty || seenIDs.contains(bundleID) || bundleID == "com.nova27.launcher" { continue }
            if appType == "Internal" || appType == "Hidden" { continue }

            seenIDs.insert(bundleID)
            let isSys = (appType == "System" || bundleID.hasPrefix("com.apple."))
            results.append(InstalledApp(
                name: localizedName,
                bundleID: bundleID,
                isSystem: isSys,
                category: categorize(bundleID: bundleID, isSystem: isSys)
            ))
        }

        if results.isEmpty { return fallbackApps() }
        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func fallbackApps() -> [InstalledApp] {
        let common: [(String, String, Bool)] = [
            ("App Store", "com.apple.AppStore", true), ("Calendar", "com.apple.mobilecal", true),
            ("Camera", "com.apple.camera", true), ("Clock", "com.apple.mobiletimer", true),
            ("FaceTime", "com.apple.facetime", true), ("Files", "com.apple.DocumentsApp", true),
            ("Health", "com.apple.Health", true), ("Mail", "com.apple.mobilemail", true),
            ("Maps", "com.apple.Maps", true), ("Messages", "com.apple.MobileSMS", true),
            ("Music", "com.apple.Music", true), ("Notes", "com.apple.mobilenotes", true),
            ("Phone", "com.apple.mobilephone", true), ("Photos", "com.apple.mobileslideshow", true),
            ("Safari", "com.apple.mobilesafari", true), ("Settings", "com.apple.Preferences", true),
            ("Shortcuts", "com.apple.shortcuts", true), ("Weather", "com.apple.weather", true)
        ]
        return common.map { InstalledApp(name: $0.0, bundleID: $0.1, isSystem: $0.2, category: categorize(bundleID: $0.1, isSystem: $0.2)) }
    }

    private func categorize(bundleID: String, isSystem: Bool) -> String {
        let lower = bundleID.lowercased()
        if lower.contains("sms") || lower.contains("mail") || lower.contains("safari") || lower.contains("discord") || lower.contains("instagram") || lower.contains("twitter") || lower.contains("whatsapp") || lower.contains("reddit") || lower.contains("snapchat") || lower.contains("tiktok") || lower.contains("facetime") {
            return "Social & Web"
        }
        if lower.contains("camera") || lower.contains("photo") || lower.contains("music") || lower.contains("youtube") || lower.contains("spotify") || lower.contains("tv") || lower.contains("podcast") || lower.contains("netflix") || lower.contains("game") || lower.contains("roblox") || lower.contains("recroom") || lower.contains("uyou") {
            return "Media & Games"
        }
        return isSystem ? "Apple & System" : "TrollStore & Apps"
    }

    func getRealIcon(for bundleID: String) -> UIImage? {
        if let cached = iconCache[bundleID] { return cached }
        let selector = NSSelectorFromString("_applicationIconImageForBundleIdentifier:format:scale:")
        if UIImage.responds(to: selector) {
            typealias IconMethod = @convention(c) (AnyClass, Selector, NSString, Int32, CGFloat) -> UIImage?
            let imp = UIImage.method(for: selector)
            let method = unsafeBitCast(imp, to: IconMethod.self)
            if let img = method(UIImage.self, selector, bundleID as NSString, 2, UIScreen.main.scale) {
                iconCache[bundleID] = img
                return img
            }
        }
        fetchFromAppleAppStore(bundleID: bundleID)
        return nil
    }

    private func fetchFromAppleAppStore(bundleID: String) {
        let endpoint = "https://" + "apple.com" + bundleID
        guard !bundleID.hasPrefix("com.apple."), !appStoreFetchInProgress.contains(bundleID), let lookupURL = URL(string: endpoint) else { return }
        appStoreFetchInProgress.insert(bundleID)
        URLSession.shared.dataTask(with: lookupURL) { [weak self] data, _, _ in
            guard let self = self, let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [[String: Any]], let first = results.first,
                  let artStr = (first["artworkUrl512"] as? String) ?? (first["artworkUrl100"] as? String),
                  let artURL = URL(string: artStr) else { return }
            URLSession.shared.dataTask(with: artURL) { imgData, _, _ in
                guard let imgData = imgData, let downloaded = UIImage(data: imgData) else { return }
                DispatchQueue.main.async {
                    self.iconCache[bundleID] = downloaded
                    self.darkGlyphCache.removeValue(forKey: bundleID)
                    self.iconRefreshTrigger = UUID()
                }
            }.resume()
        }.resume()
    }

    func getDarkGlassyGlyph(for bundleID: String) -> UIImage? {
        if let cached = darkGlyphCache[bundleID] { return cached }
        guard let raw = getRealIcon(for: bundleID), let ciInput = CIImage(image: raw) else { return nil }
        let colorFilter = CIFilter.colorControls()
        colorFilter.inputImage = ciInput
        colorFilter.saturation = 1.65; colorFilter.contrast = 1.65; colorFilter.brightness = -0.22
        guard let output = colorFilter.outputImage, let cgImg = ciContext.createCGImage(output, from: output.extent) else { return raw }
        let processed = UIImage(cgImage: cgImg, scale: raw.scale, orientation: raw.imageOrientation)
        darkGlyphCache[bundleID] = processed
        return processed
    }

    func launch(bundleID: String) {
        guard let workspaceClass = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type,
              let workspace = workspaceClass.perform(NSSelectorFromString("defaultWorkspace"))?.takeUnretainedValue() as? NSObject else { return }
        let selector = NSSelectorFromString("openApplicationWithBundleID:")
        if workspace.responds(to: selector) { workspace.perform(selector, with: bundleID) }
    }

    func saveWallpaperImage(_ image: UIImage) {
        guard let data = image.jpegData(compressionQuality: 0.9), let url = wallpaperFileURL() else { return }
        try? data.write(to: url)
    }

    func loadWallpaperImage() -> UIImage? {
        guard let url = wallpaperFileURL(), let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    private func wallpaperFileURL() -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("Nova27_CustomWallpaper.jpg")
    }
}

struct MusicVisualizerBars: View {
    let isPlaying: Bool
    let tint: Color
    @State private var phase = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(tint)
                    .frame(width: 2.2, height: isPlaying ? (phase ? [12, 6, 14, 8][idx] : [5, 13, 7, 12][idx]) : 4)
            }
        }
        .animation(isPlaying ? .easeInOut(duration: 0.42).repeatForever(autoreverses: true) : .default, value: phase)
        .onAppear { phase = true }
    }
}

@main
struct Nova27App: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
                .statusBar(hidden: true)
        }
    }
}
struct ContentView: View {
    @ObservedObject private var scanner = AppScanner.shared
    @ObservedObject private var music = NowPlayingManager.shared

    @State private var isLocked = true
    @State private var unlockDragOffset: CGFloat = 0
    @State private var currentPage = 1
    @State private var islandExpanded = false
    @State private var showDynamicIsland = true
    @State private var showControlCenter = false
    @State private var showCustomizeSheet = false
    @State private var searchText = ""
    @State private var currentTime = Date()

    @State private var batteryLevel: Int = 100
    @State private var isCharging: Bool = false
    @State private var islandTimerSeconds: Int = 0
    @State private var islandTimerRunning: Bool = false
    @State private var ccAirplane = false
    @State private var ccWifi = true
    @State private var ccBluetooth = true
    @State private var ccCellular = true
    @State private var ccRotationLock = false
    @State private var ccFocusMode = false
    @State private var ccBrightness: Double = Double(UIScreen.main.brightness)
    @State private var ccVolume: Double = 0.7

    @State private var iconTheme: HomeIconTheme = .dark
    @State private var useiOS27Redesigns: Bool = true
    @State private var tintHue: Double = 0.08
    @State private var tintSaturation: Double = 0.90
    @State private var darkWallpaperDim: Bool = false
    @State private var wallpaperPreset: WallpaperPreset = .liquidBlue
    @State private var customWallpaperImage: UIImage? = nil

    @State private var allInstalledApps: [InstalledApp] = []
    @State private var homeApps: [InstalledApp] = []

    private let homeStorageKey = "Nova27_SavedHomeApps_v18"
    private let themeStorageKey = "Nova27_IconTheme_v18"
    private let hueStorageKey = "Nova27_TintHue_v18"
    private let redesignStorageKey = "Nova27_Use27Icons_v18"
    private let wallpaperPresetKey = "Nova27_WallpaperPreset_v18"
    private let islandStorageKey = "Nova27_ShowIsland_v18"

    let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var activeTintColor: Color { Color(hue: tintHue, saturation: tintSaturation, brightness: 1.0) }

    var filteredLibraryApps: [InstalledApp] {
        if searchText.isEmpty { return allInstalledApps }
        return allInstalledApps.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.bundleID.localizedCaseInsensitiveContains(searchText)
        }
    }

    var groupedCategories: [(String, [InstalledApp])] {
        let groups = Dictionary(grouping: allInstalledApps, by: { $0.category })
        let order = ["Social & Web", "Media & Games", "TrollStore & Apps", "Apple & System"]
        return order.compactMap { key in
            guard let items = groups[key], !items.isEmpty else { return nil }
            return (key, items)
        }
    }

    var formattedIslandTimer: String {
        String(format: "%d:%02d", islandTimerSeconds / 60, islandTimerSeconds % 60)
    }

    var body: some View {
        ZStack {
            wallpaperLayer
                .overlay(Color.black.opacity(darkWallpaperDim ? 0.45 : 0.0))
                .ignoresSafeArea()

            if isLocked {
                lockScreenView
                    .offset(y: unlockDragOffset)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else {
                VStack(spacing: 0) {
                    topDynamicIslandBar.zIndex(20)
                    TabView(selection: $currentPage) {
                        widgetsPage.tag(0)
                        homeScreenPage.tag(1)
                        appLibraryPage.tag(2)
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))

                    HStack(spacing: 8) {
                        Image(systemName: "rectangle.grid.1x2.fill").font(.system(size: 9))
                            .foregroundColor(currentPage == 0 ? .white : .white.opacity(0.35))
                            .onTapGesture { withAnimation { currentPage = 0 } }
                        Circle().fill(currentPage == 1 ? Color.white : Color.white.opacity(0.35)).frame(width: 7, height: 7)
                            .onTapGesture { withAnimation { currentPage = 1 } }
                        Image(systemName: "square.grid.2x2.fill").font(.system(size: 9))
                            .foregroundColor(currentPage == 2 ? .white : .white.opacity(0.35))
                            .onTapGesture { withAnimation { currentPage = 2 } }
                    }
                    .padding(.vertical, 6).padding(.horizontal, 14)
                    .background(.ultraThinMaterial, in: Capsule()).padding(.bottom, 8)

                    floatingDock
                }
                .blur(radius: showControlCenter ? 14 : 0)
                .scaleEffect(showControlCenter ? 0.94 : 1.0)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: showControlCenter)
                .onTapGesture {
                    if islandExpanded {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) { islandExpanded = false }
                    }
                }
            }

            if showControlCenter {
                controlCenterOverlay.transition(.opacity.combined(with: .scale(scale: 1.05))).zIndex(50)
            }
        }
        .id(scanner.iconRefreshTrigger)
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
            updateBattery()
            reloadApps()
            music.startIfAuthorized()
        }
        .onReceive(timer) { now in
            currentTime = now
            updateBattery()
            music.refreshState()
            if islandTimerRunning && islandTimerSeconds > 0 {
                islandTimerSeconds -= 1
                if islandTimerSeconds == 0 { islandTimerRunning = false }
            }
        }
        .sheet(isPresented: $showCustomizeSheet) {
            CustomizeHomeSheet(
                homeApps: homeApps, iconTheme: $iconTheme, useiOS27Redesigns: $useiOS27Redesigns,
                showDynamicIsland: $showDynamicIsland, tintHue: $tintHue, tintSaturation: $tintSaturation,
                darkWallpaperDim: $darkWallpaperDim, wallpaperPreset: $wallpaperPreset,
                customWallpaperImage: $customWallpaperImage, activeTintColor: activeTintColor, onSave: savePreferences
            )
        }
    }

    @ViewBuilder
    var wallpaperLayer: some View {
        if wallpaperPreset == .customPhoto, let customImg = customWallpaperImage {
            Image(uiImage: customImg).resizable().scaledToFill().frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity).clipped()
        } else {
            switch wallpaperPreset {
            case .liquidBlue, .customPhoto:
                LinearGradient(colors: [Color(red: 0.06, green: 0.14, blue: 0.30), Color(red: 0.20, green: 0.08, blue: 0.28), Color(red: 0.04, green: 0.06, blue: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
            case .obsidianAurora:
                LinearGradient(colors: [Color(red: 0.04, green: 0.05, blue: 0.08), Color(red: 0.10, green: 0.16, blue: 0.24), .black], startPoint: .top, endPoint: .bottom)
            case .sunsetGlass:
                LinearGradient(colors: [Color(red: 0.42, green: 0.12, blue: 0.24), Color(red: 0.58, green: 0.24, blue: 0.12), Color(red: 0.10, green: 0.06, blue: 0.14)], startPoint: .topLeading, endPoint: .bottomTrailing)
            case .emeraldDepth:
                LinearGradient(colors: [Color(red: 0.04, green: 0.24, blue: 0.22), Color(red: 0.06, green: 0.14, blue: 0.28), Color(red: 0.03, green: 0.07, blue: 0.10)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }

    func reloadApps() {
        allInstalledApps = AppScanner.shared.getAllInstalledApps()
        loadState()
    }

    func updateBattery() {
        let raw = UIDevice.current.batteryLevel
        if raw >= 0 { batteryLevel = Int(raw * 100) }
        let state = UIDevice.current.batteryState
        isCharging = (state == .charging || state == .full)
    }

    var topDynamicIslandBar: some View {
        HStack(alignment: .top) {
            Text(currentTime, style: .time)
                .font(.system(size: 14, weight: .semibold)).frame(width: 68, alignment: .leading).padding(.top, 6)
            Spacer()
            if showDynamicIsland {
                Button {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.8)) { islandExpanded.toggle() }
                } label: {
                    VStack(spacing: 12) {
                        if !islandExpanded {
                            HStack(spacing: 8) {
                                if music.isPlaying || music.artwork != nil {
                                    if let art = music.artwork {
                                        Image(uiImage: art).resizable().scaledToFill().frame(width: 18, height: 18).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    } else {
                                        Image(systemName: "music.note").font(.system(size: 11, weight: .bold)).foregroundColor(.pink)
                                    }
                                    Spacer()
                                    MusicVisualizerBars(isPlaying: music.isPlaying, tint: iconTheme == .tinted ? activeTintColor : .pink)
                                } else if islandTimerSeconds > 0 {
                                    Image(systemName: "timer").font(.system(size: 11, weight: .bold)).foregroundColor(.orange)
                                    Spacer()
                                    Text(formattedIslandTimer).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundColor(.orange)
                                } else if isCharging {
                                    Image(systemName: "bolt.fill").font(.system(size: 11, weight: .bold)).foregroundColor(.green)
                                    Spacer()
                                    Text("\(batteryLevel)%").font(.system(size: 11, weight: .bold)).foregroundColor(.green)
                                } else {
                                    Circle().fill(Color(white: 0.14)).frame(width: 10, height: 10)
                                    Spacer()
                                    Image(systemName: "sparkles").font(.system(size: 10, weight: .semibold)).foregroundColor(iconTheme == .tinted ? activeTintColor : .cyan)
                                }
                            }
                            .padding(.horizontal, 12)
                            .frame(width: (music.isPlaying || islandTimerSeconds > 0) ? 142 : 114, height: 30)
                        } else {
                            VStack(spacing: 14) {
                                HStack(spacing: 12) {
                                    if let art = music.artwork {
                                        Image(uiImage: art).resizable().scaledToFill().frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    } else {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .frame(width: 48, height: 48)
                                            .overlay(Image(systemName: "music.note").foregroundColor(.white))
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(music.trackTitle).font(.subheadline.bold()).foregroundColor(.white).lineLimit(1)
                                        Text(music.artistName).font(.caption2).foregroundColor(.white.opacity(0.65)).lineLimit(1)
                                    }
                                    Spacer()
                                    MusicVisualizerBars(isPlaying: music.isPlaying, tint: .pink)
                                }

                                HStack(spacing: 28) {
                                    Button { music.previousTrack() } label: { Image(systemName: "backward.fill").font(.title3) }
                                    Button { music.togglePlayPause() } label: { Image(systemName: music.isPlaying ? "pause.fill" : "play.fill").font(.title2) }
                                    Button { music.nextTrack() } label: { Image(systemName: "forward.fill").font(.title3) }
                                }.foregroundColor(.white)

                                HStack(spacing: 10) {
                                    Button { islandExpanded = false; showCustomizeSheet = true } label: {
                                        Label("Style", systemImage: "paintbrush.fill").font(.caption.bold()).frame(maxWidth: .infinity).padding(.vertical, 8).background(Color.white.opacity(0.14), in: Capsule())
                                    }
                                    Button { islandExpanded = false; showControlCenter = true } label: {
                                        Label("Controls", systemImage: "switch.2").font(.caption.bold()).frame(maxWidth: .infinity).padding(.vertical, 8).background(Color.white.opacity(0.14), in: Capsule())
                                    }
                                    Button { islandExpanded = false; withAnimation { isLocked = true } } label: {
                                        Image(systemName: "lock.fill").font(.caption.bold()).padding(.horizontal, 14).padding(.vertical, 8).background(Color.white.opacity(0.14), in: Capsule())
                                    }
                                }.foregroundColor(.white)
                            }.padding(16).frame(width: 340)
                        }
                    }
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: islandExpanded ? 32 : 18, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
                }.buttonStyle(.plain)
            }
            Spacer()
            Button {
                islandExpanded = false
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { showControlCenter = true }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: ccWifi ? "wifi" : "wifi.slash")
                    Image(systemName: isCharging ? "battery.100.bolt" : "battery.100")
                }
                .font(.system(size: 12, weight: .semibold)).foregroundColor(isCharging ? .green : .white)
                .padding(.horizontal, 8).padding(.vertical, 5).background(Color.white.opacity(0.10), in: Capsule())
            }
            .frame(width: 68, alignment: .trailing).padding(.top, 2)
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
        .gesture(DragGesture().onEnded { value in
            if value.translation.height > 40 {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { showControlCenter = true }
            }
        })
    }

    var controlCenterOverlay: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea().onTapGesture {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { showControlCenter = false }
            }
            VStack(spacing: 18) {
                HStack {
                    Text("Control Center").font(.headline).foregroundColor(.white.opacity(0.9))
                    Spacer()
                    Button { withAnimation { showControlCenter = false } } label: {
                        Image(systemName: "xmark.circle.fill").font(.title2).foregroundColor(.white.opacity(0.75))
                    }
                }.padding(.horizontal, 24).padding(.top, 18)

                HStack(spacing: 16) {
                    VStack(spacing: 14) {
                        HStack(spacing: 14) {
                            ccCircleToggle(icon: "airplane", active: $ccAirplane, activeColor: .orange)
                            ccCircleToggle(icon: "antenna.radiowaves.left.and.right", active: $ccCellular, activeColor: .green)
                        }
                        HStack(spacing: 14) {
                            ccCircleToggle(icon: "wifi", active: $ccWifi, activeColor: .blue)
                            ccCircleToggle(icon: "wave.3.right", active: $ccBluetooth, activeColor: .blue)
                        }
                    }.padding(16).frame(maxWidth: .infinity).frame(height: 155).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            if let art = music.artwork {
                                Image(uiImage: art).resizable().scaledToFill().frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            } else {
                                Image(systemName: "music.note").font(.caption.bold()).padding(8).background(Color.pink.opacity(0.3), in: Circle())
                            }
                            Spacer()
                            MusicVisualizerBars(isPlaying: music.isPlaying, tint: .pink)
                        }
                        Spacer()
                        Text(music.trackTitle).font(.subheadline.bold()).lineLimit(1)
                        Text(music.artistName).font(.caption2).foregroundColor(.white.opacity(0.6)).lineLimit(1)
                        HStack(spacing: 20) {
                            Button { music.previousTrack() } label: { Image(systemName: "backward.fill") }
                            Button { music.togglePlayPause() } label: { Image(systemName: music.isPlaying ? "pause.fill" : "play.fill") }
                            Button { music.nextTrack() } label: { Image(systemName: "forward.fill") }
                        }.font(.body).foregroundColor(.white).frame(maxWidth: .infinity).padding(.top, 2)
                    }.padding(16).frame(maxWidth: .infinity).frame(height: 155).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                }.padding(.horizontal, 20)

                HStack(spacing: 16) {
                    VStack(spacing: 14) {
                        HStack(spacing: 14) {
                            ccCircleToggle(icon: "lock.rotation", active: $ccRotationLock, activeColor: .red)
                            Button { showControlCenter = false; showCustomizeSheet = true } label: {
                                Image(systemName: "paintbrush.fill").font(.title3).foregroundColor(.white).frame(width: 54, height: 54).background(Color.white.opacity(0.16), in: Circle())
                            }
                        }
                        Button { ccFocusMode.toggle() } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "moon.fill").font(.subheadline).foregroundColor(ccFocusMode ? .indigo : .white).frame(width: 34, height: 34).background(ccFocusMode ? Color.white : Color.white.opacity(0.16), in: Circle())
                                Text(ccFocusMode ? "Do Not Disturb" : "Focus").font(.caption.bold()).lineLimit(1)
                                Spacer()
                            }.padding(.horizontal, 10).frame(height: 54).background(ccFocusMode ? Color.indigo.opacity(0.55) : Color.white.opacity(0.12), in: Capsule())
                        }.foregroundColor(.white)
                    }.frame(maxWidth: .infinity)

                    HStack(spacing: 14) {
                        verticalCCSlider(value: $ccBrightness, icon: "sun.max.fill") { newVal in UIScreen.main.brightness = CGFloat(newVal) }
                        verticalCCSlider(value: $ccVolume, icon: "speaker.wave.2.fill") { _ in }
                    }.frame(maxWidth: .infinity)
                }.padding(.horizontal, 20)

                HStack(spacing: 16) {
                    ccQuickAppButton(icon: "camera.fill", bundleID: "com.apple.camera")
                    ccQuickAppButton(icon: "timer", bundleID: "com.apple.mobiletimer")
                    ccQuickAppButton(icon: "gearshape.fill", bundleID: "com.apple.Preferences")
                    Button { showControlCenter = false; withAnimation { isLocked = true } } label: {
                        Image(systemName: "lock.fill").font(.title3).foregroundColor(.white).frame(width: 62, height: 62).background(.ultraThinMaterial, in: Circle())
                    }
                }.padding(.top, 4)
                Spacer()
                Capsule().fill(Color.white.opacity(0.6)).frame(width: 120, height: 5).padding(.bottom, 14)
            }
        }
        .gesture(DragGesture().onEnded { value in
            if value.translation.height < -40 {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { showControlCenter = false }
            }
        })
    }

    func ccCircleToggle(icon: String, active: Binding<Bool>, activeColor: Color) -> some View {
        Button { withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { active.wrappedValue.toggle() } } label: {
            Image(systemName: icon).font(.title3).foregroundColor(.white).frame(width: 54, height: 54).background(active.wrappedValue ? activeColor : Color.white.opacity(0.16), in: Circle())
        }
    }

    func ccQuickAppButton(icon: String, bundleID: String) -> some View {
        Button { showControlCenter = false; AppScanner.shared.launch(bundleID: bundleID) } label: {
            Image(systemName: icon).font(.title3).foregroundColor(.white).frame(width: 62, height: 62).background(.ultraThinMaterial, in: Circle())
        }
    }

    func verticalCCSlider(value: Binding<Double>, icon: String, onChange: @escaping (Double) -> Void) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.white.opacity(0.88)).frame(height: max(36, geo.size.height * CGFloat(value.wrappedValue)))
                Image(systemName: icon).font(.body.bold()).foregroundColor(value.wrappedValue > 0.25 ? .black.opacity(0.75) : .white).padding(.bottom, 16)
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let clamped = min(max(1.0 - Double(drag.location.y / geo.size.height), 0.05), 1.0)
                value.wrappedValue = clamped
                onChange(clamped)
            })
        }.frame(height: 145)
    }

    var lockScreenView: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.title3).padding(.top, 52)
            Text(currentTime, style: .date).font(.headline).foregroundColor(.white.opacity(0.85))
            Text(currentTime, style: .time).font(.system(size: 80, weight: .bold, design: .rounded))
            Spacer()
            VStack(spacing: 10) {
                Image(systemName: "chevron.compact.up").font(.title2).foregroundColor(.white.opacity(0.75))
                Text("Swipe up to unlock").font(.caption.weight(.semibold)).foregroundColor(.white.opacity(0.8))
                Capsule().fill(Color.white.opacity(0.9)).frame(width: 135, height: 5).padding(.bottom, 12)
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
            .onTapGesture { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { isLocked = false } }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 15)
            .onChanged { if $0.translation.height < 0 { unlockDragOffset = $0.translation.height } }
            .onEnded {
                if $0.translation.height < -70 { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { isLocked = false; unlockDragOffset = 0 } }
                else { withAnimation(.spring()) { unlockDragOffset = 0 } }
            }
        )
    }
    var widgetsPage: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    Text("Widgets").font(.title2.bold())
                    Spacer()
                    Button { showCustomizeSheet = true } label: {
                        Label("Customize", systemImage: "paintbrush.fill").font(.caption.bold()).padding(.horizontal, 12).padding(.vertical, 6).background(.ultraThinMaterial, in: Capsule())
                    }
                }.padding(.horizontal)

                HStack(spacing: 14) {
                    if let art = music.artwork {
                        Image(uiImage: art).resizable().scaledToFill().frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 64, height: 64)
                            .overlay(Image(systemName: "music.note").font(.title2).foregroundColor(.white))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(music.trackTitle).font(.headline).lineLimit(1)
                        Text(music.artistName).font(.caption).foregroundColor(.white.opacity(0.7)).lineLimit(1)
                        HStack(spacing: 22) {
                            Button { music.previousTrack() } label: { Image(systemName: "backward.fill") }
                            Button { music.togglePlayPause() } label: { Image(systemName: music.isPlaying ? "pause.fill" : "play.fill") }
                            Button { music.nextTrack() } label: { Image(systemName: "forward.fill") }
                        }.font(.subheadline).foregroundColor(.white).padding(.top, 4)
                    }
                    Spacer()
                    MusicVisualizerBars(isPlaying: music.isPlaying, tint: .pink)
                }.padding(18).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous)).padding(.horizontal)

                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: isCharging ? "bolt.fill" : "iphone").foregroundColor(isCharging ? .green : .cyan)
                            Spacer()
                            Text("\(batteryLevel)%").font(.title2.bold())
                        }
                        Spacer()
                        ProgressView(value: Double(batteryLevel), total: 100).accentColor(isCharging ? .green : (iconTheme == .tinted ? activeTintColor : .cyan))
                        Text(isCharging ? "Charging" : "iPhone Battery").font(.caption).foregroundColor(.white.opacity(0.75))
                    }.padding(18).frame(height: 150).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: "square.grid.2x2.fill").foregroundColor(.purple)
                            Spacer()
                            Text("\(allInstalledApps.count)").font(.title2.bold())
                        }
                        Spacer()
                        Text("Installed Apps").font(.subheadline.bold())
                        Button("Open Library") { withAnimation { currentPage = 2 } }.font(.caption.bold()).foregroundColor(iconTheme == .tinted ? activeTintColor : .cyan)
                    }.padding(18).frame(height: 150).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                }.padding(.horizontal)
            }.padding(.top, 8)
        }
    }

    var homeScreenPage: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack(spacing: 14) {
                    if let art = music.artwork {
                        Image(uiImage: art).resizable().scaledToFill().frame(width: 54, height: 54).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 54, height: 54)
                            .overlay(Image(systemName: "music.note").font(.title3).foregroundColor(.white))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(music.trackTitle).font(.subheadline.bold()).foregroundColor(.white).lineLimit(1)
                        Text(music.artistName).font(.caption2).foregroundColor(.white.opacity(0.65)).lineLimit(1)
                    }
                    Spacer()
                    HStack(spacing: 16) {
                        Button { music.previousTrack() } label: { Image(systemName: "backward.fill") }
                        Button { music.togglePlayPause() } label: { Image(systemName: music.isPlaying ? "pause.fill" : "play.fill").font(.title3) }
                        Button { music.nextTrack() } label: { Image(systemName: "forward.fill") }
                    }.font(.subheadline).foregroundColor(.white)
                }
                .padding(14).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 18)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 22) {
                    ForEach(homeApps) { app in
                        Button { AppScanner.shared.launch(bundleID: app.bundleID) } label: {
                            VStack(spacing: 6) {
                                ThemedAppIcon(bundleID: app.bundleID, fallbackName: app.name, theme: iconTheme, tintColor: activeTintColor, useiOS27Art: useiOS27Redesigns, size: 60, cornerRadius: 15)
                                Text(app.name).font(.caption2).lineLimit(1).foregroundColor(.white)
                            }
                        }
                        .contextMenu {
                            Button { showCustomizeSheet = true } label: { Label("Edit Home Screen & Wallpaper", systemImage: "paintbrush") }
                            Button(role: .destructive) { removeAppFromHome(app) } label: { Label("Remove from Home Screen", systemImage: "minus.circle") }
                        }
                    }
                    Button { withAnimation { currentPage = 2 } } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "plus").font(.title2.bold()).foregroundColor(.white.opacity(0.9)).frame(width: 60, height: 60).background(.ultraThinMaterial).clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                            Text("Add Apps").font(.caption2).foregroundColor(.white.opacity(0.85))
                        }
                    }
                }.padding(.horizontal, 18)
            }.padding(.top, 10).padding(.bottom, 160)
        }
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.5) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            showCustomizeSheet = true
        }
    }

    var appLibraryPage: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundColor(.white.opacity(0.75))
                TextField("App Library (\(allInstalledApps.count) Apps)", text: \$searchText).foregroundColor(.white).autocapitalization(.none)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.white.opacity(0.6)) }
                }
                Button { reloadApps() } label: { Image(systemName: "arrow.clockwise").foregroundColor(.white.opacity(0.8)) }
            }.padding(12).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).padding(.horizontal)

            ScrollView {
                if searchText.isEmpty {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                        ForEach(groupedCategories, id: \.0) { category, apps in
                            VStack(alignment: .leading, spacing: 8) {
                                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                    ForEach(apps.prefix(4)) { app in
                                        Button { AppScanner.shared.launch(bundleID: app.bundleID) } label: {
                                            ThemedAppIcon(bundleID: app.bundleID, fallbackName: app.name, theme: iconTheme, tintColor: activeTintColor, useiOS27Art: useiOS27Redesigns, size: 52, cornerRadius: 13)
                                        }.contextMenu { appMembershipMenu(for: app) }
                                    }
                                }.padding(12).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                Text(category).font(.caption.bold()).foregroundColor(.white.opacity(0.9)).padding(.leading, 6)
                            }
                        }
                    }.padding(.horizontal)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(searchText.isEmpty ? "All Installed Apps" : "Search Results").font(.subheadline.bold()).foregroundColor(.white.opacity(0.85)).padding(.horizontal).padding(.top, 8)
                    ForEach(filteredLibraryApps) { app in
                        let isOnHome = homeApps.contains(app)
                        HStack(spacing: 12) {
                            Button { AppScanner.shared.launch(bundleID: app.bundleID) } label: {
                                HStack(spacing: 12) {
                                    ThemedAppIcon(bundleID: app.bundleID, fallbackName: app.name, theme: iconTheme, tintColor: activeTintColor, useiOS27Art: useiOS27Redesigns, size: 42, cornerRadius: 11)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(app.name).font(.subheadline.bold()).foregroundColor(.white)
                                        Text(isOnHome ? "On Home Screen" : "App Library Only").font(.caption2).foregroundColor(isOnHome ? .cyan : .white.opacity(0.6))
                                    }
                                }
                            }
                            Spacer()
                            Button {
                                withAnimation { if isOnHome { removeAppFromHome(app) } else { addAppToHome(app) } }
                            } label: {
                                Image(systemName: isOnHome ? "checkmark.circle.fill" : "plus.circle.fill").font(.title2).foregroundColor(isOnHome ? .green : .white.opacity(0.85))
                            }
                        }.padding(10).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).padding(.horizontal)
                    }
                }.padding(.bottom, 12)
            }
        }
    }

    @ViewBuilder
    func appMembershipMenu(for app: InstalledApp) -> some View {
        if homeApps.contains(app) {
            Button(role: .destructive) { removeAppFromHome(app) } label: { Label("Remove from Home Screen", systemImage: "minus.circle") }
        } else {
            Button { addAppToHome(app) } label: { Label("Add to Home Screen", systemImage: "plus.app") }
        }
    }

    var floatingDock: some View {
        HStack(spacing: 24) {
            dockTile(bundleID: "com.apple.mobilephone", name: "Phone")
            dockTile(bundleID: "com.apple.mobilesafari", name: "Safari")
            dockTile(bundleID: "com.apple.MobileSMS", name: "Messages")
            dockTile(bundleID: "com.apple.Music", name: "Music")
        }
        .padding(.horizontal, 22).padding(.vertical, 12).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous)).padding(.bottom, 10)
        .onLongPressGesture(minimumDuration: 0.5) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            showCustomizeSheet = true
        }
    }

    @ViewBuilder
    var widgetBackground: some View {
        switch iconTheme {
        case .dark: Color.black.opacity(0.62).background(.ultraThinMaterial)
        case .clear: Color.white.opacity(0.10).background(.ultraThinMaterial)
        case .tinted: activeTintColor.opacity(0.15).background(.ultraThinMaterial)
        case .standard: Color.white.opacity(0.16).background(.ultraThinMaterial)
        }
    }

    func dockTile(bundleID: String, name: String) -> some View {
        Button { AppScanner.shared.launch(bundleID: bundleID) } label: {
            ThemedAppIcon(bundleID: bundleID, fallbackName: name, theme: iconTheme, tintColor: activeTintColor, useiOS27Art: useiOS27Redesigns, size: 54, cornerRadius: 14)
        }
    }

    func addAppToHome(_ app: InstalledApp) { if !homeApps.contains(app) { homeApps.append(app); saveHomeApps() } }
    func removeAppFromHome(_ app: InstalledApp) { homeApps.removeAll { \$0.id == app.id }; saveHomeApps() }
    func saveHomeApps() { if let encoded = try? JSONEncoder().encode(homeApps) { UserDefaults.standard.set(encoded, forKey: homeStorageKey) } }

    func savePreferences() {
        UserDefaults.standard.set(iconTheme.rawValue, forKey: themeStorageKey)
        UserDefaults.standard.set(tintHue, forKey: hueStorageKey)
        UserDefaults.standard.set(useiOS27Redesigns, forKey: redesignStorageKey)
        UserDefaults.standard.set(wallpaperPreset.rawValue, forKey: wallpaperPresetKey)
        UserDefaults.standard.set(showDynamicIsland, forKey: islandStorageKey)
    }

    func loadState() {
        if let savedTheme = UserDefaults.standard.string(forKey: themeStorageKey), let parsed = HomeIconTheme(rawValue: savedTheme) { iconTheme = parsed }
        if UserDefaults.standard.object(forKey: hueStorageKey) != nil { tintHue = UserDefaults.standard.double(forKey: hueStorageKey) }
        if UserDefaults.standard.object(forKey: redesignStorageKey) != nil { useiOS27Redesigns = UserDefaults.standard.bool(forKey: redesignStorageKey) }
        if UserDefaults.standard.object(forKey: islandStorageKey) != nil { showDynamicIsland = UserDefaults.standard.bool(forKey: islandStorageKey) }
        if let savedWP = UserDefaults.standard.string(forKey: wallpaperPresetKey), let parsedWP = WallpaperPreset(rawValue: savedWP) { wallpaperPreset = parsedWP }
        customWallpaperImage = AppScanner.shared.loadWallpaperImage()
        if let data = UserDefaults.standard.data(forKey: homeStorageKey), let decoded = try? JSONDecoder().decode([InstalledApp].self, from: data) {
            homeApps = decoded; return
        }
        let defaults = ["com.apple.camera", "com.apple.mobileslideshow", "com.apple.Maps", "com.apple.Preferences", "com.apple.AppStore", "com.apple.Music", "com.apple.mobilenotes", "com.apple.weather"]
        homeApps = allInstalledApps.filter { defaults.contains(\$0.bundleID) }
    }
}

struct CustomizeHomeSheet: View {
    let homeApps: [InstalledApp]
    @Binding var iconTheme: HomeIconTheme
    @Binding var useiOS27Redesigns: Bool
    @Binding var showDynamicIsland: Bool
    @Binding var tintHue: Double
    @Binding var tintSaturation: Double
    @Binding var darkWallpaperDim: Bool
    @Binding var wallpaperPreset: WallpaperPreset
    @Binding var customWallpaperImage: UIImage?
    let activeTintColor: Color
    let onSave: () -> Void
    @Environment(\.presentationMode) var presentationMode
    @State private var showPhotoPicker = false
    @State private var pickedPhoto: UIImage?

    var body: some View {
        NavigationView {
            Form {
                Section("Icon Appearance") {
                    HStack(spacing: 16) {
                        Spacer()
                        ForEach(homeApps.prefix(4)) { app in
                            ThemedAppIcon(bundleID: app.bundleID, fallbackName: app.name, theme: iconTheme, tintColor: activeTintColor, useiOS27Art: useiOS27Redesigns, size: 54, cornerRadius: 14)
                        }
                        Spacer()
                    }.padding(.vertical, 6)

                    Picker("Style", selection: \$iconTheme) {
                        ForEach(HomeIconTheme.allCases, id: \.self) { Text(\$0.rawValue).tag(\$0) }
                    }.pickerStyle(.segmented).onChange(of: iconTheme) { _ in onSave() }

                    Toggle("iOS 27 Redesigned Apple Icons", isOn: \$useiOS27Redesigns).onChange(of: useiOS27Redesigns) { _ in onSave() }
                    Toggle("Show Dynamic Island", isOn: \$showDynamicIsland).onChange(of: showDynamicIsland) { _ in onSave() }

                    if iconTheme == .tinted {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Tint Hue").font(.caption.bold())
                            Slider(value: \$tintHue, in: 0...1).accentColor(activeTintColor).onChange(of: tintHue) { _ in onSave() }
                            Text("Intensity").font(.caption.bold())
                            Slider(value: \$tintSaturation, in: 0.2...1.0).accentColor(activeTintColor).onChange(of: tintSaturation) { _ in onSave() }
                        }
                    }
                }
                Section("Wallpaper") {
                    Picker("Background", selection: \$wallpaperPreset) {
                        ForEach(WallpaperPreset.allCases, id: \.self) { Text(\$0.rawValue).tag(\$0) }
                    }.onChange(of: wallpaperPreset) { newVal in
                        if newVal == .customPhoto && customWallpaperImage == nil { showPhotoPicker = true }
                        onSave()
                    }
                    Button { showPhotoPicker = true } label: { Label("Choose Wallpaper from Photos", systemImage: "photo.on.rectangle.angled") }
                    Toggle("Dim Wallpaper for Contrast", isOn: \$darkWallpaperDim)
                }
            }
            .navigationTitle("Customize Nova 27").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { presentationMode.wrappedValue.dismiss() } }
            .sheet(isPresented: showPhotoPicker) WallpaperImagePicker(image: pickedPhoto) }
            .onChange(of: pickedPhoto) { newImg in
                if let img = newImg {
                    customWallpaperImage = img; wallpaperPreset = .customPhoto
                    AppScanner.shared.saveWallpaperImage(img); onSave()
                }
            }
        }
    }
}

struct WallpaperImagePicker: UIViewControllerRepresentable {
    @Binding var image: UIImage?
    @Environment(\.presentationMode) var presentationMode
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController(); picker.delegate = context.coordinator; return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: WallpaperImagePicker
        init(_ parent: WallpaperImagePicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let uiImage = info[.originalImage] as? UIImage { parent.image = uiImage }
            parent.presentationMode.wrappedValue.dismiss()
        }
    }
}

struct iOS27IconSpec {
    let symbol: String; let topColor: Color; let bottomColor: Color; let darkNeonColor: Color; let symbolColor: Color
}

func getiOS27Spec(for bundleID: String) -> iOS27IconSpec? {
    switch bundleID {
    case "com.apple.camera": return iOS27IconSpec(symbol: "camera.aperture", topColor: Color(red: 0.25, green: 0.27, blue: 0.32), bottomColor: Color(red: 0.10, green: 0.11, blue: 0.14), darkNeonColor: .cyan, symbolColor: .white)
    case "com.apple.mobileslideshow": return iOS27IconSpec(symbol: "camera.macro", topColor: Color(red: 0.96, green: 0.97, blue: 1.0), bottomColor: Color(red: 0.82, green: 0.88, blue: 0.98), darkNeonColor: Color(red: 1.0, green: 0.36, blue: 0.62), symbolColor: Color(red: 0.95, green: 0.32, blue: 0.55))
    case "com.apple.Preferences": return iOS27IconSpec(symbol: "gearshape.2.fill", topColor: Color(red: 0.48, green: 0.52, blue: 0.58), bottomColor: Color(red: 0.22, green: 0.24, blue: 0.28), darkNeonColor: Color(red: 0.72, green: 0.78, blue: 0.86), symbolColor: .white)
    case "com.apple.mobilesafari": return iOS27IconSpec(symbol: "safari.fill", topColor: Color(red: 0.15, green: 0.72, blue: 0.98), bottomColor: Color(red: 0.08, green: 0.36, blue: 0.88), darkNeonColor: Color(red: 0.22, green: 0.76, blue: 1.0), symbolColor: .white)
    case "com.apple.MobileSMS": return iOS27IconSpec(symbol: "bubble.left.and.bubble.right.fill", topColor: Color(red: 0.24, green: 0.92, blue: 0.48), bottomColor: Color(red: 0.08, green: 0.68, blue: 0.30), darkNeonColor: Color(red: 0.26, green: 0.96, blue: 0.50), symbolColor: .white)
    case "com.apple.mobilephone": return iOS27IconSpec(symbol: "phone.fill", topColor: Color(red: 0.22, green: 0.90, blue: 0.45), bottomColor: Color(red: 0.07, green: 0.65, blue: 0.28), darkNeonColor: Color(red: 0.26, green: 0.96, blue: 0.50), symbolColor: .white)
    case "com.apple.Music": return iOS27IconSpec(symbol: "music.note", topColor: Color(red: 0.98, green: 0.28, blue: 0.45), bottomColor: Color(red: 0.85, green: 0.10, blue: 0.30), darkNeonColor: Color(red: 1.0, green: 0.30, blue: 0.48), symbolColor: .white)
    case "com.apple.Maps": return iOS27IconSpec(symbol: "location.north.circle.fill", topColor: Color(red: 0.22, green: 0.82, blue: 0.58), bottomColor: Color(red: 0.12, green: 0.52, blue: 0.88), darkNeonColor: Color(red: 0.28, green: 0.88, blue: 0.65), symbolColor: .white)
    case "com.apple.AppStore": return iOS27IconSpec(symbol: "swift", topColor: Color(red: 0.16, green: 0.68, blue: 0.98), bottomColor: Color(red: 0.10, green: 0.35, blue: 0.85), darkNeonColor: Color(red: 0.24, green: 0.72, blue: 1.0), symbolColor: .white)
    case "com.apple.mobilenotes": return iOS27IconSpec(symbol: "note.text", topColor: Color(red: 0.98, green: 0.82, blue: 0.20), bottomColor: Color(red: 0.95, green: 0.65, blue: 0.
    var widgetsPage: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    Text("Widgets").font(.title2.bold())
                    Spacer()
                    Button { showCustomizeSheet = true } label: {
                        Label("Customize", systemImage: "paintbrush.fill").font(.caption.bold()).padding(.horizontal, 12).padding(.vertical, 6).background(.ultraThinMaterial, in: Capsule())
                    }
                }.padding(.horizontal)

                HStack(spacing: 14) {
                    if let art = music.artwork {
                        Image(uiImage: art).resizable().scaledToFill().frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 64, height: 64)
                            .overlay(Image(systemName: "music.note").font(.title2).foregroundColor(.white))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(music.trackTitle).font(.headline).lineLimit(1)
                        Text(music.artistName).font(.caption).foregroundColor(.white.opacity(0.7)).lineLimit(1)
                        HStack(spacing: 22) {
                            Button { music.previousTrack() } label: { Image(systemName: "backward.fill") }
                            Button { music.togglePlayPause() } label: { Image(systemName: music.isPlaying ? "pause.fill" : "play.fill") }
                            Button { music.nextTrack() } label: { Image(systemName: "forward.fill") }
                        }.font(.subheadline).foregroundColor(.white).padding(.top, 4)
                    }
                    Spacer()
                    MusicVisualizerBars(isPlaying: music.isPlaying, tint: .pink)
                }.padding(18).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous)).padding(.horizontal)

                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: isCharging ? "bolt.fill" : "iphone").foregroundColor(isCharging ? .green : .cyan)
                            Spacer()
                            Text("\(batteryLevel)%").font(.title2.bold())
                        }
                        Spacer()
                        ProgressView(value: Double(batteryLevel), total: 100).accentColor(isCharging ? .green : (iconTheme == .tinted ? activeTintColor : .cyan))
                        Text(isCharging ? "Charging" : "iPhone Battery").font(.caption).foregroundColor(.white.opacity(0.75))
                    }.padding(18).frame(height: 150).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: "square.grid.2x2.fill").foregroundColor(.purple)
                            Spacer()
                            Text("\(allInstalledApps.count)").font(.title2.bold())
                        }
                        Spacer()
                        Text("Installed Apps").font(.subheadline.bold())
                        Button("Open Library") { withAnimation { currentPage = 2 } }.font(.caption.bold()).foregroundColor(iconTheme == .tinted ? activeTintColor : .cyan)
                    }.padding(18).frame(height: 150).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                }.padding(.horizontal)
            }.padding(.top, 8)
        }
    }

    var homeScreenPage: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack(spacing: 14) {
                    if let art = music.artwork {
                        Image(uiImage: art).resizable().scaledToFill().frame(width: 54, height: 54).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 54, height: 54)
                            .overlay(Image(systemName: "music.note").font(.title3).foregroundColor(.white))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(music.trackTitle).font(.subheadline.bold()).foregroundColor(.white).lineLimit(1)
                        Text(music.artistName).font(.caption2).foregroundColor(.white.opacity(0.65)).lineLimit(1)
                    }
                    Spacer()
                    HStack(spacing: 16) {
                        Button { music.previousTrack() } label: { Image(systemName: "backward.fill") }
                        Button { music.togglePlayPause() } label: { Image(systemName: music.isPlaying ? "pause.fill" : "play.fill").font(.title3) }
                        Button { music.nextTrack() } label: { Image(systemName: "forward.fill") }
                    }.font(.subheadline).foregroundColor(.white)
                }
                .padding(14).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 18)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 22) {
                    ForEach(homeApps) { app in
                        Button { AppScanner.shared.launch(bundleID: app.bundleID) } label: {
                            VStack(spacing: 6) {
                                ThemedAppIcon(bundleID: app.bundleID, fallbackName: app.name, theme: iconTheme, tintColor: activeTintColor, useiOS27Art: useiOS27Redesigns, size: 60, cornerRadius: 15)
                                Text(app.name).font(.caption2).lineLimit(1).foregroundColor(.white)
                            }
                        }
                        .contextMenu {
                            Button { showCustomizeSheet = true } label: { Label("Edit Home Screen & Wallpaper", systemImage: "paintbrush") }
                            Button(role: .destructive) { removeAppFromHome(app) } label: { Label("Remove from Home Screen", systemImage: "minus.circle") }
                        }
                    }
                    Button { withAnimation { currentPage = 2 } } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "plus").font(.title2.bold()).foregroundColor(.white.opacity(0.9)).frame(width: 60, height: 60).background(.ultraThinMaterial).clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                            Text("Add Apps").font(.caption2).foregroundColor(.white.opacity(0.85))
                        }
                    }
                }.padding(.horizontal, 18)
            }.padding(.top, 10).padding(.bottom, 160)
        }
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.5) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            showCustomizeSheet = true
        }
    }

    var appLibraryPage: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundColor(.white.opacity(0.75))
                TextField("App Library (\(allInstalledApps.count) Apps)", text: $searchText).foregroundColor(.white).autocapitalization(.none)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.white.opacity(0.6)) }
                }
                Button { reloadApps() } label: { Image(systemName: "arrow.clockwise").foregroundColor(.white.opacity(0.8)) }
            }.padding(12).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).padding(.horizontal)

            ScrollView {
                if searchText.isEmpty {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                        ForEach(groupedCategories, id: \.0) { category, apps in
                            VStack(alignment: .leading, spacing: 8) {
                                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                    ForEach(apps.prefix(4)) { app in
                                        Button { AppScanner.shared.launch(bundleID: app.bundleID) } label: {
                                            ThemedAppIcon(bundleID: app.bundleID, fallbackName: app.name, theme: iconTheme, tintColor: activeTintColor, useiOS27Art: useiOS27Redesigns, size: 52, cornerRadius: 13)
                                        }.contextMenu { appMembershipMenu(for: app) }
                                    }
                                }.padding(12).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                Text(category).font(.caption.bold()).foregroundColor(.white.opacity(0.9)).padding(.leading, 6)
                            }
                        }
                    }.padding(.horizontal)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(searchText.isEmpty ? "All Installed Apps" : "Search Results").font(.subheadline.bold()).foregroundColor(.white.opacity(0.85)).padding(.horizontal).padding(.top, 8)
                    ForEach(filteredLibraryApps) { app in
                        let isOnHome = homeApps.contains(app)
                        HStack(spacing: 12) {
                            Button { AppScanner.shared.launch(bundleID: app.bundleID) } label: {
                                HStack(spacing: 12) {
                                    ThemedAppIcon(bundleID: app.bundleID, fallbackName: app.name, theme: iconTheme, tintColor: activeTintColor, useiOS27Art: useiOS27Redesigns, size: 42, cornerRadius: 11)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(app.name).font(.subheadline.bold()).foregroundColor(.white)
                                        Text(isOnHome ? "On Home Screen" : "App Library Only").font(.caption2).foregroundColor(isOnHome ? .cyan : .white.opacity(0.6))
                                    }
                                }
                            }
                            Spacer()
                            Button {
                                withAnimation { if isOnHome { removeAppFromHome(app) } else { addAppToHome(app) } }
                            } label: {
                                Image(systemName: isOnHome ? "checkmark.circle.fill" : "plus.circle.fill").font(.title2).foregroundColor(isOnHome ? .green : .white.opacity(0.85))
                            }
                        }.padding(10).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).padding(.horizontal)
                    }
                }.padding(.bottom, 12)
            }
        }
    }

    @ViewBuilder
    func appMembershipMenu(for app: InstalledApp) -> some View {
        if homeApps.contains(app) {
            Button(role: .destructive) { removeAppFromHome(app) } label: { Label("Remove from Home Screen", systemImage: "minus.circle") }
        } else {
            Button { addAppToHome(app) } label: { Label("Add to Home Screen", systemImage: "plus.app") }
        }
    }

    var floatingDock: some View {
        HStack(spacing: 24) {
            dockTile(bundleID: "com.apple.mobilephone", name: "Phone")
            dockTile(bundleID: "com.apple.mobilesafari", name: "Safari")
            dockTile(bundleID: "com.apple.MobileSMS", name: "Messages")
            dockTile(bundleID: "com.apple.Music", name: "Music")
        }
        .padding(.horizontal, 22).padding(.vertical, 12).background(widgetBackground).clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous)).padding(.bottom, 10)
        .onLongPressGesture(minimumDuration: 0.5) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            showCustomizeSheet = true
        }
    }

    @ViewBuilder
    var widgetBackground: some View {
        switch iconTheme {
        case .dark: Color.black.opacity(0.62).background(.ultraThinMaterial)
        case .clear: Color.white.opacity(0.10).background(.ultraThinMaterial)
        case .tinted: activeTintColor.opacity(0.15).background(.ultraThinMaterial)
        case .standard: Color.white.opacity(0.16).background(.ultraThinMaterial)
        }
    }

    func dockTile(bundleID: String, name: String) -> some View {
        Button { AppScanner.shared.launch(bundleID: bundleID) } label: {
            ThemedAppIcon(bundleID: bundleID, fallbackName: name, theme: iconTheme, tintColor: activeTintColor, useiOS27Art: useiOS27Redesigns, size: 54, cornerRadius: 14)
        }
    }

    func addAppToHome(_ app: InstalledApp) { if !homeApps.contains(app) { homeApps.append(app); saveHomeApps() } }
    func removeAppFromHome(_ app: InstalledApp) { homeApps.removeAll { $0.id == app.id }; saveHomeApps() }
    func saveHomeApps() { if let encoded = try? JSONEncoder().encode(homeApps) { UserDefaults.standard.set(encoded, forKey: homeStorageKey) } }

    func savePreferences() {
        UserDefaults.standard.set(iconTheme.rawValue, forKey: themeStorageKey)
        UserDefaults.standard.set(tintHue, forKey: hueStorageKey)
        UserDefaults.standard.set(useiOS27Redesigns, forKey: redesignStorageKey)
        UserDefaults.standard.set(wallpaperPreset.rawValue, forKey: wallpaperPresetKey)
        UserDefaults.standard.set(showDynamicIsland, forKey: islandStorageKey)
    }

    func loadState() {
        if let savedTheme = UserDefaults.standard.string(forKey: themeStorageKey), let parsed = HomeIconTheme(rawValue: savedTheme) { iconTheme = parsed }
        if UserDefaults.standard.object(forKey: hueStorageKey) != nil { tintHue = UserDefaults.standard.double(forKey: hueStorageKey) }
        if UserDefaults.standard.object(forKey: redesignStorageKey) != nil { useiOS27Redesigns = UserDefaults.standard.bool(forKey: redesignStorageKey) }
        if UserDefaults.standard.object(forKey: islandStorageKey) != nil { showDynamicIsland = UserDefaults.standard.bool(forKey: islandStorageKey) }
        if let savedWP = UserDefaults.standard.string(forKey: wallpaperPresetKey), let parsedWP = WallpaperPreset(rawValue: savedWP) { wallpaperPreset = parsedWP }
        customWallpaperImage = AppScanner.shared.loadWallpaperImage()
        if let data = UserDefaults.standard.data(forKey: homeStorageKey), let decoded = try? JSONDecoder().decode([InstalledApp].self, from: data) {
            homeApps = decoded; return
        }
        let defaults = ["com.apple.camera", "com.apple.mobileslideshow", "com.apple.Maps", "com.apple.Preferences", "com.apple.AppStore", "com.apple.Music", "com.apple.mobilenotes", "com.apple.weather"]
        homeApps = allInstalledApps.filter { defaults.contains($0.bundleID) }
    }
}
struct CustomizeHomeSheet: View {
    let homeApps: [InstalledApp]
    @Binding var iconTheme: HomeIconTheme
    @Binding var useiOS27Redesigns: Bool
    @Binding var showDynamicIsland: Bool
    @Binding var tintHue: Double
    @Binding var tintSaturation: Double
    @Binding var darkWallpaperDim: Bool
    @Binding var wallpaperPreset: WallpaperPreset
    @Binding var customWallpaperImage: UIImage?
    let activeTintColor: Color
    let onSave: () -> Void
    @Environment(\.presentationMode) var presentationMode
    @State private var showPhotoPicker = false
    @State private var pickedPhoto: UIImage?

    var body: some View {
        NavigationView {
            Form {
                Section("Icon Appearance") {
                    HStack(spacing: 16) {
                        Spacer()
                        ForEach(homeApps.prefix(4)) { app in
                            ThemedAppIcon(bundleID: app.bundleID, fallbackName: app.name, theme: iconTheme, tintColor: activeTintColor, useiOS27Art: useiOS27Redesigns, size: 54, cornerRadius: 14)
                        }
                        Spacer()
                    }.padding(.vertical, 6)

                    Picker("Style", selection: $iconTheme) {
                        ForEach(HomeIconTheme.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).onChange(of: iconTheme) { _ in onSave() }

                    Toggle("iOS 27 Redesigned Apple Icons", isOn: $useiOS27Redesigns).onChange(of: useiOS27Redesigns) { _ in onSave() }
                    Toggle("Show Dynamic Island", isOn: $showDynamicIsland).onChange(of: showDynamicIsland) { _ in onSave() }

                    if iconTheme == .tinted {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Tint Hue").font(.caption.bold())
                            Slider(value: $tintHue, in: 0...1).accentColor(activeTintColor).onChange(of: tintHue) { _ in onSave() }
                            Text("Intensity").font(.caption.bold())
                            Slider(value: $tintSaturation, in: 0.2...1.0).accentColor(activeTintColor).onChange(of: tintSaturation) { _ in onSave() }
                        }
                    }
                }
                Section("Wallpaper") {
                    Picker("Background", selection: $wallpaperPreset) {
                        ForEach(WallpaperPreset.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.onChange(of: wallpaperPreset) { newVal in
                        if newVal == .customPhoto && customWallpaperImage == nil { showPhotoPicker = true }
                        onSave()
                    }
                    Button { showPhotoPicker = true } label: { Label("Choose Wallpaper from Photos", systemImage: "photo.on.rectangle.angled") }
                    Toggle("Dim Wallpaper for Contrast", isOn: $darkWallpaperDim)
                }
            }
            .navigationTitle("Customize Nova 27").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { presentationMode.wrappedValue.dismiss() } }
            .sheet(isPresented: $showPhotoPicker) { WallpaperImagePicker(image: $pickedPhoto) }
            .onChange(of: pickedPhoto) { newImg in
                if let img = newImg {
                    customWallpaperImage = img; wallpaperPreset = .customPhoto
                    AppScanner.shared.saveWallpaperImage(img); onSave()
                }
            }
        }
    }
}

struct WallpaperImagePicker: UIViewControllerRepresentable {
    @Binding var image: UIImage?
    @Environment(\.presentationMode) var presentationMode
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController(); picker.delegate = context.coordinator; return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: WallpaperImagePicker
        init(_ parent: WallpaperImagePicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let uiImage = info[.originalImage] as? UIImage { parent.image = uiImage }
            parent.presentationMode.wrappedValue.dismiss()
        }
    }
}

struct iOS27IconSpec {
    let symbol: String; let topColor: Color; let bottomColor: Color; let darkNeonColor: Color; let symbolColor: Color
}

func getiOS27Spec(for bundleID: String) -> iOS27IconSpec? {
    switch bundleID {
    case "com.apple.camera": return iOS27IconSpec(symbol: "camera.aperture", topColor: Color(red: 0.25, green: 0.27, blue: 0.32), bottomColor: Color(red: 0.10, green: 0.11, blue: 0.14), darkNeonColor: .cyan, symbolColor: .white)
    case "com.apple.mobileslideshow": return iOS27IconSpec(symbol: "camera.macro", topColor: Color(red: 0.96, green: 0.97, blue: 1.0), bottomColor: Color(red: 0.82, green: 0.88, blue: 0.98), darkNeonColor: Color(red: 1.0, green: 0.36, blue: 0.62), symbolColor: Color(red: 0.95, green: 0.32, blue: 0.55))
    case "com.apple.Preferences": return iOS27IconSpec(symbol: "gearshape.2.fill", topColor: Color(red: 0.48, green: 0.52, blue: 0.58), bottomColor: Color(red: 0.22, green: 0.24, blue: 0.28), darkNeonColor: Color(red: 0.72, green: 0.78, blue: 0.86), symbolColor: .white)
    case "com.apple.mobilesafari": return iOS27IconSpec(symbol: "safari.fill", topColor: Color(red: 0.15, green: 0.72, blue: 0.98), bottomColor: Color(red: 0.08, green: 0.36, blue: 0.88), darkNeonColor: Color(red: 0.22, green: 0.76, blue: 1.0), symbolColor: .white)
    case "com.apple.MobileSMS": return iOS27IconSpec(symbol: "bubble.left.and.bubble.right.fill", topColor: Color(red: 0.24, green: 0.92, blue: 0.48), bottomColor: Color(red: 0.08, green: 0.68, blue: 0.30), darkNeonColor: Color(red: 0.26, green: 0.96, blue: 0.50), symbolColor: .white)
    case "com.apple.mobilephone": return iOS27IconSpec(symbol: "phone.fill", topColor: Color(red: 0.22, green: 0.90, blue: 0.45), bottomColor: Color(red: 0.07, green: 0.65, blue: 0.28), darkNeonColor: Color(red: 0.26, green: 0.96, blue: 0.50), symbolColor: .white)
    case "com.apple.Music": return iOS27IconSpec(symbol: "music.note", topColor: Color(red: 0.98, green: 0.28, blue: 0.45), bottomColor: Color(red: 0.85, green: 0.10, blue: 0.30), darkNeonColor: Color(red: 1.0, green: 0.30, blue: 0.48), symbolColor: .white)
    case "com.apple.Maps": return iOS27IconSpec(symbol: "location.north.circle.fill", topColor: Color(red: 0.22, green: 0.82, blue: 0.58), bottomColor: Color(red: 0.12, green: 0.52, blue: 0.88), darkNeonColor: Color(red: 0.28, green: 0.88, blue: 0.65), symbolColor: .white)
    case "com.apple.AppStore": return iOS27IconSpec(symbol: "swift", topColor: Color(red: 0.16, green: 0.68, blue: 0.98), bottomColor: Color(red: 0.10, green: 0.35, blue: 0.85), darkNeonColor: Color(red: 0.24, green: 0.72, blue: 1.0), symbolColor: .white)
    case "com.apple.mobilenotes": return iOS27IconSpec(symbol: "note.text", topColor: Color(red: 0.98, green: 0.82, blue: 0.20), bottomColor: Color(red: 0.95, green: 0.65, blue: 0.10), darkNeonColor: Color(red: 1.0, green: 0.84, blue: 0.22), symbolColor: .white)
    case "com.apple.weather": return iOS27IconSpec(symbol: "cloud.sun.fill", topColor: Color(red: 0.20, green: 0.65, blue: 0.98), bottomColor: Color(red: 0.10, green: 0.40, blue: 0.82), darkNeonColor: Color(red: 0.35, green: 0.78, blue: 1.0), symbolColor: .yellow)
    case "com.apple.mobiletimer": return iOS27IconSpec(symbol: "clock.fill", topColor: Color(red: 0.16, green: 0.17, blue: 0.20), bottomColor: Color(red: 0.06, green: 0.06, blue: 0.08), darkNeonColor: .orange, symbolColor: .orange)
    case "com.apple.facetime": return iOS27IconSpec(symbol: "video.fill", topColor: Color(red: 0.25, green: 0.92, blue: 0.48), bottomColor: Color(red: 0.08, green: 0.68, blue: 0.32), darkNeonColor: Color(red: 0.26, green: 0.96, blue: 0.50), symbolColor: .white)
    case "com.apple.mobilemail": return iOS27IconSpec(symbol: "envelope.fill", topColor: Color(red: 0.18, green: 0.68, blue: 0.98), bottomColor: Color(red: 0.09, green: 0.42, blue: 0.88), darkNeonColor: Color(red: 0.24, green: 0.72, blue: 1.0), symbolColor: .white)
    case "com.apple.mobilecal": return iOS27IconSpec(symbol: "calendar", topColor: Color(red: 0.98, green: 0.98, blue: 1.0), bottomColor: Color(red: 0.88, green: 0.90, blue: 0.94), darkNeonColor: Color(red: 1.0, green: 0.32, blue: 0.32), symbolColor: .red)
    case "com.apple.shortcuts": return iOS27IconSpec(symbol: "square.stack.3d.up.fill", topColor: Color(red: 0.42, green: 0.32, blue: 0.95), bottomColor: Color(red: 0.90, green: 0.28, blue: 0.58), darkNeonColor: Color(red: 0.76, green: 0.45, blue: 1.0), symbolColor: .white)
    case "com.apple.Health": return iOS27IconSpec(symbol: "heart.fill", topColor: Color(red: 0.98, green: 0.95, blue: 0.96), bottomColor: Color(red: 0.94, green: 0.86, blue: 0.88), darkNeonColor: Color(red: 1.0, green: 0.32, blue: 0.52), symbolColor: .pink)
    case "com.apple.DocumentsApp": return iOS27IconSpec(symbol: "folder.fill", topColor: Color(red: 0.22, green: 0.72, blue: 0.98), bottomColor: Color(red: 0.10, green: 0.46, blue: 0.88), darkNeonColor: Color(red: 0.24, green: 0.76, blue: 1.0), symbolColor: .white)
    default: return nil
    }
}

struct ThemedAppIcon: View {
    let bundleID: String; let fallbackName: String; let theme: HomeIconTheme; let tintColor: Color; let useiOS27Art: Bool; let size: CGFloat; let cornerRadius: CGFloat

    var body: some View {
        let spec = useiOS27Art ? getiOS27Spec(for: bundleID) : nil
        ZStack {
            if let s = spec {
                switch theme {
                case .standard:
                    LinearGradient(colors: [s.topColor, s.bottomColor], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: s.symbol).font(.system(size: size * 0.46, weight: .bold)).foregroundColor(s.symbolColor)
                case .dark:
                    smokedDarkGlassBase
                    Image(systemName: s.symbol).font(.system(size: size * 0.48, weight: .bold)).foregroundColor(s.darkNeonColor).shadow(color: s.darkNeonColor.opacity(0.45), radius: 6)
                case .clear:
                    Color.white.opacity(0.14)
                    Image(systemName: s.symbol).font(.system(size: size * 0.46, weight: .semibold)).foregroundColor(.white.opacity(0.85))
                case .tinted:
                    smokedDarkGlassBase
                    Image(systemName: s.symbol).font(.system(size: size * 0.46, weight: .bold)).foregroundColor(tintColor)
                }
            } else {
                switch theme {
                case .standard:
                    if let img = AppScanner.shared.getRealIcon(for: bundleID) { Image(uiImage: img).resizable().scaledToFill() } else { fallbackGlyph(color: .white) }
                case .dark:
                    smokedDarkGlassBase
                    if let darkImg = AppScanner.shared.getDarkGlassyGlyph(for: bundleID) { Image(uiImage: darkImg).resizable().scaledToFill().blendMode(.lighten) } else { fallbackGlyph(color: .orange) }
                case .clear:
                    Color.white.opacity(0.14)
                    if let img = AppScanner.shared.getRealIcon(for: bundleID) { Image(uiImage: img).resizable().scaledToFill().saturation(0.0).contrast(1.35).opacity(0.68).blendMode(.screen) } else { fallbackGlyph(color: .white) }
                case .tinted:
                    smokedDarkGlassBase
                    if let img = AppScanner.shared.getRealIcon(for: bundleID) { Image(uiImage: img).resizable().scaledToFill().saturation(0.0).contrast(1.35).colorMultiply(tintColor).blendMode(.lighten) } else { fallbackGlyph(color: tintColor) }
                }
            }
        }
        .frame(width: size, height: size).background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.28), radius: 5, y: 3)
    }

    var smokedDarkGlassBase: some View {
        ZStack {
            Color.black.opacity(0.64)
            LinearGradient(colors: [.white.opacity(0.16), .clear, .white.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    func fallbackGlyph(color: Color) -> some View {
        Text(String(fallbackName.prefix(1)).uppercased()).font(.title2.bold()).foregroundColor(color)
    }
}
