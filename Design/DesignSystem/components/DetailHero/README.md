# DetailHero

The top of an item detail page: full-bleed backdrop, title block, primary actions and synopsis.

Source: `Sources/SharedUI/CinematicDetailHero.swift` (`DetailBackdropHeader`, `DetailCoverHeader`) and `Platform/TV/TVDetailHero.swift`. This preview is a static web rendition. The gradient stands in for real artwork.

## Variants
- **Backdrop** (movies, series, episodes): the artwork is framed at `aspect-backdrop`, up to 440pt or 55% of the viewport. It extends behind navigation, fades out at 62% height, and the summary overlaps it by 32pt. On iOS a soft surface-colored scrim sits under the navigation bar.
- **Cover** (books, albums, items that only have a poster): the whole cover stays visible, at most `cover-max-width`. The summary sits beside it once the width reaches 640pt. A blurred 25% copy of the cover fills the background, and it's dropped under Reduce Transparency.

## Anatomy
- The title is in `large-title` or `title` (bold) with the header trait. Then a metadata row (`callout`, `secondary-label`), the actions, and the synopsis.
- Actions are a prominent Play or Resume plus a secondary Up Next toggle (see `GlassButton`), on a shared leading edge.
- The content column is capped at `page-max-width`.
