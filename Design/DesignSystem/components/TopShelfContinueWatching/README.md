# TopShelfContinueWatching

The Apple TV Top Shelf row that shows the signed-in person's Continue Watching items, each one click from playing.

Source: the target design in `Documentation/engineering-guide.md`, with the data contract in `Sources/Models/TopShelfSnapshot.swift` and the extension in `Sources/TopShelf/TopShelfContentProvider.swift`. **Status:** the shipping extension shows the static banner until eslutz/A-Playa-Named-Gus#108 lands. This preview is a static rendition of the system's sectioned Top Shelf style. The gradients stand in for real artwork.

## Anatomy
- `TVTopShelfSectionedContent` with one section titled **Continue Watching** (localized). The system draws the title, spacing, focus lift and parallax.
- Each item is a `TVTopShelfSectionedItem` with the `.hdtv` shape (`aspect-hdtv`): the item's wide backdrop or episode still, its title, and a `playbackProgress` bar when partly watched. A next episode with no progress shows no bar.
- Items follow the Home screen's Next Up order and filtering: available, playable, and within content restrictions.

## Actions
- **Select** → `displayAction`: opens the item's detail page.
- **Play/Pause** → `playAction`: starts playback immediately.
- Both are `gus://top-shelf/<publication>/item|play?item=<id>` links. The app rejects them if the publication is old or belongs to another account.

## Rules
- Personal only with consent: show the row only when personal history is on, and clear it on sign-out, an account or profile switch, or a restriction change.
- No credentials in the snapshot, and no Gus-drawn text, badges or colors on the artwork.
- With no valid snapshot, return no content so tvOS shows the `TopShelfImage` banner.
