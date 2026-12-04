# TVDetailHero

The Apple TV detail header: a backdrop at nearly full screen with the title, actions and synopsis anchored at the bottom left.

Source: `Sources/Platform/TV/TVDetailHero.swift`. This preview is a static rendition at 1920×940. The gradient stands in for real artwork, and the focused Play button shows the native white focus plate.

## Anatomy
- The backdrop fills the hero, at least `tv-hero-min-height`. Its mask is solid to 24% height, then 30% at 48%, 8% at 70%, and clear at the bottom, so the title sits on the canvas, not on the artwork.
- An episode shows its series name in `title3` medium, `secondary-label`. The title is in `large-title` bold, at most 2 lines, capped at `tv-hero-title-max-width`.
- There are two focus sections, `gap-hero-tv` apart: the actions (`tv-action-column-width`, native untinted `.bordered`) and the synopsis with its metadata row.
- Padding is `inset-detail-tv` (80) on the sides and 64 on top.

## Rules
- Play is focused first. When a sheet opened from an action closes, focus returns to that action.
- The navigation bar is hidden on the hero (`gusTVDetailTitle`).
