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

final class AppScanner: ObservableObject {
    static let shared = AppScanner()
    private var iconCache: [String: UIImage] = [:]
    private var darkGlyphCache: [String: UIImage] = [:]
    private var appStoreFetchInProgress = Set<String>()
    private let ciContext = CIContext()

    @Published var iconRefreshTrigger = UUID()

    func getAllInstalledApps() -> [InstalledApp] {
        guard let workspaceClass = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type,
              let workspace = workspaceClass.perform(NSSelectorFromString("defaultWorkspace"))?.takeUnretainedValue() as? NSObject else {
            return fallbackApps()
        }

        var proxies: [NSObject] = []
        if let list1 = workspace.perform(NSSelectorFromString("allInstalledApplications"))?.takeUnretainedValue() as? [NSObject], !list1.isEmpty {
            proxies = list1
        } else if let list2 = workspace.perform(NSSelectorFromString("allApplications"))?.takeUnretainedValue() as? [NSObject], !list2.isEmpty {
            proxies = list2
        }

        if proxies.isEmpty {
            return fallbackApps()
        }

        var results: [InstalledApp] = []
        var seenIDs = Set<String>()

        for proxy in proxies {
            let bundleID = (proxy.perform(NSSelectorFromString("applicationIdentifier"))?.takeUnretainedValue() as? String) ?? ""
            let appType = (proxy.perform(NSSelectorFromString("applicationType"))?.takeUnretainedValue() as? String) ?? ""
            let localizedName = (proxy.perform(NSSelectorFromString("localizedName"))?.takeUnretainedValue() as? String) ?? bundleID

            if bundleID.isEmpty || seenIDs.contains(bundleID) || bundleID == "com.nova27.launcher" {
                continue
            }
            if appType == "Internal" || appType == "Hidden" {
                continue
            }

            seenIDs.insert(bundleID)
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

    private func fallbackApps() -> [InstalledApp] {
        let common: [(String, String, Bool)] = [
            ("App Store", "com.apple.AppStore", true),
            ("Calendar", "com.apple.mobilecal", true),
            ("Camera", "com.apple.camera", true),
            ("Clock", "com.apple.mobiletimer", true),
            ("FaceTime", "com.apple.facetime", true),
            ("Files", "com.apple.DocumentsApp", true),
            ("Health", "com.apple.Health", true),
            ("Mail", "com.apple.mobilemail", true),
            ("Maps", "com.apple.Maps", true),
            ("Messages", "com.apple.MobileSMS", true),
            ("Music", "com.apple.Music", true),
            ("Notes", "com.apple.mobilenotes", true),
            ("Phone", "com.apple.mobilephone", true),
            ("Photos", "com.apple.mobileslideshow", true),
            ("Safari", "com.apple.mobilesafari", true),
            ("Settings", "com.apple.Preferences", true),
            ("Shortcuts", "com.apple.shortcuts", true),
            ("Weather", "com.apple.weather", true)
        ]
        return common.map {
            InstalledApp(name: $0.0, bundleID: $0.1, isSystem: $0.2, category: categorize(bundleID: $0.1, isSystem: $0.2))
        }
    }

    private func categorize(bundleID: String, isSystem: Bool) -> String {
        let lower = bundleID.lowercased()
        if lower.contains("sms") || lower.contains("mail") || lower.contains("safari") || lower.contains("discord") || lower.contains("instagram") || lower.contains("twitter") || lower.contains("whatsapp") || lower.contains("reddit") || lower.contains("snapchat") || lower.contains("tiktok") || lower.contains("facetime") {
            return "Social & Web"
        }
        if lower.contains("camera") || lower.contains("photo") || lower.contains("music") || lower.contains("youtube") || lower.contains("spotify") || lower.contains("tv") || lower.contains("podcast") || lower.contains("netflix") || lower.contains("game") || lower.contains("roblox") || lower.contains("recroom") {
            return "Media & Games"
        }
        if isSystem {
            return "Apple & System"
        }
        return "Apps & Utilities"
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
        guard !bundleID.hasPrefix("com.apple."),
              !appStoreFetchInProgress.contains(bundleID),
              let lookupURL = URL(string: "https://apple.com") else { return }

        appStoreFetchInProgress.insert(bundleID)

        URLSession.shared.dataTask(with: lookupURL) { [weak self] data, _, _ in
            guard let self = self,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [[String: Any]],
                  let first = results.first,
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
        colorFilter.saturation = 1.65
        colorFilter.contrast = 1.65
        colorFilter.brightness = -0.22

        guard let output = colorFilter.outputImage,
              let cgImg = ciContext.createCGImage(output, from: output.extent) else {
            return raw
        }
        let processed = UIImage(cgImage: cgImg, scale: raw.scale, orientation: raw.imageOrientation)
        darkGlyphCache[bundleID] = processed
        return processed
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

    func saveWallpaperImage(_ image: UIImage) {
        guard let data = image.jpegData(compressionQuality: 0.9),
              let url = wallpaperFileURL() else { return }
        try? data.write(to: url)
    }

    func loadWallpaperImage() -> UIImage? {
        guard let url = wallpaperFileURL(),
              let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    private func wallpaperFileURL() -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Nova27_CustomWallpaper.jpg")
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
struct CustomizeHomeSheet: View {
    let homeApps: [InstalledApp]
    @Binding var iconTheme: HomeIconTheme
    @Binding var useiOS27Redesigns: Bool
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
                            ThemedAppIcon(
                                bundleID: app.bundleID,
                                fallbackName: app.name,
                                theme: iconTheme,
                                tintColor: activeTintColor,
                                useiOS27Art: useiOS27Redesigns,
                                size: 54,
                                cornerRadius: 14
                            )
                        }
                        Spacer()
                    }
                    .padding(.vertical, 6)

                    Picker("Style", selection: $iconTheme) {
                        ForEach(HomeIconTheme.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: iconTheme) { _ in onSave() }

                    Toggle("iOS 27 Redesigned Apple Icons", isOn: $useiOS27Redesigns)
                        .onChange(of: useiOS27Redesigns) { _ in onSave() }

                    if iconTheme == .tinted {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Tint Hue").font(.caption.bold())
                            Slider(value: $tintHue, in: 0...1)
                                .accentColor(activeTintColor)
                                .onChange(of: tintHue) { _ in onSave() }

                            Text("Intensity").font(.caption.bold())
                            Slider(value: $tintSaturation, in: 0.2...1.0)
                                .accentColor(activeTintColor)
                                .onChange(of: tintSaturation) { _ in onSave() }
                        }
                    }
                }

                Section("Wallpaper") {
                    Picker("Background", selection: $wallpaperPreset) {
                        ForEach(WallpaperPreset.allCases, id: \.self) { preset in
                            Text(preset.rawValue).tag(preset)
                        }
                    }
                    .onChange(of: wallpaperPreset) { newVal in
                        if newVal == .customPhoto && customWallpaperImage == nil {
                            showPhotoPicker = true
                        }
                        onSave()
                    }

                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label("Choose Wallpaper from Photos", systemImage: "photo.on.rectangle.angled")
                    }

                    Toggle("Dim Wallpaper for Contrast", isOn: $darkWallpaperDim)
                }
            }
            .navigationTitle("Customize Nova 27")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") {
                    presentationMode.wrappedValue.dismiss()
                }
            }
            .sheet(isPresented: $showPhotoPicker) {
                WallpaperImagePicker(image: $pickedPhoto)
            }
            .onChange(of: pickedPhoto) { newImg in
                if let img = newImg {
                    customWallpaperImage = img
                    wallpaperPreset = .customPhoto
                    AppScanner.shared.saveWallpaperImage(img)
                    onSave()
                }
            }
        }
    }
}

struct WallpaperImagePicker: UIViewControllerRepresentable {
    @Binding var image: UIImage?
    @Environment(\.presentationMode) var presentationMode

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: WallpaperImagePicker
        init(_ parent: WallpaperImagePicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let uiImage = info[.originalImage] as? UIImage {
                parent.image = uiImage
            }
            parent.presentationMode.wrappedValue.dismiss()
        }
    }
}

struct iOS27IconSpec {
    let symbol: String
    let topColor: Color
    let bottomColor: Color
    let darkNeonColor: Color
    let symbolColor: Color
}

func getiOS27Spec(for bundleID: String) -> iOS27IconSpec? {
    switch bundleID {
    case "com.apple.camera":
        return iOS27IconSpec(symbol: "camera.aperture", topColor: Color(red: 0.25, green: 0.27, blue: 0.32), bottomColor: Color(red: 0.10, green: 0.11, blue: 0.14), darkNeonColor: .cyan, symbolColor: .white)
    case "com.apple.mobileslideshow":
        return iOS27IconSpec(symbol: "camera.macro", topColor: Color(red: 0.96, green: 0.97, blue: 1.0), bottomColor: Color(red: 0.82, green: 0.88, blue: 0.98), darkNeonColor: Color(red: 1.0, green: 0.36, blue: 0.62), symbolColor: Color(red: 0.95, green: 0.32, blue: 0.55))
    case "com.apple.Preferences":
        return iOS27IconSpec(symbol: "gearshape.2.fill", topColor: Color(red: 0.48, green: 0.52, blue: 0.58), bottomColor: Color(red: 0.22, green: 0.24, blue: 0.28), darkNeonColor: Color(red: 0.72, green: 0.78, blue: 0.86), symbolColor: .white)
    case "com.apple.mobilesafari":
        return iOS27IconSpec(symbol: "safari.fill", topColor: Color(red: 0.15, green: 0.72, blue: 0.98), bottomColor: Color(red: 0.08, green: 0.36, blue: 0.88), darkNeonColor: Color(red: 0.22, green: 0.76, blue: 1.0), symbolColor: .white)
    case "com.apple.MobileSMS":
        return iOS27IconSpec(symbol: "bubble.left.and.bubble.right.fill", topColor: Color(red: 0.24, green: 0.92, blue: 0.48), bottomColor: Color(red: 0.08, green: 0.68, blue: 0.30), darkNeonColor: Color(red: 0.26, green: 0.96, blue: 0.50), symbolColor: .white)
    case "com.apple.mobilephone":
        return iOS27IconSpec(symbol: "phone.fill", topColor: Color(red: 0.22, green: 0.90, blue: 0.45), bottomColor: Color(red: 0.07, green: 0.65, blue: 0.28), darkNeonColor: Color(red: 0.26, green: 0.96, blue: 0.50), symbolColor: .white)
    case "com.apple.Music":
        return iOS27IconSpec(symbol: "music.note", topColor: Color(red: 0.98, green: 0.28, blue: 0.45), bottomColor: Color(red: 0.85, green: 0.10, blue: 0.30), darkNeonColor: Color(red: 1.0, green: 0.30, blue: 0.48), symbolColor: .white)
    case "com.apple.Maps":
        return iOS27IconSpec(symbol: "location.north.circle.fill", topColor: Color(red: 0.22, green: 0.82, blue: 0.58), bottomColor: Color(red: 0.12, green: 0.52, blue: 0.88), darkNeonColor: Color(red: 0.28, green: 0.88, blue: 0.65), symbolColor: .white)
    case "com.apple.AppStore":
        return iOS27IconSpec(symbol: "swift", topColor: Color(red: 0.16, green: 0.68, blue: 0.98), bottomColor: Color(red: 0.10, green: 0.35, blue: 0.85), darkNeonColor: Color(red: 0.24, green: 0.72, blue: 1.0), symbolColor: .white)
    case "com.apple.mobilenotes":
        return iOS27IconSpec(symbol: "note.text", topColor: Color(red: 0.98, green: 0.82, blue: 0.20), bottomColor: Color(red: 0.95, green: 0.65, blue: 0.10), darkNeonColor: Color(red: 1.0, green: 0.84, blue: 0.22), symbolColor: .white)
    case "com.apple.weather":
        return iOS27IconSpec(symbol: "cloud.sun.fill", topColor: Color(red: 0.20, green: 0.65, blue: 0.98), bottomColor: Color(red: 0.10, green: 0.40, blue: 0.82), darkNeonColor: Color(red: 0.35, green: 0.78, blue: 1.0), symbolColor: .yellow)
    case "com.apple.mobiletimer":
        return iOS27IconSpec(symbol: "clock.fill", topColor: Color(red: 0.16, green: 0.17, blue: 0.20), bottomColor: Color(red: 0.06, green: 0.06, blue: 0.08), darkNeonColor: .orange, symbolColor: .orange)
    case "com.apple.facetime":
        return iOS27IconSpec(symbol: "video.fill", topColor: Color(red: 0.25, green: 0.92, blue: 0.48), bottomColor: Color(red: 0.08, green: 0.68, blue: 0.32), darkNeonColor: Color(red: 0.26, green: 0.96, blue: 0.50), symbolColor: .white)
    case "com.apple.mobilemail":
        return iOS27IconSpec(symbol: "envelope.fill", topColor: Color(red: 0.18, green: 0.68, blue: 0.98), bottomColor: Color(red: 0.09, green: 0.42, blue: 0.88), darkNeonColor: Color(red: 0.24, green: 0.72, blue: 1.0), symbolColor: .white)
    case "com.apple.mobilecal":
        return iOS27IconSpec(symbol: "calendar", topColor: Color(red: 0.98, green: 0.98, blue: 1.0), bottomColor: Color(red: 0.88, green: 0.90, blue: 0.94), darkNeonColor: Color(red: 1.0, green: 0.32, blue: 0.32), symbolColor: .red)
    case "com.apple.shortcuts":
        return iOS27IconSpec(symbol: "square.stack.3d.up.fill", topColor: Color(red: 0.42, green: 0.32, blue: 0.95), bottomColor: Color(red: 0.90, green: 0.28, blue: 0.58), darkNeonColor: Color(red: 0.76, green: 0.45, blue: 1.0), symbolColor: .white)
    case "com.apple.Health":
        return iOS27IconSpec(symbol: "heart.fill", topColor: Color(red: 0.98, green: 0.95, blue: 0.96), bottomColor: Color(red: 0.94, green: 0.86, blue: 0.88), darkNeonColor: Color(red: 1.0, green: 0.32, blue: 0.52), symbolColor: .pink)
    case "com.apple.DocumentsApp":
        return iOS27IconSpec(symbol: "folder.fill", topColor: Color(red: 0.22, green: 0.72, blue: 0.98), bottomColor: Color(red: 0.10, green: 0.46, blue: 0.88), darkNeonColor: Color(red: 0.24, green: 0.76, blue: 1.0), symbolColor: .white)
    default:
        return nil
    }
}

struct ThemedAppIcon: View {
    let bundleID: String
    let fallbackName: String
    let theme: HomeIconTheme
    let tintColor: Color
    let useiOS27Art: Bool
    let size: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        let spec = useiOS27Art ? getiOS27Spec(for: bundleID) : nil

        ZStack {
            if let s = spec {
                switch theme {
                case .standard:
                    LinearGradient(colors: [s.topColor, s.bottomColor], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: s.symbol)
                        .font(.system(size: size * 0.46, weight: .bold))
                        .foregroundColor(s.symbolColor)

                case .dark:
                    smokedDarkGlassBase
                    Image(systemName: s.symbol)
                        .font(.system(size: size * 0.48, weight: .bold))
                        .foregroundColor(s.darkNeonColor)
                        .shadow(color: s.darkNeonColor.opacity(0.45), radius: 6)

                case .clear:
                    Color.white.opacity(0.14)
                    Image(systemName: s.symbol)
                        .font(.system(size: size * 0.46, weight: .semibold))
                        .foregroundColor(.white.opacity(0.85))

                case .tinted:
                    smokedDarkGlassBase
                    Image(systemName: s.symbol)
                        .font(.system(size: size * 0.46, weight: .bold))
                        .foregroundColor(tintColor)
                }
            } else {
                switch theme {
                case .standard:
                    if let img = AppScanner.shared.getRealIcon(for: bundleID) {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        fallbackGlyph(color: .white)
                    }

                case .dark:
                    smokedDarkGlassBase
                    if let darkImg = AppScanner.shared.getDarkGlassyGlyph(for: bundleID) {
                        Image(uiImage: darkImg)
                            .resizable()
                            .scaledToFill()
                            .blendMode(.lighten)
                    } else {
                        fallbackGlyph(color: .orange)
                    }

                case .clear:
                    Color.white.opacity(0.14)
                    if let img = AppScanner.shared.getRealIcon(for: bundleID) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .saturation(0.0)
                            .contrast(1.35)
                            .opacity(0.68)
                            .blendMode(.screen)
                    } else {
                        fallbackGlyph(color: .white)
                    }

                case .tinted:
                    smokedDarkGlassBase
                    if let img = AppScanner.shared.getRealIcon(for: bundleID) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .saturation(0.0)
                            .contrast(1.35)
                            .colorMultiply(tintColor)
                            .blendMode(.lighten)
                    } else {
                        fallbackGlyph(color: tintColor)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.28), radius: 5, y: 3)
    }

    var smokedDarkGlassBase: some View {
        ZStack {
            Color.black.opacity(0.64)
            LinearGradient(
                colors: [.white.opacity(0.16), .clear, .white.opacity(0.04)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    func fallbackGlyph(color: Color) -> some View {
        Text(String(fallbackName.prefix(1)).uppercased())
            .font(.title2.bold())
            .foregroundColor(color)
    }
}
