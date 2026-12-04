# GlassButton

The prominent and secondary actions that float over artwork, such as Play, Resume, Up Next and Close. They use the platform's native glass or bordered button styles.

Source: `Sources/SharedUI/GlassStyle.swift`, `GusCloseButton.swift`. This preview approximates Liquid Glass with a blur. It is **not** verified native glass fidelity.

## Variants
- **Prominent** (`gusProminentGlassButtonStyle`): `.glassProminent` on iOS and macOS, `.borderedProminent` on visionOS, and untinted `.bordered` on tvOS. It's filled with `accent`, and the label uses `prominent-action-foreground`. Use one per screen: the main play action.
- **Secondary** (`gusGlassButtonStyle`): `.glass` on iOS and macOS, `.bordered` on visionOS and tvOS. Use it for Up Next, Start Over and Trailer.
- **Close** (`GusCloseButton`): `Button(role: .close)`. The system draws the symbol. Closing a viewing sheet never implies a save or stopping playback.

## Rules
- Use these only for controls floating over artwork. Content surfaces use native Materials.
- Wrap adjacent buttons in `GusGlassControlGroup` (a `GlassEffectContainer`, 8pt spacing) so the glass merges and samples together.
- Align primary and secondary actions on a shared leading edge, with consistent gaps.
- On tvOS, never force a foreground or tint, because the white focus plate has to stay readable.
