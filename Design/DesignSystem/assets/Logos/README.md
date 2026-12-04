# Logos

The two layers of the Gus app icon, copied verbatim from `Resources/AppIcon.icon/Assets`, plus the welcome-screen icon render.

- `gus-g.svg`: **Connected G**. A 24pt round-capped stroke with a gradient from `winter-ice` (#B8E3E9) to `winter-teal` (#4F7C82). In the icon it has 30% translucency and a neutral shadow at 0.25.
- `gus-play.svg`: **Play Glass**. A `winter-mist` (#93B1B5) play triangle with refractive glass (strength 0.12) and 20% translucency.
- `gus-welcome-icon.png`: the rendered icon shown on the Connect and Welcome screens (430×482).
- `gus-watch-icon.png`: the Apple Watch app icon (1024×1024), a flat drawing of the same mark: an open G gradient stroke, a `winter-ice` bar and a solid `winter-mist` triangle on `winter-deep`. watchOS crops it to a circle, so the rounded corners in the file never show.

The icon composites both layers over a `winter-deep` (#0B2E33) automatic-gradient fill. Watch uses the circle shape and every other platform uses the square. The layers are transparent and light-colored, so show them on `winter-deep` or another dark ground. Don't recolor, separate or redraw them.
