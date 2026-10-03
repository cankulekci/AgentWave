CodexWave 1.4.4 fixes hook ownership, bounds local event handling, and builds updates from a fresh verified source checkout. It also includes the keyboard-light protection and account-free updater from the preceding local builds.

- Apply ambient-light protection to running waves, tests, previews, and approval lights, and respect macOS keyboard-backlight suppression.
- Stop active effects when the room brightens. Pause protected effects when sensor readings are unavailable.
- Show current lux readings and explain when keyboard effects are paused.
- Enable protection by default for new settings, with a 150 lux app threshold. Preserve existing preferences.
- Remove GitHub sign-in and update access tokens. Keep signed-feed and archive verification.

The 150 lux setting is a CodexWave default, not a documented Apple threshold. Account-free online updates are unavailable while the repository is private.

Unreleased local development build. No 1.4.4 GitHub download is currently available. Preview update signing does not include Apple notarization.
