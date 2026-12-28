import Glibc

public enum ColorScheme: Hashable, Sendable, CaseIterable { case light, dark }

/// Whether the screen is light or dark, and who decides. Every app links this file. DarkMode.swift has the modifiers.
@_spi(Resources) public enum Appearance {
    /// The phone's own setting: `--dark`, or the check step `appearance`.
    @MainActor static var device: ColorScheme = getenv("VPHONE_DARK") == nil ? .light : .dark
    /// What UIKit code set on the window.
    @MainActor static var window: ColorScheme?
    /// What the views ask for with `preferredColorScheme`.
    @MainActor static var preferred: ColorScheme?

    /// What the screen shows now. UIKit's colors read it from anywhere.
    public nonisolated(unsafe) private(set) static var isDark = false

    /// The app-wide accent color that Xcode's build settings name. resources.py writes it beside the executable.
    static let accent: String? = {
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard readlink("/proc/self/exe", &path, path.count - 1) > 0, let slash = strrchr(&path, 47) else { return nil }
        slash[1] = 0
        guard let file = fopen(String(cString: path) + "vphone-accent", "r") else { return nil }
        defer { fclose(file) }
        var text = [CChar](repeating: 0, count: 64)
        return fgets(&text, Int32(text.count), file).map { String(cString: $0) }
    }()

    @MainActor static var scheme: ColorScheme { preferred ?? window ?? device }

    @MainActor static func apply(to tree: ViewTree) {
        isDark = scheme == .dark
        tree.use(scheme)
    }

    @MainActor static func set(_ name: String, on tree: ViewTree) -> String? {
        guard name == "light" || name == "dark" else { return "appearance takes light or dark, not \(name.debugDescription)" }
        device = name == "dark" ? .dark : .light
        apply(to: tree)
        return nil
    }

    @MainActor public static func overrideWindow(dark: Bool?) {
        window = dark.map { $0 ? .dark : .light }
        Host.appearanceChanged()
    }
}
