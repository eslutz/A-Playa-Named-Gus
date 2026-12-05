# AccentThemeEditor

Picks the app's accent: eight presets or any six-digit hex color, with a live preview. It appears when Theme is set to Custom.

Source: `Sources/Platform/TV/TVThemeSettings.swift` (Apple TV), `Sources/Platform/ThemePresentation.swift` and `Sources/Models/ThemeAccentPreset.swift`. This preview is a static, scaled-down rendition of the TV editor.

## Anatomy
- The Theme picker offers **Gus Default**, **Apple Default** and **Custom**. Custom adds an **Accent Color** row whose value is the hex code.
- The editor shows a `large-title` heading and a hint, then a 4-column grid of bordered preset buttons (`gap-accent-grid-tv`, at least 64 tall). Each has a 32-point color dot, the name, and a checkmark on the selected one.
- **Hex Color** is a text field. It accepts `#`, spaces and lowercase, but saves six uppercase digits. Invalid input shows "Enter six hexadecimal digits, such as 4F7C82."
- **Accent Preview** is a `radius-2xl` swatch. Its label turns black or white, whichever has more contrast.

## Behavior
- Presets: `theme-preset-gus` (Gus Teal, the default), then blue, purple, pink, red, orange, yellow and green.
- **Gus Default** uses `accent` as is: `winter-teal` in Light and `winter-dusk` in Dark, with `prominent-action-foreground` on fills and `accent` as the switch track. Only Increase Contrast lightens or darkens its text tint.
- A Custom hue is adjusted for readability. Tint is lightened or darkened in 5% steps until it reaches 4.5:1 on the canvas (7:1 with Increase Contrast). On iOS the switch track is clamped separately so the white thumb stays visible.
- Cancel and Save are in the toolbar. Save is disabled until the hex is valid.
