# Gus

Gus (A Playa Named Gus) is an Apple-first Jellyfin client for iPhone, iPad, Apple TV, Apple Vision Pro, Mac and Apple Watch. Its design system is short by intent: **native Apple UI first, one cool teal palette, and the artwork does the talking.**

This system was extracted from the app's source (`Resources/Assets.xcassets`, `Sources/SharedUI`, `Design/README.md`) at `codex/build67-archive-fix@addd0a7b`. The SwiftUI code is the source of truth for what ships. Where the intended design is ahead of the code, the page shows the intended design and a **Status** note links the issue tracking the gap. These pages document it for design, docs, the website and other surfaces. The component previews are **static web renditions**. They are not SwiftUI and do not show verified Liquid Glass fidelity.

## Principles

1. **Native before bespoke.** Use system controls, Materials, SF Symbols, Dynamic Type and semantic colors. A custom view needs a reason the native API can't meet. Lists, forms and controls keep their own insets.
2. **Artwork leads.** Posters, backdrops and covers are the hero. Chrome stays quiet: neutral system surfaces, with the teal accent used only for interaction.
3. **Glass floats, content sits.** Liquid Glass (`gusGlassSurface`, `gusGlassCapsule`) is only for floating controls over artwork. Content surfaces keep native Materials.
4. **One layout, every screen.** Each platform scales the same structure: iPhone, iPad, Mac, TV (couch distance, larger metrics, focus) and Vision Pro (hover, glass background). Light and Dark stay geometrically identical. The **Apple TV and Vision Pro** and **Watch, CarPlay and Top Shelf** sections have the platform rules.
5. **Accessible by default.** Dynamic Type everywhere (rails become vertical lists at accessibility sizes), VoiceOver labels that read the title first, and native loading, empty and error states.

## Color: the Winter Chill palette

Five teals, from ice to night. Every brand color in the app is one of them.

| Token | Hex | Role |
| --- | --- | --- |
| `winter-ice` | `#B8E3E9` | Light launch screen, cinema key light |
| `winter-mist` | `#93B1B5` | Icon play glyph; decorative only |
| `winter-dusk` | `#5D9198` | Dark-mode accent on every platform |
| `winter-teal` | `#4F7C82` | Light-mode accent, cinema fill light |
| `winter-deep` | `#0B2E33` | Icon ground, dark launch screen, cinema backdrop |

**Usage rules**

- **Themes (iOS and tvOS):** people can choose Gus Default, Apple Default, or Custom, which offers eight `theme-preset-*` colors or any hex. The app adjusts a custom accent until it reaches 4.5:1 (7:1 with Increase Contrast). Never assume the accent is teal at runtime.
- `accent` is the only interactive color. It's `winter-teal` in Light and `winter-dusk` in Dark, on every platform, Watch included. Ratings (`rating-star`) and switch tracks follow it. `winter-dusk` was chosen because one color passes for text on black (6.0:1), under a white switch thumb (3.5:1) and behind a black label (6.0:1). `winter-ice` fails the switch check (1.4:1), so it's never an accent.
- Text on a filled accent button uses `prominent-action-foreground`: white in Light (4.6:1), black in Dark (6.0:1). On tvOS, leave the foreground to the system focus effect.
- All other text and surfaces use native semantic colors (`label`, `secondary-label`, `system-background`, …). The hex values here are references for mockups and the web only. Never hard-code them in SwiftUI.
- `winter-mist` is under 3:1 on white. Never use it for text or control borders.
- Accent on `secondary-system-background` is 4.1:1 in Light, and `winter-dusk` on `tertiary-system-background` is 4.0:1 in Dark. Reserve it there for controls and 17pt+ semibold text. With Increase Contrast on, the app lightens the Dark text tint toward 7:1 and leaves switch tracks on `winter-dusk`.

## Typography

SF Pro through **Dynamic Type text styles only**. Don't use fixed point sizes, except the large monospaced numeral on the sleep timer. The sizes below are iOS defaults at the Large content size. Each platform and user setting scales them.

- Screen titles: `large-title` (bold). Detail titles: `title` (bold). Shelf and section headings: `title2` (bold).
- Poster titles: `subheadline-medium`. Subtitles, years, status: `caption` in `secondary-label`.
- Row titles: `body-medium`. Row subtitles: `subheadline`.
- Help and form footers: `footnote`. Badges and "See All": `caption-semibold`.
- Timers use monospaced digits (`timer`).
- The EPUB reader may use New York (`serif`). Nothing else uses it.

## Spacing and layout

`ContentSpacing` has four steps. Each platform has its own values:

| Step | iOS / iPadOS / macOS | visionOS | tvOS |
| --- | --- | --- | --- |
| caption | 4 | 4 | 4 |
| group | 8 | 10 | 12 |
| card | 12 | 16 | 20 |
| section | 24 | 24 | 40 |

Use `space-caption` between a title and its captions, `space-group` from artwork to captions, `space-card` between cards and from a heading to its rail, and `space-section` between shelves. Cap content columns at `page-max-width` (1320px, unbounded on tvOS).

## Shape

Corners are **continuous** (squircle) rounded rectangles. Poster artwork uses `radius-lg` (12). Smaller thumbnails step down: `radius-md` 10 for cast, `radius-sm` 8 for the About poster and tracks, `radius-xs` 6 for list rows. Sheets and visionOS hover shapes use `radius-2xl` (16). Floating glass is a capsule (`radius-pill`).

Artwork takes its size from the tile, never from the loaded image. Use these ratios:

- `aspect-poster`: 2:3 for movies, series and books.
- `aspect-square`: 1:1 for albums and audiobooks.
- `aspect-photo`: 4:3 for photos.
- `aspect-backdrop`: 1.55 for detail backdrops.

## Glass and depth

- Use `.glass` / `.glassProminent` button styles on iOS and macOS, `.bordered` / `.borderedProminent` on visionOS, and untinted `.bordered` on tvOS so the white focus plate stays readable.
- Group adjacent floating controls in `GusGlassControlGroup` (8pt spacing) so they share glass sampling.
- Detail backdrops extend behind navigation (`backgroundExtensionEffect`). They fade out at 62% height and carry a soft top scrim on iOS. Book and album covers stay fully visible, with a blurred 25% copy behind them. That copy is removed when Reduce Transparency is on.
- Shadows are rare. Use the hairline `shadow-tv-caption` for TV captions on artwork, and a dark bottom scrim (`artwork-scrim`) under text on carousel art.

## Iconography

**SF Symbols only**, in their default weights and hierarchical rendering. Common symbols: `play.fill`, `checkmark`, `arrow.down.circle`, `gobackward.15` / `goforward.15`, `chevron.forward`, `sparkles` (Library Intelligence), `ellipsis`, `gearshape`. Artwork placeholders use the item's symbol (`film`, `music.note`, `book`, `photo`) on a Material fill.

The **brand mark** is the app icon, built in Icon Composer from two layers on a `winter-deep` fill:

- **Connected G** (`assets/Logos/gus-g.svg`): a 24pt round-capped stroke with a gradient from `winter-ice` to `winter-teal`.
- **Play Glass** (`assets/Logos/gus-play.svg`): a `winter-mist` play triangle with refractive glass.

Don't redraw, recolor or separate the marks outside the icon. The Watch icon (`gus-watch-icon.png`) is its own flat drawing of the same mark, and watchOS crops it to a circle.

## Voice

Plain, calm and literal. Use Apple's title case for buttons and headings ("See All", "Try Again", "Clear Search History"). Explain what happened and what the person can do, with no exclamation marks or jokes in errors. Examples: "Something Went Wrong", "Nothing Here Yet", "Unavailable on this server". All user-visible text lives in `Localizable.xcstrings`.

## Not synced

- **Fonts:** SF Pro, SF Mono and New York are Apple system fonts. Their files are not redistributed. Web stacks fall back to `system-ui`.
- **Native semantic colors** are included as reference values. They change with appearance, contrast and vibrancy in the app.
- **Components:** SwiftUI can't be bundled for the web. Every preview is a hand-written static rendition, and each README names its Swift source.
- **Not included:** the Sketch libraries in `Design/`, Watch complications and widgets, and Siri. tvOS focus, visionOS hover, Watch, CarPlay and Top Shelf are documented in their own sections, but only as static previews.
- **Third-party marks** (TMDB logo) and library cover photos were left out on purpose.
