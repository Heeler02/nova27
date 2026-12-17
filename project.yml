import SwiftUI

struct AppTile: Identifiable {
    let id = UUID()
    let name: String
    let icon: String
    let scheme: String
    let tint: Color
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
    @State private var showControlCenter = false
    @State private var brightness: Double = 1.0
    @State private var currentTime = Date()
    @Environment(\.openURL) var openURL

    let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    let apps: [AppTile] = [
        AppTile(name: "Messages", icon: "message.fill", scheme: "sms://", tint: .green),
        AppTile(name: "Safari", icon: "safari.fill", scheme: "https://apple.com", tint: .blue),
        AppTile(name: "Photos", icon: "photo.on.rectangle.angled", scheme: "photos-redirect://", tint: .pink),
        AppTile(name: "Calendar", icon: "calendar", scheme: "calshow://", tint: .red),
        AppTile(name: "Maps", icon: "map.fill", scheme: "maps://", tint: .cyan),
        AppTile(name: "Music", icon: "music.note", scheme: "music://", tint: .purple),
        AppTile(name: "Notes", icon: "note.text", scheme: "mobilenotes://", tint: .yellow),
        AppTile(name: "Shortcuts", icon: "square.stack.3d.up.fill", scheme: "shortcuts://", tint: .indigo)
    ]

    var body: some View {
        ZStack {
            // iOS 27 Depth Wallpaper
            LinearGradient(
                colors: [Color(red: 0.08, green: 0.14, blue: 0.28), Color(red: 0.18, green: 0.08, blue: 0.25), .black],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .brightness(brightness - 1.0)
            .ignoresSafeArea()

            if isLocked {
                lockScreenView
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else {
                homeScreenView
                    .transition(.opacity)
            }

            if showControlCenter {
                controlCenterOverlay
                    .transition(.opacity)
            }
        }
        .onReceive(timer) { input in
            currentTime = input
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

            // Liquid Glass Notification Card
            HStack {
                Image(systemName: "sparkles")
                    .font(.title2)
                VStack(alignment: .leading) {
                    Text("iOS 27 Liquid Glass")
                        .font(.subheadline.bold())
                    Text("TrollStore Native Build Active")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.8))
                }
                Spacer()
            }
            .padding()
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.35), lineWidth: 1))
            .padding(.horizontal)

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
        VStack(spacing: 22) {
            // Top Bar with Control Center Trigger
            HStack {
                Text(currentTime, style: .time)
                    .font(.caption.bold())
                Spacer()
                Button {
                    withAnimation { showControlCenter = true }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "wifi")
                        Image(systemName: "battery.100")
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                }
            }
            .padding(.horizontal)

            // Liquid Glass Smart Widget
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("iOS 27")
                        .font(.caption.bold())
                        .foregroundColor(.cyan)
                    Text(currentTime, style: .time)
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                    Text(currentTime, style: .date)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.8))
                }
                Spacer()
                Image(systemName: "applelogo")
                    .font(.system(size: 40))
                    .foregroundColor(.white.opacity(0.85))
            }
            .padding(20)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28).stroke(.white.opacity(0.35), lineWidth: 1))
            .padding(.horizontal)

            // App Grid
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 20) {
                ForEach(apps) { app in
                    Button {
                        if let url = URL(string: app.scheme) {
                            openURL(url)
                        }
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: app.icon)
                                .font(.title2)
                                .foregroundColor(.white)
                                .frame(width: 60, height: 60)
                                .background(app.tint.opacity(0.35))
                                .background(.ultraThinMaterial)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.4), lineWidth: 1))

                            Text(app.name)
                                .font(.caption2)
                                .foregroundColor(.white)
                        }
                    }
                }
            }
            .padding(.horizontal)

            Spacer()

            // Floating Glass Dock
            HStack(spacing: 24) {
                dockButton(icon: "phone.fill", scheme: "tel://", color: .green)
                dockButton(icon: "safari.fill", scheme: "https://apple.com", color: .blue)
                dockButton(icon: "message.fill", scheme: "sms://", color: .green)
                dockButton(icon: "lock.fill", scheme: "", color: .gray) {
                    withAnimation { isLocked = true }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 30).stroke(.white.opacity(0.35), lineWidth: 1))
            .padding(.bottom, 12)
        }
    }

    func dockButton(icon: String, scheme: String, color: Color, action: (() -> Void)? = nil) -> some View {
        Button {
            if let action = action {
                action()
            } else if let url = URL(string: scheme) {
                openURL(url)
            }
        } label: {
            Image(systemName: icon)
                .font(.title2)
                .foregroundColor(.white)
                .frame(width: 54, height: 54)
                .background(color.opacity(0.4))
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
    }

    var controlCenterOverlay: some View {
        VStack(spacing: 20) {
            Spacer()
            VStack(spacing: 16) {
                Text("Control Center")
                    .font(.headline)
                HStack {
                    Image(systemName: "sun.max.fill")
                    Slider(value: $brightness, in: 0.4...1.0)
                }
            }
            .padding(24)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28))
            .overlay(RoundedRectangle(cornerRadius: 28).stroke(.white.opacity(0.35), lineWidth: 1))
            .padding(.horizontal)

            Button("Close") {
                withAnimation { showControlCenter = false }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: Capsule())
            Spacer()
        }
        .background(Color.black.opacity(0.6).ignoresSafeArea())
    }
}
