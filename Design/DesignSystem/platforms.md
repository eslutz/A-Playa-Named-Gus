# Apple TV and Vision Pro

Both platforms keep the same information architecture, the same text styles and the Winter Chill palette as iPhone, iPad and Mac. What changes is distance and input. **Apple TV** is read from the couch and driven by focus. **Vision Pro** floats in a room and is driven by eyes and hands. All of this behavior sits behind `Sources/Platform/` (`gusTV…` modifiers, `posterHoverEffect`, `lookToScroll`). Feature views stay ordinary SwiftUI.

## Apple TV (tvOS)

### Canvas and color
- Browsing and detail screens sit on an **opaque canvas** (`gusTVCanvas`): pure white in Light and pure black in Dark (`system-background`). There's no Material and no translucency behind content.
- Buttons use native `.bordered` with **no tint** (`gusTVNativeControls`). The system focus effect turns a focused button into a white plate, and a fixed accent foreground would disappear on it. Don't set `.tint`, a foreground or `prominent-action-foreground` on tvOS.
- The Gus theme still applies to tinted elements. People can pick **Gus Default**, **Apple Default**, or **Custom** with one of eight `theme-preset-*` colors or any six-digit hex (see `AccentThemeEditor`).

### Focus
- **Everything the remote must reach is focusable.** Poster and cast cards use `.buttonStyle(.card)` (`posterNavigationStyle`), so the focus engine scales and lifts them with parallax. Read-only info cards get `gusTVFocusableInfo` (a `.highlight` hover plus `focusable()`) so the remote can scroll to them.
- Related controls are grouped with `focusSection()` (`tvFocusSection`, `gusTVRailViewport`). Each rail, the action column and the synopsis column is its own section, so swiping moves between groups predictably.
- Rails turn off scroll clipping and add `inset-rail-tv` vertical padding, so focused cards can grow without being cut off.
- Focus is restored when you come back. The detail screen remembers which action opened a sheet, and `gusTVFocusScope` gives each navigation stack and presentation its own default focus.

### Layout
- Pages are inset `inset-page-tv` (64) horizontally and 32 vertically. Detail pages use `inset-detail-tv` (80). Content isn't capped by `page-max-width`.
- Spacing uses the TV steps: `space-group-tv` 12, `space-card-tv` 20, `space-section-tv` 40.
- Cards are larger: `tv-cast-card-width` 240×300, `tv-about-card-width` 480×360, with a 120×180 About poster.
- Poster titles reserve **two lines** (`lineLimit(2, reservesSpace: true)`) so the rows stay aligned. Captions are inset `inset-caption-tv` inside the card.
- Section titles use `large-title` (bold) with 32 points below (`gusTVContentHeading`).

### Detail hero
`TVDetailHero` is its own layout, not a scaled-up phone hero:
- The backdrop fills at least `tv-hero-min-height` (940). A mask fades it from solid at 24% height to 30% at 48%, 8% at 70%, and clear at the bottom.
- The title block sits at the bottom left: the series name in `title3` medium, `secondary-label`, then the title in `large-title` bold, at most 2 lines and `tv-hero-title-max-width` wide.
- Below it are two focus sections side by side, `gap-hero-tv` (56) apart: the actions column (`tv-action-column-width`) and the synopsis with its metadata row.

### Toolbars and input
- Toolbar buttons are icon-only (`gusTVToolbarIcon`), and the full spoken name is set on the button.
- There are no keyboard shortcuts (`gusKeyboardShortcut` does nothing on tvOS). Search is the system Search tab.

## Vision Pro (visionOS)

### Windows and glass
- Windows use the platform's **own glass**. Floating surfaces use `glassBackgroundEffect`, not the iOS `glassEffect` (`gusGlassSurface`).
- Buttons over artwork use `.borderedProminent` for the main action and `.bordered` for secondary ones. `GusGlassControlGroup` has no effect on visionOS because the window already provides the glass.
- Navigation is the **native vertical tab bar** (`.sidebarAdaptable`), with a dedicated Search tab. Recent Searches sit centered in a narrow list, with Clear Search History below.

### Hover (eyes and hands)
- Poster cards get 8 points of padding and a `.highlight` hover effect on a `radius-2xl` (16) content shape that covers the whole card. The artwork's own hover shape matches its 12-point corner (`radius-hover-vision`), not the oversized default plate.
- Form and list rows set `buttonBorderShape(.roundedRectangle)` with their visible radius (`visionHoverEffect`), so the highlight traces what people see.
- Horizontal rails and long pages turn on **look-to-scroll** (`lookToScroll`): looking toward a rail's edge scrolls it.

### Layout
- Pages are inset `inset-page-vision` (36). Spacing uses `space-group-vision` 10, `space-card-vision` 16, and `space-section` 24.
- Detail actions are unconstrained in width, and the native player opens while the item is still loading.

### Gus Cinema (immersive)
`GusCinema` is a RealityKit room. It's an inward-facing sphere 12 meters in radius with a soft vertical gradient from `cinema-backdrop-night` to `cinema-backdrop-mid`, lit by two point lights: a `cinema-key-light` (`winter-ice`) at 1200 overhead in front, and a `cinema-fill-light` (`winter-teal`) at 600 front left. Playback controls are a SwiftUI attachment, and Escape closes the room and returns to the window. The room is the Winter Chill palette as an environment, so any change to those four colors also changes it.

## Not covered here
- Whether real Liquid Glass and focus visuals match isn't verified. The component previews are static web renditions.
- watchOS (`GusWatch`), Top Shelf, CarPlay and the TV audio player surface aren't documented yet.
