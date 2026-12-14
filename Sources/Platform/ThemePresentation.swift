import SwiftUI

private struct GusThemeFillKey: EnvironmentKey {
    static let defaultValue = Color.accentColor
}

private struct GusThemeForegroundKey: EnvironmentKey {
    static let defaultValue = Color.gusProminentActionForeground
}

#if os(iOS)
    private struct GusSwitchTrackKey: EnvironmentKey {
        static let defaultValue: Color? = nil
    }
#endif

extension EnvironmentValues {
    #if os(iOS)
        fileprivate var gusSwitchTrack: Color? {
            get { self[GusSwitchTrackKey.self] }
            set { self[GusSwitchTrackKey.self] = newValue }
        }
    #endif

    var gusThemeFill: Color {
        get { self[GusThemeFillKey.self] }
        set { self[GusThemeFillKey.self] = newValue }
    }

    var gusThemeForeground: Color {
        get { self[GusThemeForegroundKey.self] }
        set { self[GusThemeForegroundKey.self] = newValue }
    }
}

extension View {
    @ViewBuilder func gusSwitchTint() -> some View {
        #if os(iOS)
            modifier(GusSwitchTint())
        #else
            self
        #endif
    }

    func gusTheme() -> some View {
        modifier(GusThemeModifier())
    }
}

/// Keep indeterminate progress in system colors even when the app has a custom accent.
private struct SystemSpinnerStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        if configuration.fractionCompleted == nil {
            ProgressView(configuration)
                .progressViewStyle(.circular)
                .tint(nil)
                .accentColor(nil)
        } else {
            ProgressView(configuration).progressViewStyle(.automatic)
        }
    }
}

private struct GusThemeModifier: ViewModifier {
    #if os(iOS) || os(tvOS)
        @AppStorage(ThemePreference.defaultsKey) private var mode = ThemePreference.gus.rawValue
        @AppStorage(ThemePreference.customAccentKey) private var custom = ThemeAccent.gus.hex
        @Environment(\.self) private var environment
    #endif

    func body(content: Content) -> some View {
        #if os(iOS) || os(tvOS)
            let preference = ThemePreference(rawValue: mode) ?? .gus
            let accent = preference == .custom ? ThemeAccent(hex: custom) ?? .gus : .gus
            let apple = preference == .apple
            let dark = environment.colorScheme == .dark
            let increasedContrast = environment.colorSchemeContrast == .increased
            // Gus Default follows the design system in Dark: one winter-dusk fill, tint and switch
            // track with a black label. Only Increase Contrast lightens its text tint.
            let gusDark = preference == .gus && dark
            let base = gusDark ? ThemeAccent.gusDark : accent
            let fill: Color = apple ? .blue : base.color
            let readable = gusDark && !increasedContrast ? base : base.readable(onDark: dark, increasedContrast: increasedContrast)
            let tint: Color = apple ? .blue : readable.color
            let foreground: Color = apple ? ThemeAccent.appleActionForeground(for: fill.resolve(in: environment)) : (base.usesBlackForeground ? .black : .white)
            #if os(tvOS)
                // TabView owns its native row styles; only remove the inherited theme tint here.
                let content = content.tint(nil)
            #endif
            #if os(iOS)
                let content = content.environment(\.gusSwitchTrack, apple ? .green : base.switchTrack(onDark: dark).color)
            #endif
            content.tint(tint)
                .progressViewStyle(SystemSpinnerStyle())
                .accentColor(tint)
                .environment(\.gusThemeFill, fill)
                .environment(\.gusThemeForeground, foreground)
        #else
            content
        #endif
    }
}

#if os(iOS) || os(tvOS)
    extension ThemeAccent {
        /// Keep the standard white label wherever Apple's resolved blue supports it.
        static func appleActionForeground(for fill: Color.Resolved) -> Color {
            1.05 / (ThemeAccent(resolved: fill).luminance + 0.05) >= 4.5 ? .white : .black
        }

        init(resolved: Color.Resolved) {
            self.init(red: Double(resolved.red), green: Double(resolved.green), blue: Double(resolved.blue))
        }

        var color: Color {
            Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
        }
    }

    #if os(iOS)
        private struct GusSwitchTint: ViewModifier {
            @Environment(\.gusSwitchTrack) private var track

            func body(content: Content) -> some View {
                // Native sheets preserve environment values. Apply both SwiftUI's
                // tint and the presentation's accent at the individual switch.
                content.tint(track).accentColor(track)
            }
        }

        struct ThemeSettingsControls: View {
            @Environment(\.self) private var environment
            @AppStorage(ThemePreference.defaultsKey) private var mode = ThemePreference.gus.rawValue
            @AppStorage(ThemePreference.customAccentKey) private var custom = ThemeAccent.gus.hex

            var body: some View {
                Picker("Theme", selection: Binding(get: {
                    (ThemePreference(rawValue: mode) ?? .gus).rawValue
                }, set: { mode = $0 })) {
                    ForEach(ThemePreference.allCases) { theme in Text(theme.title).tag(theme.rawValue) }
                }
                .accessibilityIdentifier("Settings.theme")
                if mode == ThemePreference.custom.rawValue {
                    ColorPicker("Accent Color", selection: Binding(get: {
                        (ThemeAccent(hex: custom) ?? .gus).color
                    }, set: { color in
                        custom = ThemeAccent(resolved: color.resolve(in: environment)).hex
                    }), supportsOpacity: false)
                        .accessibilityIdentifier("Settings.accentColor")
                }
            }
        }
    #endif
#endif
