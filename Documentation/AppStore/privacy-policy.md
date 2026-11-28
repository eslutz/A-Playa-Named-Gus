# Draft Privacy Policy

Last updated: 2026-06-10

A Playa Named Gus is a Jellyfin client. A Playa Named Gus connects to Jellyfin servers
that you provide, stores the server connection details you choose to save, and uses your
Jellyfin account token to keep you signed in on this device.

## Data A Playa Named Gus Stores On Device

- Jellyfin server names, URLs, and IDs.
- Stored Jellyfin user records without passwords.
- Session tokens in the Apple Keychain.
- App preferences and local navigation state.
- Up to 20 recent library searches for each Jellyfin account and server, including
  completed natural-language queries. You can delete individual entries or clear
  search history on this device.
- Optional downloaded media files and metadata for the active Jellyfin server/user on
  iOS, iPadOS, macOS, and visionOS.

Downloaded media is stored in the app's Application Support container, scoped by server and
user, and excluded from device backup. tvOS does not support persistent local downloads in
A Playa Named Gus.

## Data Sent To Jellyfin Servers

A Playa Named Gus sends requests to the Jellyfin server you choose, including sign-in
requests, library browse/search requests, stream requests, playback progress reports, and
optional foreground download requests. That server is controlled by you or by the server
operator you choose. A Playa Named Gus does not operate the Jellyfin server.

## Data A Playa Named Gus Does Not Collect

The developer of A Playa Named Gus does not receive analytics, crash logs, tracking
identifiers, advertising identifiers, Jellyfin credentials, Jellyfin tokens, library
metadata, playback history, downloaded media, or server URLs from the app.

## Diagnostics

A Playa Named Gus uses Apple's MetricKit to understand app health (such as crash counts,
hang time, launch time, memory, and energy use). These summaries contain no personal
information, no media titles, and no server addresses, and are stored locally. If
you have chosen to share analytics with app developers in your Apple device settings,
Apple may make crash reports and aggregate metrics available to the developer through
Apple's own tools; that sharing is controlled by Apple and your device settings, not by
this app.

You can prepare a sanitized client log export in Developer settings and choose a
recipient with the system share sheet. No log bundle is uploaded to the developer
automatically. At your request, Gus can transfer a Watch snapshot to its paired iPhone
or send an Apple TV bundle to the iPhone you select through Apple's authenticated
device-discovery interface. The receiving iPhone retains one replaceable snapshot
with timestamps so delayed Watch data is not presented as current. Exports exclude
media titles, server addresses, credentials and raw error messages.

## Apple Watch

When Gus is signed in on a paired iPhone, it uses Apple WatchConnectivity to
share the active Jellyfin server connection and account identifier with Apple
Watch so the companion can offer **Link with iPhone**. If you choose to link,
Apple Watch sends the one-time Quick Connect code to iPhone for approval.
Apple Watch then obtains its own session credential directly from your
Jellyfin server and stores it in the Watch Keychain. You can also sign in
directly on Apple Watch.

## Content Restrictions and Age Range

Gus stores your content-rating preferences on device. On supported Apple systems,
Gus offers age range sharing after sign-in and requires a response where Apple
requires it. Gus uses Apple's response in memory to derive a local rating ceiling.
It retains the ceiling, whether sharing is required and whether the optional offer
was handled for the Jellyfin account. The birthdate, exact age and shared bounds
are never stored. Gus does not send the result to Jellyfin, Seerr or the developer.

## Local Network

If you choose Find Local Servers, A Playa Named Gus uses the local network to discover
Jellyfin servers. Manual server entry remains available.

## tvOS Privacy Text

A Playa Named Gus for Apple TV connects only to Jellyfin servers you provide. A Playa
Named Gus stores server and user records on the device and stores sign-in tokens in the
Keychain. A Playa Named Gus does not support offline downloads on tvOS and does not
collect analytics or tracking data for the developer.

## Contact

Support URL and privacy contact email are required before App Store submission.
