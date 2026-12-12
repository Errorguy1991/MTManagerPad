import SwiftUI

enum AppThemeMode: String, CaseIterable, Identifiable {
    case system = "System"
    case dark = "Dark"
    case light = "Light"
    var id: String { rawValue }
}

@main
struct MTManagerPadApp: App {
    @AppStorage("mt_theme_mode") private var themeModeRaw: String = AppThemeMode.dark.rawValue

    private var colorSchemeOverride: ColorScheme? {
        switch AppThemeMode(rawValue: themeModeRaw) ?? .dark {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(colorSchemeOverride)
        }
    }
}
