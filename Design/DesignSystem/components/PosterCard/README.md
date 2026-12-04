# PosterCard

Artwork tile with a title and an optional subtitle underneath. This is the unit every shelf, grid and search result is built from.

Source: `Sources/SharedUI/PosterCard.swift` (with `ArtworkTile.swift`). This preview is a static web rendition.

## When to use
- Use it for any browsable media item in a rail or grid. Use `LibraryRow` when the library is in list mode.

## Anatomy
- **Artwork:** an `ArtworkTile` clipped to `radius-lg` (12, continuous). The tile sets the size and the image never does, so loading, loaded and failed states share the same geometry. The ratio comes from the item: `aspect-poster` 2:3 for video and books, `aspect-square` for music and audiobooks, `aspect-photo` 4:3 for photos.
- **Placeholder:** a Material fill with the item's SF Symbol (`film`, `music.note`, `book`, `photo`).
- **Captions:** the title in `subheadline-medium`, one line. The subtitle is in `caption`, `secondary-label`. Episodes show the series title with `S2 · E4`, collections say "Collection", and everything else shows the year or author. A watched item adds a completion line.
- `space-group` separates the artwork from the captions, and `space-caption` separates the caption lines.

## Platform behavior
- iOS/macOS: a pointer hover effect on the artwork.
- visionOS: 8pt padding, with a `.highlight` hover on a `radius-2xl` content shape around the whole card.
- tvOS: a focus lift, a status badge on the artwork, and TV caption styling.

## Accessibility
- The card is one element. Its label is the media identity ("Severance, Season 2 Episode 4") and its value is the watched or progress state.
