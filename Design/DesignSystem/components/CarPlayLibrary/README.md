# CarPlayLibrary

The CarPlay root: three audio tabs of list templates. Everything is drawn by the system.

Source: `Sources/CarPlay/CarPlaySceneDelegate.swift`. This preview approximates the system's CarPlay list and tab styling. In a car the fonts, colors and selection tint come from CarPlay, not from Gus.

## Structure
- A `CPTabBarTemplate` with **Albums** (`music.note.list`), **Audiobooks** (`book`) and **Downloads** (`arrow.down.circle`), when the car allows 3 or more tabs. Otherwise a single "Gus" list with the three as rows.
- Each tab is a `CPListTemplate`. **Resume Audio** is first when there's something to resume. Albums and audiobooks show a disclosure indicator. Choosing a track opens the shared Now Playing template, whose **More** button leads to Playback Choices.

## Rules
- Page by `CPListTemplate.maximumItemCount` and keep one slot for **Previous Page** / **Next Page**. When the car allows fewer sections, merge them.
- Empty and loading states are template titles: "Loading Gus…", "No Albums", "No Audiobooks", "No Downloaded Audio".
- Errors are a **Try Again** row whose detail text says why ("Jellyfin is unavailable.").
- Keep labels short and literal so they can be read at a glance. No custom images or colors.
