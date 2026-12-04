# AboutCard

The metadata cards in a detail page's About section: Synopsis, a poster summary and Media.

Source: `Sources/SharedUI/AboutCardsView.swift` (`DetailInfoCard`). This preview is a static web rendition.

## Anatomy
- The section heading is "About" in `title2` (bold). Each card has a `headline` title over grouped content.
- The poster summary has a `about-poster-width` × 110 poster at `radius-sm`, then the tagline, year and rating.
- The Media card uses native `LabeledContent` rows for Duration, Rating and Container.
- The cards sit side by side at 32pt (`space-columns`) once there's room for two 320pt columns. Otherwise they stack 24pt apart.

## Rules
- Genres, Studios and Cast & Crew sit above About. Recommendations sit below it.
- On tvOS each card is a focusable info section.
