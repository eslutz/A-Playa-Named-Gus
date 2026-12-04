# VisionHoverCard

A poster card in a Vision Pro window. Looking at it lights the whole card with the system hover highlight.

Source: `PosterCard` on visionOS, and `posterHoverEffect()` / `visionHoverEffect` in `Sources/Platform/PlatformModifiers.swift`. This preview approximates the window glass and the hover sheen. It is not verified visionOS rendering.

## Anatomy
- The card has 8 points of padding and a `.highlight` hover effect on a `radius-2xl` content shape (`[.interaction, .hoverEffect]`), so the highlight covers the artwork and captions together.
- The artwork's own hover shape is a continuous rounded rectangle at `radius-hover-vision` (12), matching what people see.
- Spacing uses `space-group-vision` (10) from artwork to captions and `space-card-vision` (16) between cards.
- Text sits on the window's own glass (`glassBackgroundEffect`) and uses the system's vibrant label colors.

## Rules
- Hover shapes always follow the visible shape. Never let the default oversized plate show.
- Rails turn on look-to-scroll (`lookToScroll(.horizontal)`).
