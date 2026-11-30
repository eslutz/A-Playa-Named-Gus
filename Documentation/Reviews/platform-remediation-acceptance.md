# Platform remediation acceptance

Record the candidate commit, signed build, OS, device, and fixture for each
scenario. Use synthetic media and separate test profiles with distinct titles
so account leaks are obvious. Keep captures and results outside Git. Mark a
scenario as passed only on the platform and surface where it was observed.
For Guide layout, start the local fixture with
`python3 Scripts/book-details-fixture.py --live-tv`. Verify **Fixture Crossing**
and **Fixture Five Minute** can both be opened from the schedule list, then
return to the timeline and check the same day and pinned channel names.

Follow the [local validation guide](../local-validation.md#manual-and-release-handoffs)
and [signing capability guide](../AppStore/signing-capabilities.md) for the
candidate and its extensions.

## I03 · iPhone Duo continuity

Use a physical iPhone Duo with an eligible OS and an account with Live TV,
a downloaded EPUB or PDF, and playable audio. Check each transition in both
directions between compact and expanded layouts. Other iPhones and simulators
can check responsive layouts and state restoration.

| Journey | Acceptance |
| --- | --- |
| Live TV Guide | Select a channel and airing, scroll to a different time, then change the layout. The compact list and wide timeline retain the same channel and time context. Move Back and return to the Guide. Verify the saved selection and reading position in the schedule. |
| Item detail | Open a movie or book from a scrolled shelf and change the layout while detail is visible. Confirm the same item, usable actions, and correct Back destination. Repeat with a long title and accessibility text. |
| Reader | Start at a known chapter or PDF page, hide controls, and change the layout with the reader open. Check the current chapter or page, controls, and footer. Close and reopen the book and verify the persisted position. |
| Audio | Start a track in the mini player, open Now Playing, and change the layout during playback. Check queue position, elapsed time, transport controls, and return to browsing. Repeat while paused and with audio playing in the background. |

## S02 · System privacy and account lifecycle

Use a signed build with the applicable App Groups and extensions. Use physical
iPhone or iPad for lock-screen widgets and Live Activities, two supported
physical devices for Remote Now Playing on iOS/iPadOS 27 or later, and physical
Apple TV for Top Shelf. Check Siri suggestions and Spotlight where available.
Run the paired Watch scenarios on a physical Apple Watch and iPhone when
checking companion personalization.

1. Sign in to test profile A with personal history and lock-screen titles
   disabled. Start media and a download. Verify what appears in system search,
   suggestions, the Next Up widget, the Lock Screen, Remote Now Playing, and
   Top Shelf as applicable. Verify that explicit Gus shortcuts remain usable.
2. Enable each permission independently. Verify expected surfaces republish
   for profile A and lock-screen titles stay concealed until allowed. Lock the
   device before opening widgets or Live Activities.
3. Disable personal history during playback or a download. Observe removal
   or redaction on each publishing surface and test an earlier widget or
   Top Shelf link after withdrawal. Record system refresh time separately from
   the app's acknowledgement.
4. Keep A's media in flight while switching to profile B. Verify that B's
   defaults and system surfaces are independent, that old links cannot open
   A's media, and that delayed updates from A cannot republish its titles.
   Repeat for sign-out and profile removal. Reopen A to check that only
   retained profile preferences return.
5. While an admitted title is visible on a system surface, tighten content
   restrictions and verify it clears. Recheck the surface after a cold launch
   and after policy restoration.

Source checks can exercise publication rules and account fences. Record
Lock Screen, system index, cross-device, and extension behavior on the
corresponding signed hardware.

## T04 · Apple TV Guide and channel buttons

Use a physical Apple TV, a compatible remote with Guide and channel/page keys,
and a Live TV account with enough channels to fill several Guide viewports.
Include an ineligible channel between two playable channels.

To qualify SwiftUI Guide paging, pass `--gus-swiftui-guide-paging` as an
application launch argument in a Debug build and repeat steps 1–4. Also compare
both Guide layouts with the default input path. Keep the existing release path
until the physical remote passes on the supported OS versions.

1. Press Guide from browsing and from playback. Confirm the Guide opens in
   the active account and retains the stored list or timeline choice.
2. Press Page Down and Page Up in both Guide layouts. Verify one viewport of
   vertical movement, preserved timeline time, and usable focus when browsing
   resumes. Check the start and end, an open airing detail, and right-to-left
   layout. Ordinary remote arrows still move focus among items.
3. Start an eligible live channel. Verify channel up and down reach the next
   eligible channel in the account's lineup and leave an endpoint unchanged.
   Check rapid presses, an unavailable tuner, and a profile change during the
   lookup. Open a recording and on-demand playback to confirm those buttons
   leave playback alone.
4. Press Back during live playback and while a channel is loading. Confirm
   native AVKit transport and presentation dismissal. Qualify Picture in
   Picture separately under its signed playback release gate.

## M03 · Sketch handoff and runtime comparison

Open the canonical private Gus documents, confirm current frame and library
references, then use matched Light and Dark views at the same window size,
text size, and fixture. See the [Sketch design rules](../../Design/README.md)
for the editable sources and snapshot workflow.

- Start with the changed device studies for Guide, detail, reader, playback,
  and account or settings. Pair the normal state with the relevant loading,
  failure, recovery, or compact state. Check iPhone and iPad size changes,
  macOS windows and commands, tvOS focus and Back, visionOS window controls,
  and watchOS controls where each study applies.
- Record the exact documents and frames updated. Keep system-owned chrome
  referenced to the native control and preserve shared library links. Refresh
  tracked snapshots only from the saved canonical documents.
- Compare Sketch frames with matching candidate captures. Check VoiceOver,
  focus and the appropriate input on the running device. Record unavailable
  documents, missing states, or unsupported hardware as separate gaps.

Sketch frame coverage, simulator images, and native interaction each require
their own evidence.

## Remaining device acceptance by platform

| Platform | Candidate behavior to verify |
| --- | --- |
| iPadOS | Open two windows at different widths. Send the focused window a keyboard command, an external link and an audio presentation. Check the other window's path, then move the focused window between compact and wide layouts with an active detail. Repeat in Stage Manager and on an external display. |
| macOS | Verify standard Settings access and keyboard-only sign-out confirmation while signed in and out. Start audio and two video windows in sequence, use media keys, close the active window, and reopen the app. Restored video windows should open paused and resolve media only within the active account. Verify photo navigation and VoiceOver with a large album. |
| tvOS | Exercise focus return with a removed rail and a hidden playback option. Compare two signed Apple TV profiles before opening Gus and after sign-out and restriction changes. Gus uses bundled static Top Shelf artwork in this candidate. Qualify the Guide and Page Up/Down buttons on supported hardware before evaluating picture-in-picture for eligible streams. |
| visionOS | Open native AVKit playback and verify system environments and docking with compatible media. Verify frame-packed 3D controls, system exit, reentry, media changes and Return to 2D with the same time. Check pinch, VoiceOver and seated comfort on a headset. |
| watchOS | Use physical paired devices to approve and detach Watch and confirm the iPhone session remains usable. Repeat with independent Quick Connect. Check downloaded and streamed audio across Back, Crown Home, wrist-down and headphone reconnect. Exercise the 2 GiB cap near its limit with parallel, resumed and unknown-size transfers. |
| CarPlay | Use a signed iPhone and supported head unit to test eligible resume, default play and optional choices, offline Downloads, interruption and reconnect, then repeat with the age gate locked. Verify template limits and applicable vehicle controls. |
| Siri | Test matching and disambiguation with actual song/artist and audiobook/author requests, a locked device, an account switch, and downloaded audio offline. Check ordinary OS 26 shortcuts separately from system audio intents and developer-preview features. |

For the signed-out, unavailable, or permission-denied paths, record the observed
system fallback and retain that behavior until its replacement is qualified.
