# LibraryRow

A single row in a library's list mode. It leads to the same destination as the poster grid.

Source: `Sources/SharedUI/MediaLibraryRow.swift`. This preview is a static web rendition.

## Anatomy
- A 44×66 thumbnail at `radius-xs`.
- The title is in `body-medium`. The subtitle (author, year or artist) is in `subheadline`, `secondary-label`. An optional status line is in `caption`.
- Thumbnail and text are `space-card` apart, with 8pt vertical padding. Native list separators divide the rows.

## Accessibility
- The row is one element. Its label is the title and media identity, and its value is the progress and status.
