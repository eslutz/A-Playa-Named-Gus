# TopShelfImage

The static Apple TV Top Shelf banner. It's the fallback when there's no personal Continue Watching row to show (see `TopShelfContinueWatching`).

Source: `Resources/Assets.xcassets/AppIcon.brandassets` (Top Shelf Image and Top Shelf Image Wide) and `Sources/TopShelf/TopShelfContentProvider.swift`. The preview shows the real wide image.

## Anatomy
- The Gus mark (the G with gradient stroke and the Play Glass triangle) centered on a `winter-deep` gradient that darkens to the right. There's no text.
- Two sizes: `top-shelf-wide-width` × `top-shelf-height` (2320×720) and `top-shelf-width` × `top-shelf-height` (1920×720), each also at 2×. Both are in the Top Shelf asset group.

## Rules
- Keep the mark inside the middle 1920 of the wide image so it survives tvOS cropping.
- No words, so one image works in every language.
- Show it only as the fallback: when the person is signed out, has personal history turned off, or has nothing in progress. (Until eslutz/A-Playa-Named-Gus#108 lands, the shipping app shows it all the time.)
