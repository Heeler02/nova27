import SwiftUI
import UIKit

enum HomeIconTheme: String, CaseIterable, Codable {
    case standard = "Default"
    case dark = "Dark"
    case clear = "Clear"
    case tinted = "Tinted"
}

struct InstalledApp: Identifiable, Codable, Equatable {
    var id: String { bundleID }
    let name: String
    let bundleID: String
    let isSystem: Bool
    let category: String
}

final class AppScanner {
    static let shared = AppScanner()
    private var iconCache: [String: UIImage] = [:]

    func getAllInstalledApps() -> [InstalledApp] {
        guard let workspaceClass = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type,
              let workspace = workspaceClass.perform(NSSelectorFromString("defaultWorkspace"))?.takeUnretainedValue() as? NSObject,
              let proxies = workspace.perform(NSSelectorFromString("allInstalledApplications"))?.takeUnretainedValue() as? [NSObject] else {
            return []
        }

        var results: [InstalledApp] = []
        for proxy in proxies {
            let bundleID = (proxy.perform(NSSelectorFromString("applicationIdentifier"))?.takeUnretainedValue() as? String) ?? ""
            let appType = (proxy.perform(NSSelectorFromString("applicationType"))?.takeUnretainedValue() as? String) ?? ""
            let localizedName = (proxy.perform(NSSelectorFromString("localizedName"))?.takeUnretainedValue() as? String) ?? bundleID

            if bundleID.isEmpty || appType == "Internal" || bundleID == "com.glass27.launcher" {
                continue
            }

            let isSys = (appType == "System")
            results.append(InstalledApp(
                name: localizedName,
                bundleID: bundleID,
                isSystem: isSys,
                category: categorize(bundleID: bundleID, isSystem: isSys)
            ))
        }

        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func categorize(bundleID: String, isSystem: Bool) -> String {
        let lower = bundleID.lowercased()
        if lower.contains("sms") || lower.contains("mail") || lower.contains("safari") || lower.contains("discord") || lower.contains("instagram") || lower.contains("twitter") || lower.contains("whatsapp") || lower.contains("reddit") || lower.contains("snapchat") || lower.contains("tiktok") || lower.contains("facetime") {
            return "Social & Web"
        }
        if lower.contains("camera") || lower.contains("photo") || lower.contains("music") || lower.contains("youtube") || lower.contains("spotify") || lower.contains("tv") || lower.contains("podcast") || lower.contains("netflix") || lower.contains("game") {
            return "Media & Creativity"
        }
        if isSystem {
            return "Apple & System"
        }
        return "Apps & Utilities"
    }

    func getRealIcon(for bundleID: String) -> UIImage? {
        if let cached = iconCache[bundleID] { return cached }

        let selector = NSSelectorFromString("_applicationIconImageForBundleIdentifier:format:scale:")
        guard UIImage.responds(to: selector) else { return nil }

        typealias IconMethod = @convention(c) (AnyClass, Selector, NSString, Int32, CGFloat) -> UIImage?
        let imp = UIImage.method(for: selector)
        let method = unsafeBitCast(imp, to: IconMethod.self)
        if let img = method(UIImage.self, selector, bundleID as NSString, 2, UIScreen.main.scale) {
            iconCache[bundleID] = img
            return img
        }
        return nil
    }

    func launch(bundleID: String) {
        guard let workspaceClass = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type,
              let workspace = workspaceClass.perform(NSSelectorFromString("defaultWorkspace"))?.takeUnretainedValue() as? NSObject else {
            return
        }
        let selector = NSSelectorFromString("openApplicationWithBundleID:")
        if workspace.responds(to: selector) {
            workspace.perform(selector, with: bundleID)
        }
    }
}

@main
struct Glass27App: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
        }
    }
}

struct ContentView: View {
    @State private var isLocked = true
    @State private var currentPage = 0
    @State private var islandExpanded = false
    @State private var showCustomizeSheet = false
    @State private var searchText = ""
    @State private var currentTime = Date()

    // Real Battery & Dynamic Island Live Timer States
    @State private var batteryLevel: Int = 100
    @State private var isCharging: Bool = false
    @State private var islandTimerSeconds: Int = 0
    @State private var islandTimerRunning: Bool = false

    // iOS 27 Theme States
    @State private var iconTheme: HomeIconTheme = .clear
    @State private var tintHue: Double = 0.55
    @State private var tintSaturation: Double = 0.85
    @State private var darkWallpaperDim: Bool = false

    @State private var allInstalledApps: [InstalledApp] = []
    @State private var homeApps: [InstalledApp] = []

    private let homeStorageKey = "Glass27_SavedHomeApps_v4"
    private let themeStorageKey = "Glass27_IconTheme_v4"
    private let hueStorageKey = "Glass27_TintHue_v4"

    let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var activeTintColor: Color {
        Color(hue: tintHue, saturation: tintSaturation, brightness: 1.0)
    }

    var filteredLibraryApps: [InstalledApp] {
        if searchText.isEmpty { return allInstalledApps }
        return allInstalledApps.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.bundleID.localizedCaseInsensitiveContains(searchText)
        }
    }

    var groupedCategories: [(String, [InstalledApp])] {
        let groups = Dictionary(grouping: allInstalledApps, by: { $0.category })
        let order = ["Social & Web", "Media & Creativity", "Apps & Utilities", "Apple & System"]
        return order.compactMap { key in
            guard let items = groups[key], !items.isEmpty else { return nil }
            return (key, items)
        }
    }

    var formattedIslandTimer: String {
        let m = islandTimerSeconds / 60
        let s = islandTimerSeconds % 60
        return String(format: "%d:%02d", m, s)
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.18, blue: 0.36),
                    Color(red: 0.24, green: 0.10, blue: 0.32),
                    Color(red: 0.05, green: 0.08, blue: 0.14)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .overlay(Color.black.opacity(darkWallpaperDim ? 0.45 : 0.0))
            .ignoresSafeArea()

            if isLocked {
                lockScreenView
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else {
                VStack(spacing: 0) {
                    topDynamicIslandBar
                        .zIndex(20)

                    TabView(selection: $currentPage) {
                        homeScreenPage.tag(0)
                        appLibraryPage.tag(1)
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))

                    // Page Indicator Dots
                    HStack(spacing: 8) {
                        Capsule()
                            .fill(currentPage == 0 ? Color.white : Color.white.opacity(0.35))
                            .frame(width: currentPage == 0 ? 18 : 7, height: 7)
                            .onTapGesture { withAnimation { currentPage = 0 } }

                        Image(systemName: "square.grid.2x2.fill")
                            .font(.system(size: 10))
                            .foregroundColor(currentPage == 1 ? .white : .white.opacity(0.4))
                            .onTapGesture { withAnimation { currentPage = 1 } }
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 14)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 6)

                    floatingDock
                }
                .onTapGesture {
                    if islandExpanded {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                            islandExpanded = false
                        }
                    }
                }
            }
        }
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
            updateBattery()
            allInstalledApps = AppScanner.shared.getAllInstalledApps()
            loadState()
        }
        .onReceive(timer) { now in
            currentTime = now
            updateBattery()
            if islandTimerRunning && islandTimerSeconds > 0 {
                islandTimerSeconds -= 1
                if islandTimerSeconds == 0 {
                    islandTimerRunning = false
                }
            }
        }
        .sheet(isPresented: $showCustomizeSheet) {
            customizeDrawer
        }
    }

    func updateBattery() {
        let raw = UIDevice.current.batteryLevel
        if raw >= 0 {
            batteryLevel = Int(raw * 100)
        }
        let state = UIDevice.current.batteryState
        isCharging = (state == .charging || state == .full)
    }

    // MARK: - iOS 27 Dynamic Island
    var topDynamicIslandBar: some View {
        HStack(alignment: .top) {
            Text(currentTime, style: .time)
                .font(.caption.bold())
                .frame(width: 54, alignment: .leading)
                .padding(.top, 8)

            Spacer()

            Button {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.76)) {
                    islandExpanded.toggle()
                }
            } label: {
                VStack(spacing: 12) {
                    if !islandExpanded {
                        // Compact Pill (Shows Live Timer OR Charging OR Glass Status)
                        HStack(spacing: 8) {
                            if islandTimerSeconds > 0 {
                                Image(systemName: "timer")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.orange)
                                Spacer()
                                Text(formattedIslandTimer)
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundColor(.orange)
                            } else if isCharging {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.green)
                                Spacer()
                                Text("\(batteryLevel)%")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.green)
                            } else {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(iconTheme == .tinted ? activeTintColor : .cyan)
                                Spacer()
                                Text(iconTheme.rawValue)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.85))
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(width: islandTimerSeconds > 0 ? 142 : 126, height: 32)
                    } else {
                        // Expanded Dynamic Island Live Activity
                        VStack(spacing: 14) {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [isCharging ? .green : (iconTheme == .tinted ? activeTintColor : .cyan), .indigo],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 44, height: 44)
                                    .overlay(
                                        Image(systemName: isCharging ? "bolt.fill" : "applelogo")
                                            .foregroundColor(.white)
                                    )

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(islandTimerSeconds > 0 ? "Timer • \(formattedIslandTimer)" : "iOS 27 • \(batteryLevel)% Battery")
                                        .font(.subheadline.bold())
                                        .foregroundColor(.white)
                                    Text(isCharging ? "Charging • \(allInstalledApps.count) Apps Ready" : "\(allInstalledApps.count) Apps • \(iconTheme.rawValue) Mode")
                                        .font(.caption2)
                                        .foregroundColor(.white.opacity(0.65))
                                }

                                Spacer()

                                // Quick 1-Min Timer Toggle inside Island
                                Button {
                                    if islandTimerSeconds == 0 {
                                        islandTimerSeconds = 60
                                        islandTimerRunning = true
                                    } else {
                                        islandTimerRunning.toggle()
                                    }
                                } label: {
                                    Image(systemName: islandTimerRunning ? "pause.circle.fill" : "timer.circle.fill")
                                        .font(.title2)
                                        .foregroundColor(.orange)
                                }
                            }

                            HStack(spacing: 10) {
                                Button {
                                    islandExpanded = false
                                    showCustomizeSheet = true
                                } label: {
                                    Label("Style", systemImage: "paintbrush.fill")
                                        .font(.caption.bold())
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(Color.white.opacity(0.14), in: Capsule())
                                }

                                Button {
                                    islandExpanded = false
                                    withAnimation { currentPage = currentPage == 0 ? 1 : 0 }
                                } label: {
                                    Label(currentPage == 0 ? "Library" : "Home", systemImage: "square.grid.2x2")
                                        .font(.caption.bold())
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(Color.white.opacity(0.14), in: Capsule())
                                }

                                Button {
                                    islandExpanded = false
                                    withAnimation { isLocked = true }
                                } label: {
                                    Image(systemName: "lock.fill")
                                        .font(.caption.bold())
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(Color.white.opacity(0.14), in: Capsule())
                                }
                            }
                            .foregroundColor(.white)
                        }
                        .padding(16)
                        .frame(width: 340)
                    }
                }
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: islandExpanded ? 34 : 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: islandExpanded ? 34 : 20, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [.white.opacity(0.42), .white.opacity(0.08), .white.opacity(0.24)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )
                .shadow(color: .black.opacity(0.55), radius: 14, y: 6)
            }
            .buttonStyle(.plain)

            Spacer()

            HStack(spacing: 4) {
                Image(systemName: "wifi")
                Text("\(batteryLevel)%")
            }
            .font(.caption2.bold())
            .foregroundColor(isCharging ? .green : .white)
            .frame(width: 54, alignment: .trailing)
            .padding(.top, 8)
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    // MARK: - Lock Screen
    var lockScreenView: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.title3)
                .padding(.top, 40)

            Text(currentTime, style: .date)
                .font(.headline)
                .foregroundColor(.white.opacity(0.85))

            Text(currentTime, style: .time)
                .font(.system(size: 76, weight: .bold, design: .rounded))

            Spacer()

            Button {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                    isLocked = false
                }
            } label: {
                Text("Tap to Unlock")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 28)
                    .padding(.vertical, 12)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.4), lineWidth: 1))
            }
            .padding(.bottom, 30)
        }
    }

    // MARK: - Home Screen (Page 0)
    var homeScreenPage: some View {
        VStack(spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("iOS 27 • \(iconTheme.rawValue.uppercased())")
                        .font(.caption.bold())
                        .foregroundColor(iconTheme == .tinted ? activeTintColor : .cyan)
                    Text(currentTime, style: .time)
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundColor(iconTheme == .tinted ? activeTintColor : .white)
                    Text("Swipe left for App Library • Long-press to edit")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.75))
                }
                Spacer()
                Button {
                    showCustomizeSheet = true
                } label: {
                    Image(systemName: "paintbrush.fill")
                        .font(.title3)
                        .foregroundColor(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.15), in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.3), lineWidth: 1))
                }
            }
            .padding(18)
            .background(widgetBackground)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .stroke(iconTheme == .tinted ? activeTintColor.opacity(0.5) : .white.opacity(0.35), lineWidth: 1)
            )
            .padding(.horizontal)

            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 20) {
                    ForEach(homeApps) { app in
                        Button {
                            AppScanner.shared.launch(bundleID: app.bundleID)
                        } label: {
                            VStack(spacing: 6) {
                                ThemedAppIcon(
                                    bundleID: app.bundleID,
                                    fallbackName: app.name,
                                    theme: iconTheme,
                                    tintColor: activeTintColor,
                                    size: 60,
                                    cornerRadius: 16
                                )

                                Text(app.name)
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .foregroundColor(.white)
                            }
                        }
                        .contextMenu {
                            Button {
                                showCustomizeSheet = true
                            } label: {
                                Label("Customize Icon Style", systemImage: "paintbrush")
                            }

                            Button(role: .destructive) {
                                removeAppFromHome(app)
                            } label: {
                                Label("Remove from Home Screen", systemImage: "minus.circle")
                            }
                        }
                    }

                    Button {
                        withAnimation { currentPage = 1 }
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(.title2.bold())
                                .foregroundColor(.white)
                                .frame(width: 60, height: 60)
                                .background(.ultraThinMaterial)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [5])))

                            Text("App Library")
                                .font(.caption2)
                                .foregroundColor(.white.opacity(0.85))
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.top, 4)
            }
        }
    }

    // MARK: - App Library (Page 1)
    var appLibraryPage: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.white.opacity(0.75))
                TextField("App Library (\(allInstalledApps.count) Apps)", text: $searchText)
                    .foregroundColor(.white)
                    .autocapitalization(.none)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.white.opacity(0.6))
                    }
                }
            }
            .padding(12)
            .background(widgetBackground)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.3), lineWidth: 1))
            .padding(.horizontal)

            ScrollView {
                if searchText.isEmpty {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                        ForEach(groupedCategories, id: \.0) { category, apps in
                            VStack(alignment: .leading, spacing: 8) {
                                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                    ForEach(apps.prefix(4)) { app in
                                        Button {
                                            AppScanner.shared.launch(bundleID: app.bundleID)
                                        } label: {
                                            ThemedAppIcon(
                                                bundleID: app.bundleID,
                                                fallbackName: app.name,
                                                theme: iconTheme,
                                                tintColor: activeTintColor,
                                                size: 52,
                                                cornerRadius: 13
                                            )
                                        }
                                        .contextMenu {
                                            appMembershipMenu(for: app)
                                        }
                                    }
                                }
                                .padding(12)
                                .background(widgetBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.3), lineWidth: 1))

                                Text(category)
                                    .font(.caption.bold())
                                    .foregroundColor(.white.opacity(0.9))
                                    .padding(.leading, 6)
                            }
                        }
                    }
                    .padding(.horizontal)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(searchText.isEmpty ? "All Installed Apps" : "Search Results")
                        .font(.subheadline.bold())
                        .foregroundColor(.white.opacity(0.85))
                        .padding(.horizontal)
                        .padding(.top, 8)

                    ForEach(filteredLibraryApps) { app in
                        let isOnHome = homeApps.contains(app)
                        HStack(spacing: 12) {
                            Button {
                                AppScanner.shared.launch(bundleID: app.bundleID)
                            } label: {
                                HStack(spacing: 12) {
                                    ThemedAppIcon(
                                        bundleID: app.bundleID,
                                        fallbackName: app.name,
                                        theme: iconTheme,
                                        tintColor: activeTintColor,
                                        size: 42,
                                        cornerRadius: 11
                                    )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(app.name)
                                            .font(.subheadline.bold())
                                            .foregroundColor(.white)
                                        Text(isOnHome ? "On Home Screen" : "App Library Only")
                                            .font(.caption2)
                                            .foregroundColor(isOnHome ? .cyan : .white.opacity(0.6))
                                    }
                                }
                            }

                            Spacer()

                            Button {
                                withAnimation {
                                    if isOnHome {
                                        removeAppFromHome(app)
                                    } else {
                                        addAppToHome(app)
                                    }
                                }
                            } label: {
                                Image(systemName: isOnHome ? "checkmark.circle.fill" : "plus.circle.fill")
                                    .font(.title2)
                                    .foregroundColor(isOnHome ? .green : .white.opacity(0.85))
                            }
                        }
                        .padding(10)
                        .background(widgetBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(.horizontal)
                    }
                }
                .padding(.bottom, 12)
            }
        }
    }

    @ViewBuilder
    func appMembershipMenu(for app: InstalledApp) -> some View {
        let isOnHome = homeApps.contains(app)
        if isOnHome {
            Button(role: .destructive) {
                removeAppFromHome(app)
            } label: {
                Label("Remove from Home Screen", systemImage: "minus.circle")
            }
        } else {
            Button {
                addAppToHome(app)
            } label: {
                Label("Add to Home Screen", systemImage: "plus.app")
            }
        }
    }

    var floatingDock: some View {
        HStack(spacing: 24) {
            dockTile(bundleID: "com.apple.mobilephone", name: "Phone")
            dockTile(bundleID: "com.apple.mobilesafari", name: "Safari")
            dockTile(bundleID: "com.apple.MobileSMS", name: "Messages")

            Button {
                withAnimation { isLocked = true }
            } label: {
                Image(systemName: "lock.fill")
                    .font(.title2)
                    .foregroundColor(iconTheme == .tinted ? activeTintColor : .white)
                    .frame(width: 54, height: 54)
                    .background(iconTheme == .dark ? Color.black.opacity(0.75) : Color.white.opacity(0.12))
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(0.35), lineWidth: 1))
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .background(widgetBackground)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 30).stroke(.white.opacity(0.35), lineWidth: 1))
        .padding(.bottom, 10)
    }

    @ViewBuilder
    var widgetBackground: some View {
        switch iconTheme {
        case .dark:
            Color.black.opacity(0.68).background(.ultraThinMaterial)
        case .clear:
            Color.white.opacity(0.10).background(.ultraThinMaterial)
        case .tinted:
            activeTintColor.opacity(0.15).background(.ultraThinMaterial)
        case .standard:
            Color.white.opacity(0.16).background(.ultraThinMaterial)
        }
    }

    func dockTile(bundleID: String, name: String) -> some View {
        Button {
            AppScanner.shared.launch(bundleID: bundleID)
        } label: {
            ThemedAppIcon(
                bundleID: bundleID,
                fallbackName: name,
                theme: iconTheme,
                tintColor: activeTintColor,
                size: 54,
                cornerRadius: 15
            )
        }
    }

    var customizeDrawer: some View {
        NavigationView {
            VStack(spacing: 24) {
                HStack(spacing: 18) {
                    ForEach(homeApps.prefix(4)) { app in
                        ThemedAppIcon(
                            bundleID: app.bundleID,
                            fallbackName: app.name,
                            theme: iconTheme,
                            tintColor: activeTintColor,
                            size: 58,
                            cornerRadius: 15
                        )
                    }
                }
                .padding(.top, 10)

                Picker("Icon Appearance", selection: $iconTheme) {
                    ForEach(HomeIconTheme.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .onChange(of: iconTheme) { _ in savePreferences() }

                if iconTheme == .tinted {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Tint Color").font(.subheadline.bold())
                        Slider(value: $tintHue, in: 0...1)
                            .accentColor(activeTintColor)
                            .onChange(of: tintHue) { _ in savePreferences() }

                        Text("Intensity").font(.subheadline.bold())
                        Slider(value: $tintSaturation, in: 0.2...1.0)
                            .accentColor(activeTintColor)
                            .onChange(of: tintSaturation) { _ in savePreferences() }
                    }
                    .padding()
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                    .padding(.horizontal)
                }

                Toggle("Dim Wallpaper for Contrast", isOn: $darkWallpaperDim)
                    .padding(.horizontal)

                Spacer()
            }
            .navigationTitle("Customize Home Screen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") { showCustomizeSheet = false }
            }
        }
    }

    func addAppToHome(_ app: InstalledApp) {
        if !homeApps.contains(app) {
            homeApps.append(app)
            saveHomeApps()
        }
    }

    func removeAppFromHome(_ app: InstalledApp) {
        homeApps.removeAll { $0.id == app.id }
        saveHomeApps()
    }

    func saveHomeApps() {
        if let encoded = try? JSONEncoder().encode(homeApps) {
            UserDefaults.standard.set(encoded, forKey: homeStorageKey)
        }
    }

    func savePreferences() {
        UserDefaults.standard.set(iconTheme.rawValue, forKey: themeStorageKey)
        UserDefaults.standard.set(tintHue, forKey: hueStorageKey)
    }

    func loadState() {
        if let savedTheme = UserDefaults.standard.string(forKey: themeStorageKey),
           let parsed = HomeIconTheme(rawValue: savedTheme) {
            iconTheme = parsed
        }
        if UserDefaults.standard.object(forKey: hueStorageKey) != nil {
            tintHue = UserDefaults.standard.double(forKey: hueStorageKey)
        }

        if let data = UserDefaults.standard.data(forKey: homeStorageKey),
           let decoded = try? JSONDecoder().decode([InstalledApp].self, from: data) {
            homeApps = decoded
            return
        }

        let defaults = ["com.apple.camera", "com.apple.mobileslideshow", "com.apple.Maps", "com.apple.Preferences"]
        homeApps = allInstalledApps.filter { defaults.contains($0.bundleID) }
    }
}

struct ThemedAppIcon: View {
    let bundleID: String
    let fallbackName: String
    let theme: HomeIconTheme
    let tintColor: Color
    let size: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        let rawIcon = AppScanner.shared.getRealIcon(for: bundleID)

        ZStack {
            switch theme {
            case .standard:
                if let img = rawIcon {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    fallbackGlyph
                }

            case .dark:
                Color(red: 0.09, green: 0.09, blue: 0.11)
                if let img = rawIcon {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .contrast(1.35)
                        .saturation(1.25)
                        .brightness(-0.18)
                        .blendMode(.plusLighter)
                } else {
                    fallbackGlyph
                }

            case .clear:
                Color.white.opacity(0.08)
                if let img = rawIcon {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .saturation(0.0)
                        .contrast(1.45)
                        .opacity(0.62)
                        .blendMode(.screen)
                } else {
                    fallbackGlyph
                }
                LinearGradient(
                    colors: [.white.opacity(0.45), .clear, .white.opacity(0.18)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

            case .tinted:
                Color(red: 0.08, green: 0.09, blue: 0.12)
                if let img = rawIcon {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .saturation(0.0)
                        .contrast(1.3)
                        .colorMultiply(tintColor)
                } else {
                    fallbackGlyph.foregroundColor(tintColor)
                }
            }
        }
        .frame(width: size, height: size)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(borderGradient, lineWidth: theme == .clear ? 1.2 : 0.8)
        )
        .shadow(color: .black.opacity(0.28), radius: 6, y: 3)
    }

    var borderGradient: LinearGradient {
        switch theme {
        case .clear:
            return LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.15), .white.opacity(0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .tinted:
            return LinearGradient(colors: [tintColor.opacity(0.6), .white.opacity(0.1)], startPoint: .topLeading, endPoint: .bottomTrailing)
        default:
            return LinearGradient(colors: [.white.opacity(0.25), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    var fallbackGlyph: some View {
        Text(String(fallbackName.prefix(1)).uppercased())
            .font(.title2.bold())
            .foregroundColor(.white)
    }
}
