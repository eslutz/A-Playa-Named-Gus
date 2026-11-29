# watchOS companion capabilities

GusWatch is a standalone-capable Jellyfin client embedded in the iOS archive.
It targets watchOS 26 or later. Its primary jobs are remote control and audio,
not full replacement browsing or playback.

## Current implementation

- To use the paired iPhone, open Gus on both devices, choose **Link with iPhone**
  on Apple Watch, match the code, and approve on iPhone. Apple Watch obtains
  and stores its own Jellyfin credential. Signing out on iPhone keeps Apple
  Watch signed in. Standalone Quick Connect and password sign-in remain
  available from the server address screen. Existing Watch installations with
  older credentials may ask you to sign in again. Saved downloads and listening
  positions stay with the Jellyfin account.
- View and control eligible Jellyfin sessions. Remote monitoring uses socket
  updates and a bounded polling fallback only while frontmost. Quick resume
  can send playback to another client.
- Browse focused libraries and play music or audiobooks with native routing
  and Now Playing. The active queue remains available from the Remote page
  while you navigate or lower your wrist. Sign-out or an account change stops
  that account’s audio.
- On-watch downloads are audio-only with a 2 GiB budget per Jellyfin account.
  In-progress downloads reserve space against that budget. If a download
  needs more space, remove another download or pause a transfer before retrying.
- Video is constrained to foreground playback; offer remote playback when a
  source cannot play on Watch. Do not assume phone-class codecs or background video.

The separate target uses selected shared models, providers, services, stores
and playback code, plus Watch-specific UI. [Project configuration](../project.yml)
owns target membership. See [signing](AppStore/signing-capabilities.md#watchos-companion)
for the iOS archive's embedded Watch app.

## Validation and limits

Use the [local validation guide](local-validation.md) and the Gus watchOS Tests
scheme for affected tests. A generic Watch simulator build proves only
compilation. There is no hosted Watch simulator lane.

Check the first setup screen at the largest supported Dynamic Type size on the
smallest available Watch simulator. Confirm that server entry stays reachable
and Quick Connect codes read digit by digit with VoiceOver.

Repeat these flows on a paired Apple Watch and iPhone:

- Approve one matching code on iPhone. Verify Apple Watch uses a separate Jellyfin
  session and stays signed in after iPhone signs out. Repeat with an expired or
  canceled code, a disconnected iPhone, and an iPhone account switch.
- Start streaming and downloaded audio. Navigate back, reopen **Now Playing**
  from **Remote**, lower your wrist, press the Digital Crown, and change the
  output route. Verify account sign-out stops the active queue.
- Start parallel downloads near the 2 GiB account limit. Pause, resume and
  cancel transfers, restart Gus, and retry after removing a download.
- Verify remote command readback, live updates, polling fallback and battery use.

Apple requires physical paired devices for WatchConnectivity transfers.
[WatchConnectivity sample](https://developer.apple.com/documentation/watchconnectivity/transferring-data-with-watch-connectivity)
[Watch background audio](https://developer.apple.com/documentation/watchkit/playing-background-audio)
