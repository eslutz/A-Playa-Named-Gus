# TVFocusCard

A poster card as it behaves on Apple TV. The focused card is lifted by the native `.card` button style, and the captions sit inset below it.

Source: `PosterCard` with `posterNavigationStyle()`, `gusTVPosterTitle()` and `gusTVCardCaption()` in `Sources/Platform/TV/TVPresentation.swift`. This preview approximates the system focus scale and shadow. It doesn't show the real parallax or specular highlight.

## Anatomy
- The artwork has the same ratio and `radius-lg` corner as on iPhone. Gus adds no bezel, and the focus engine scales the card, adds the shadow and tilts it with parallax.
- Captions are inset `inset-caption-tv` (16). The title always **reserves two lines** so a rail's captions line up. The subtitle is in `caption`, `secondary-label`.
- Cards are `space-card-tv` (20) apart. The rail adds `inset-rail-tv` vertical padding and turns off clipping so the focused card isn't cut off.

## Rules
- Make every card reachable. Read-only cards use `gusTVFocusableInfo`.
- Each rail is a `focusSection()`, so swiping down goes to the next rail, not to the nearest card.
- Never draw your own focus ring or tint.
