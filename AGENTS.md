# Agent Instructions

## Project structure

- `Sources/ShutUpMac/` contains the macOS app, shared engine, CLI, and Xcode tests.
- `Packages/notilog/` contains the reusable NotilogCore package, its CLI, and Swift package tests.
- The GUI and `shutupmac-cli` share the ShutUpMac engine. Keep behavior in the shared engine when both entry points need it.
- Keep NotilogCore responsibilities inside the package. Avoid duplicating notification scanning, persistence, rule matching, or privacy logic in the app or CLI.

## Compatibility

- The ShutUpMac app supports macOS 15 and later. NotilogCore declares macOS 13 and later.
- Preserve older macOS behavior when adding newer system integrations. Prefer runtime capability checks with a fallback to the existing path.
- Accessibility process IDs and UI trees can change across macOS releases. Resolve processes at runtime; don’t hard-code PIDs or child indices.
- Avoid fixed screen coordinates and simulated keyboard or mouse input for Notification Center actions. Prefer Accessibility elements and actions.

## Code changes

- Keep Accessibility discovery, state checks, and actions in focused helpers rather than UI views.
- Keep diagnostic-only options in the CLI unless the task asks for a user-facing control.
- Inspect `git status` before editing. Preserve unrelated working-tree changes and generated user data.
- Don’t change release versions, signing settings, or project-wide deployment targets unless the task requires it.

## Verification

- Follow `README.md` and `TESTING.md` for build and test commands.
- Shared ShutUpMac engine changes affect both the app and CLI schemes; account for both when verification is requested.
- For Accessibility changes, report which macOS version and UI state were actually exercised. Source-level fallback logic alone doesn’t establish runtime compatibility.
