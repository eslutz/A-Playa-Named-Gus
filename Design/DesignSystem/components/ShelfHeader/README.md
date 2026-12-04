# ShelfHeader

A shelf title with an optional See All link to the full list.

Source: the shelf views in `Features/Home`, and `ShelfSeeAllLink` in `Sources/SharedUI/PosterCard.swift`. This preview is a static web rendition.

## Anatomy
- The title is in `title2` (bold) with the header trait.
- **See All** is a `NavigationLink` in `accent` with a `chevron.forward` symbol in `caption-semibold`. VoiceOver reads it as "See All Continue Watching".
- `space-card` sits below the header, before the rail. `space-section` separates shelves.

## Rules
- Leave out See All when the shelf already shows everything.
- Never truncate the title. At accessibility sizes the link wraps below the title.
