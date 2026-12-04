# WatchMediaRow

A Watch list row with a small poster, a title and one subtitle line. On the Resume page a progress bar sits on the thumbnail.

Source: `WatchMediaRow` in `Sources/Watch/WatchBrowseView.swift`, `Sources/Watch/WatchPoster.swift` and `Sources/Watch/WatchResumeView.swift`. This preview is a static web rendition of a watchOS `List` on a black screen.

## Anatomy
- The thumbnail is `watch-poster-width` × `watch-poster-height` (36×54) at `radius-xs`, and the row sets its size, never the image. Artwork is requested at most `watch-artwork-max-pixels` wide. The placeholder is a `.quaternary` fill with the item's symbol in `caption`.
- The title is `headline`, up to 2 lines. The subtitle is `footnote`, `secondary-label`, one line: the series name for an episode, otherwise the author or year. Thumbnail and text are 8 points apart, with 2 points between lines.
- On Resume, a white `ProgressView` sits along the bottom of the thumbnail on `watch-progress-plate`, with 3 points of padding. Rows there show the title only.

## Behavior
- On Browse, a tap opens the item. On Resume, a tap asks which device to play on, because the watch never plays video itself.
- The row is one accessibility element: the media identity as its label and the progress as its value.
- Empty Resume: "Nothing In Progress" with the `clock` symbol.
