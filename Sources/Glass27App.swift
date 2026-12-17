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

struct InstalledApp: Identifiable, Codable, Equatable {
    var id: String { bundleID }
    let name: String
    let bundleID: String
    let isSystem: Bool
}

// Unsandboxed TrollStore App & Icon Bridge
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

            results.append(InstalledApp(
                name: localizedName,
                bundleID: bundleID,
                isSystem: appType == "System"
            ))
        }

        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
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
    @State private var showAppPicker = false
    @State private var showCustomizeSheet = false
    @State private var searchText = ""
    @State private var currentTime = Date()

    // iOS 27 Theme States: Default, Dark, Clear, Tinted
    @State private var iconTheme: HomeIconTheme = .clear
    @State private var tintHue: Double = 0.55
    @State private var tintSaturation: Double = 0.85
    @State private var darkWallpaperDim: Bool = false

    @State private var installedApps: [InstalledApp] = []
    @State private var homeApps: [InstalledApp] = []

    private let homeStorageKey = "Glass27_SavedHomeApps"
    private let themeStorageKey = "Glass27_IconTheme"
    private let hueStorageKey = "Glass27_TintHue"

    let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var activeTintColor: Color {
        Color(hue: tintHue, saturation: tintSaturation, brightness: 1.0)
    }

    var filteredApps: [InstalledApp] {
        if searchText.isEmpty { return installedApps }
        return installedApps.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        ZStack {
            // Dynamic Wallpaper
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
                homeScreenView
                    .transition(.opacity)
            }
        }
        .onAppear {
            installedApps = AppScanner.shared.getAllInstalledApps()
            loadState()
        }
        .onReceive(timer) { currentTime = $0 }
        .sheet(isPresented: $showAppPicker) {
            appLibrarySheet
        }
        .sheet(isPresented: $showCustomizeSheet) {
            customizeDrawer
        }
    }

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

    var homeScreenView: some View {
        VStack(spacing: 16) {
            // Top Bar: Edit / Customize & Add Apps
            HStack(spacing: 10) {
                Button {
                    showCustomizeSheet = true
                } label: {
                    Label("Customize", systemImage: "paintbrush.fill")
                        .font(.caption.bold())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.35), lineWidth: 1))
                }

                Spacer()

                Button {
                    showAppPicker = true
                } label: {
                    Label("Add Apps", systemImage: "plus")
                        .font(.caption.bold())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.35), lineWidth: 1))
                }
            }
            .padding(.horizontal)

            // Adaptive Liquid Glass / Dark / Tinted Widget
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("iOS 27 • \(iconTheme.rawValue.uppercased())")
                        .font(.caption.bold())
                        .foregroundColor(iconTheme == .tinted ? activeTintColor : .cyan)
                    Text(currentTime, style: .time)
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundColor(iconTheme == .tinted ? activeTintColor : .white)
                    Text(currentTime, style: .date)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.8))
                }
                Spacer()
                Image(systemName: "applelogo")
                    .font(.system(size: 38))
                    .foregroundColor(iconTheme == .tinted ? activeTintColor : .white.opacity(0.85))
            }
            .padding(18)
            .background(widgetBackground)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .stroke(iconTheme == .tinted ? activeTintColor.opacity(0.5) : .white.opacity(0.35), lineWidth: 1)
            )
            .padding(.horizontal)

            // App Grid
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
                                removeApp(app)
                            } label: {
                                Label("Remove from Home Screen", systemImage: "minus.circle")
                            }
                        }
                    }

                    // "+" Add Tile
                    Button {
                        showAppPicker = true
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(.title2.bold())
                                .foregroundColor(.white)
                                .frame(width: 60, height: 60)
                                .background(.ultraThinMaterial)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [5])))

                            Text("Add App")
                                .font(.caption2)
                                .foregroundColor(.white.opacity(0.85))
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.top, 6)
            }

            // Floating Dock (Adapts to Dark / Clear / Tinted)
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

    // Apple-style Home Screen Customize Sheet (Default / Dark / Clear / Tinted)
    var customizeDrawer: some View {
        NavigationView {
            VStack(spacing: 24) {
                // Live Icon Preview Strip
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

                // 4-Mode Selector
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
                        Text("Tint Color")
                            .font(.subheadline.bold())

                        // Rainbow Hue Slider
                        Slider(value: $tintHue, in: 0...1)
                            .accentColor(activeTintColor)
                            .onChange(of: tintHue) { _ in savePreferences() }

                        Text("Intensity")
                            .font(.subheadline.bold())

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

    var appLibrarySheet: some View {
        NavigationView {
            List(filteredApps) { app in
                let isAdded = homeApps.contains(app)
                HStack(spacing: 12) {
                    ThemedAppIcon(
                        bundleID: app.bundleID,
                        fallbackName: app.name,
                        theme: iconTheme,
                        tintColor: activeTintColor,
                        size: 38,
                        cornerRadius: 10
                    )
                    VStack(alignment: .leading) {
                        Text(app.name).font(.headline)
                        Text(app.bundleID).font(.caption2).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button {
                        if isAdded { removeApp(app) } else { addApp(app) }
                    } label: {
                        Image(systemName: isAdded ? "checkmark.circle.fill" : "plus.circle")
                            .font(.title2)
                            .foregroundColor(isAdded ? .green : .blue)
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Search \(installedApps.count) installed apps")
            .navigationTitle("Installed Apps")
            .toolbar {
                Button("Done") { showAppPicker = false }
            }
        }
    }

    func addApp(_ app: InstalledApp) {
        if !homeApps.contains(app) {
            homeApps.append(app)
            saveHomeApps()
        }
    }

    func removeApp(_ app: InstalledApp) {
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
        homeApps = installedApps.filter { defaults.contains($0.bundleID) }
    }
}

// Renders any installed app's icon in Default, Dark, Clear (Liquid Glass), or Tinted mode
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
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                } else {
                    fallbackGlyph
                }

            case .dark:
                // Deep dark plate + high-contrast vivid foreground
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
                // iOS 27 Translucent Liquid Glass Refraction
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
                // Dark base + Monochrome Tint Color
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
