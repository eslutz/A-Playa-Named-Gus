# Apple TV presentation and service boundaries

Apple TV follows Gus's shared navigation state, feature stores, profile client, media-provider operations and playback coordinator. TV presentation and focus adaptations live in `Sources/Platform/TV`; they retain native SwiftUI navigation, keyboards and AVKit transport.

Video details show the backdrop or episode still full-bleed behind a scrim, with the server's logo artwork as the title when it has one, format badges beside the metadata, the synopsis, and Play followed by round secondary actions in one row. Books, audiobooks, albums, playlists and collections show the full cover. Episodes and tracks follow the header. Eligible video playlists put Next Up, Restart and Shuffle beneath Play. The menu contains editing actions. Ordinary details retain the selected section's stack and focus history. Multi-field authentication and editing tasks occupy the TV viewport; selection sheets remain native. Closing prepared audio returns to Now Playing without stopping it; Stop remains explicit. Photos reserve title/count space outside the image.

Top Shelf shows up to eight Continue Watching items with progress, Play and More Info, published by the app through the credential-free App Group snapshot only while personal history is on and the content restriction matches; otherwise it shows static Home, Search and Settings items. Two-profile isolation needs a physical Apple TV check before release. Browse pages draw on a black canvas in Dark and a soft grey one in Light, since full white glares on a television. Live TV channel rows mark the current program as Live. Theme and appearance are independent, device-local preferences. Gus Default, Apple Default and Custom use the existing storage format. Custom accents offer named presets and optional six-digit sRGB hex entry. Save commits an accent draft; Cancel discards it. Standard tvOS 26 controls retain readable untinted native styling; stored accent choices remain available to explicit Gus surfaces and previews. iPhone/iPad retain their system color picker and existing presentation.

## Isolated validation

Reuse an available, generically named Apple TV simulator on the required tvOS runtime. Select it by UDID and follow the [simulator reuse policy](local-validation.md#reuse-existing-simulators). Isolate test data in the fixture. Its script supports `GUS_DEMO_CONTAINER`, `GUS_DEMO_PORT` and `GUS_DEMO_MEDIA_DIR` so a separate container and configuration/cache volumes can serve the existing sample media read-only. Defaults retain the standard developer fixture.

Start the synthetic Seerr API with `python3 Tests/Fixtures/Servers/discover-fixture-server.py --port 5059` for the TV setup/request test. It accepts only the documented fixture account, binds to loopback and keeps mutations in memory.

Pass `TEST_RUNNER_GUS_DEMO_URL=http://127.0.0.1:<port>` to authenticated Xcode tests. The runner forwards this to the app's DEBUG-only `GUS_DEMO_URL` override. The app permits loopback HTTP URLs only; release authentication is unchanged. Wait for observable loading/focus states and use `XCUIRemote`, including containing Cells or anonymous native focus wrappers. After modal dismissal, wait for native focus to return before asserting its destination. Coordinate tapping is not a TV acceptance path.

Keep screenshots, result bundles and comparison manifests outside Git. Preserve original app/Sketch images when adding implementation captures to the private TV report. Capture coverage, action acceptance and physical-device acceptance are recorded separately.

## Capability limits

No new backend or runtime dependency is required. Respect existing provider permissions, restriction gates and mutation reconciliation. Requests with uncertain outcomes require readback before retry. Populated Live TV requires tuner/guide/channel data, subtitle switching requires subtitle-bearing media, and output routing/Top Shelf require suitable system or physical-device conditions. tvOS continues to exclude downloads and an EPUB reader; unsupported list/album toggles and nonexistent member-removal confirmations are not implied by presentation consistency.

Season episode selection remains on the series detail through a row of season chips; a direct season item uses the generic detail surface. Inventory source mappings do not establish every action or proposal as accepted. VoiceOver, increased contrast and Reduce Motion still need assistive runtime review.

The deployment floor remains tvOS 26.0. Simulator results do not establish physical television rendering, Siri Remote acceptance, exact minimum-OS behavior or signed distribution readiness.

Account appears in the native sidebar header on tvOS 27. On tvOS 26, the existing Settings form retains profile and saved-account switching controls without inserting a focusable row above the tabs. TV browsing and catalog headers use native focus sections so their trailing actions remain reachable from the content.

## Native TV interaction

Preserve native Back, sidebar headers, focus and AVKit transport. Use accessible
system toolbar symbols; keep descriptive labels for editor actions and content
menus. Keep headings clear of system sidebar controls and pair key actions with
the related focus section.
Home opens with a header that follows the focused card (title or logo, metadata, two lines of synopsis) over that item's backdrop; before any card takes focus it shows the first Next Up item or the newest addition. Poster, landscape, cast and category lockups use the borderless button style: the
artwork alone takes the system highlight and the caption sits below it without a
platter, stepping down while the artwork is focused. Rails and grids follow the
HIG's TV grid (seven 217 pt posters or four 410 pt landscape cards per rail; six
poster or four landscape columns in grids; 40 pt gaps) inside an 80 pt side
margin, and landscape art fills its card. A shelf's See All link sits right after
its title, above the first card.
Library pages put titled Sort, Filter and Collections capsules in one focus row
under the title; each shows its current choice and opens the same native menu.
Search keeps the native keyboard and groups results by kind into rails (Genres,
Movies, Series, Episodes, Music, Books, Collections, Other) in the store's order;
Continue Searching still loads more. Recent searches are a row of capsules with
Remove from History in their menu and Clear Search History at the end. Settings
is a split view like the system app: focusing a category on the left shows its
settings on the right.
Discover uses a dedicated search destination and direct Seerr request/settings
destinations. Verify guide/confirmation content against the
[Seerr design contract](Seerr-design.md).
