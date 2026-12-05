# Watch, CarPlay and Top Shelf

Gus has three companion surfaces. Each one does less than the main app, and each uses the system's own design language. The Watch mostly follows Apple's SwiftUI defaults. CarPlay draws nothing itself: everything is a CarPlay template. Top Shelf shows the person's Continue Watching row, with a static brand banner as the fallback.

## Apple Watch (GusWatch)

**What it is:** first a **remote** for the household's other Jellyfin players, then a lightweight standalone client for browsing, playing audio on the watch and offline audio. Video always plays on another device ("Play On").

### Structure
- Five full-screen pages in a **vertical page** `TabView` (`.verticalPage`), turned with the Digital Crown: **Remote**, **Resume**, **Browse**, **Downloads**, **Settings**. Each page has its own `NavigationStack` and a short title.
- Signing in uses Quick Connect, and approval can come from the paired iPhone ("Link with iPhone").

### Visual rules
- The Watch app has its own `AccentColor` with the same values as the main app: `winter-teal` in Light and `winter-dusk` in Dark. watchOS draws on black, so `winter-dusk` is the color people see (6.0:1).
- Everything else is native: `List` rows on the system platter, `.secondary` text, `ProgressView`, `ContentUnavailableView` and SF Symbols. No Materials, gradients or glass.
- Type uses Dynamic Type styles only. Row titles are `headline` (up to 2 lines), subtitles are `footnote` in `secondary-label`, and errors are `footnote` with `exclamationmark.triangle`.

### Rows and artwork
- Media rows (`WatchMediaRow`) have a `watch-poster-width` × `watch-poster-height` (36×54, 2:3) thumbnail at `radius-xs` (6), then the title and a one-line subtitle, `space-group` (8) apart with 2 points between lines.
- Artwork is requested at most 120 pixels wide (`watch-artwork-max-pixels`) to save battery and network. While loading or after a failure, the placeholder is a `.quaternary` fill with the item's symbol in `caption`.
- On Resume, a progress bar sits along the bottom of the thumbnail: a white `ProgressView` with 3 points of padding on black at 65% opacity.

### Controls
- The **Remote** page has three rows of glyph buttons, 12 points apart. Its accessibility labels are written out: "Back 15 seconds", "Play", "Next Track". The rows are:
  - Skip back 15, play/pause (`play.circle.fill` / `pause.circle.fill`, in `title2`), skip forward 15.
  - Previous track, mute, next track.
  - Volume down, volume up, stop.
- **Now Playing** (audio on the watch) has previous, play/pause (in `title`) and next, 14 points apart, above a position bar.
- Sending a command shows an inline `ProgressView("Sending Command")`. "Player Gone" (`play.slash`) appears when the remote session ends.

## CarPlay

**What it is:** audio only (albums, audiobooks and downloaded audio), built entirely from **CarPlay templates**. Gus doesn't choose fonts, colors or layout here. The car's system does.

### Structure
- When the car can show 3 or more tabs (`CPTabBarTemplate.maximumTabCount`), the root is a tab bar:
  - **Albums** (`music.note.list`)
  - **Audiobooks** (`book`)
  - **Downloads** (`arrow.down.circle`)
- Otherwise the root is one list titled "Gus" with those three rows, each with a disclosure indicator.
- Lists are `CPListTemplate`. Albums and audiobooks are rows with a disclosure indicator. Choosing a track opens the shared `CPNowPlayingTemplate`, which has a **More** button that leads to "Playback Choices" (version and audio track).
- **Resume Audio** is the first row when something can be resumed. Its detail text is the track title.

### Rules
- Respect the car's limits: page by `CPListTemplate.maximumItemCount`, and keep one slot free for paging. When the car allows fewer sections, merge them into one.
- Add **Previous Page** and **Next Page** rows at the end of long lists. Never load a whole library.
- Empty and loading states use `emptyViewTitleVariants`: "Loading Gus…", "No Albums", "No Audiobooks", "No Downloaded Audio".
- Errors are a **Try Again** row with a reason as detail text ("Jellyfin is unavailable.", "Downloads are unavailable.").
- Keep text short enough to read at a glance. No images, colors or custom glyphs beyond the SF Symbols on the tabs.

## Top Shelf (tvOS)

**What it shows:** when Gus is in the top row of the Apple TV Home Screen, a **Continue Watching** row of the signed-in person's in-progress and next-up items. Each item uses its own artwork and opens or plays it in one click. When there's nothing personal to show, the static brand banner appears instead.

> **Status:** this is the intended design, which the engineering guide also describes. The shipping extension currently always shows the static banner while per-user isolation is verified. Restoring the row is tracked in [eslutz/A-Playa-Named-Gus#108](https://github.com/eslutz/A-Playa-Named-Gus/issues/108).

### Continue Watching row
- Native `TVTopShelfSectionedContent` with **one section** titled "Continue Watching". Gus adds no chrome: the system draws the section title, focus, parallax and progress.
- Items are `TVTopShelfSectionedItem`s with the `.hdtv` shape (`aspect-hdtv`, 16:9). Each shows the item's wide artwork (a backdrop or episode still from the provider), its title, and a `playbackProgress` bar for anything partly watched.
- The content is the Home screen's Next Up list (`systemNextItems`): only items that are available and playable, in the same order, filtered by content restrictions.
- **Select** opens the item's detail page (`displayAction`, `gus://top-shelf/<publication>/item?item=<id>`). **Play/Pause** starts playback straight away (`playAction`, `…/play?item=<id>`).

### Privacy and fallback
- The row only appears when the person has personal history turned on. Turning it off, signing out, switching account or profile, or changing content restrictions clears it immediately.
- The snapshot holds **no credentials**: unauthenticated image URLs and `gus://` links scoped to one server, user and publication. Links from an old publication or another account are rejected.
- With no valid snapshot, the extension returns no content and tvOS shows the **static banner**.

### Static banner (fallback)
- `top-shelf-wide-2320.png` (2320×720, also at 2×) and `top-shelf-1920.png` (1920×720, also at 2×), in `assets/Top Shelf/`.
- The Gus mark (gradient G and Play Glass triangle) is centered on a dark `winter-deep` gradient. There's no text, so it works in every language, and its center survives tvOS's edge-to-edge crop.
- If the banner changes, keep the mark centered within the middle 1920×720 of the wide image, on `winter-deep`, with no words.

## Not covered
- Watch complications and widgets (`Sources/Widgets`), Siri handling (`SiriMediaHandler`) and the iPhone "Now Playing" remote.
- None of this was checked on a device or simulator. These pages describe the code.
