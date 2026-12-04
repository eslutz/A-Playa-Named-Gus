# CastCard

A portrait card in the Cast & Crew rail, with the person's name and role.

Source: `Sources/SharedUI/CastRail.swift`. This preview is a static web rendition.

## Anatomy
- The portrait is `cast-card-width` × `cast-card-height` (120×150, or 240×300 on tvOS), clipped to `radius-md`. Its width scales with Dynamic Type relative to `caption`.
- The name is in `subheadline-medium` and the role in `caption`, `secondary-label`.
- The rail sits under a `title2` "Cast & Crew" heading. Cards are `space-card` apart.

## Behavior
- A card with an ID opens titled related results in the current navigation stack ("Search for related titles").
- At accessibility text sizes the rail becomes a vertical list, with a half-width portrait leading each row.
