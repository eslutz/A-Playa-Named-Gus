# ContentState

The native loading, empty and error states for any screen that fetches content.

Source: `Sources/SharedUI/LoadingStateView.swift`. This preview is a static web rendition of `ProgressView` and `ContentUnavailableView`.

## States
- **Loading:** a large `ProgressView`, centered. When cached content is already showing, a small refresh spinner appears above it and the content stays visible.
- **Empty:** "Nothing Here Yet" with a `tray` symbol, or the library's own artwork (at most 240 wide, `radius-lg`).
- **Error:** "Something Went Wrong" with `exclamationmark.triangle`, the server's message, and **Try Again** when a retry is possible.

## Rules
- Always use these native views. Never use a custom spinner or illustration.
- A failed refresh keeps the existing content and shows the message and retry inline above it.
- Error copy explains what happened in plain words, without blame and without exclamation marks.
