# Pano — working agreement for Claude Code

Free, open-source, local-only clipboard manager for macOS (no network code at all). Two targets: `Pano` (Mac App Store, sandboxed, copy-only) and `PanoDirect` (notarized DMG / Homebrew, opt-in `CGEvent` auto-paste).

## Hard scope boundaries

These are decisions, not preferences. Do not re-open them, do not "helpfully" add
them, and push back if asked to slip one in mid-task.

**Never in this codebase:**
- iOS, iPadOS, visionOS. macOS only.
- iCloud, CloudKit, any sync, any server, any account system.
- Any outbound network request for clipboard data, telemetry, or analytics. The Mac App
  Store target (`Pano`) ships with **no** network entitlement and zero network code.
  The direct distribution target (`PanoDirect`) only makes optional update checks
  (and downloads verified DMG updates when requested) against GitHub Releases,
  strictly isolated behind `#if DIRECT_DISTRIBUTION` in `Pano/UpdateService.swift`.
  "Fetching the page title for a copied URL" remains explicitly rejected.
- Telemetry, crash reporting SaaS, analytics.
- Team/sharing features.
- A text expander.
- Paid tiers or feature gates. Everything is free.

**Not in v1** (see `docs/06-roadmap.md` for what ships when):
- Snippets / templates
- Shortcuts actions, CLI, MCP server
- AI or semantic search — and it must not appear in the app name, the App Store
  listing, or the marketing copy either
- Rule-based smart pinboards (regex)
- Drag *into* the panel (drag *out* is v1)

## Build and dependencies

Edit targets, entitlements and build settings in `project.yml`, never in Xcode's UI: xcodegen overwrites `Pano/Pano.entitlements` on every generate. Adding an entitlement is a product decision: stop and ask. A new third-party dependency needs an ADR. Storage is GRDB + SQLite with FTS5, deliberately not SwiftData (`docs/adr/0002`).

## Docs

Everything is under `docs/` (numbered specs, `adr/` for decisions). Read `docs/04-permissions.md` before touching capture or paste.

## Non-negotiable technical constraints

Full detail in `docs/04-permissions.md`. The short version, because getting these
wrong wastes days:

1. **The panel must be an `NSPanel` with `.nonactivatingPanel`.** If the panel
   takes key focus, the previously focused app loses it and the user lands
   somewhere else when they press ⌘V. Do not build the main panel as a plain
   SwiftUI `Window` or `WindowGroup`.

2. **No auto-paste in the Mac App Store target (`Pano`).** ⏎ writes the clip to the
   pasteboard and the user presses ⌘V. No `CGEvent` posting, no Accessibility API
   (`AXIsProcessTrusted` or any other), no Apple Events, no `temporary-exception`
   entitlements in `Pano` or any local Swift package. App Review rejected four builds
   under 2.4.5 for auto-paste; see `docs/adr/0008`. `Pano/Pano.entitlements` contains
   exactly `app-sandbox` and `files.user-selected.read-only`. Optional `CGEvent`
   auto-paste lives strictly behind `#if DIRECT_DISTRIBUTION` in `PanoDirect`.

3. **⏎ must visibly do something.** The preview footer and the hint card tell
   the user the clip is on the clipboard and to press ⌘V.

4. **Reading the pasteboard triggers a system alert once** (macOS 15.4+,
   `NSPasteboard.AccessBehavior`). The user then has to switch the app to
   "Always Allow" in System Settings themselves — Apple deliberately does not
   allow a link in that alert. Onboarding has to walk them there. Use the
   `detect` APIs so the app is not completely blind before permission is granted.

5. **There is no pasteboard restore.** The item the user picks becomes the
   clipboard, as in every other clipboard manager. Write back every stored type
   in stored order, file URLs as separate items; writing only `.string` silently
   turns rich text and files into plain text.

6. **Honour `org.nspasteboard.ConcealedType` and `org.nspasteboard.TransientType`.**
   Anything a password manager copies must never reach the database.

## Coding conventions

- Code, comments, commit messages, docs and issues: **English**.
- UI strings: localised, Turkish and English, no hardcoded user-facing text.
- One type per file, file named after the type.
- Prefer `struct` and value semantics. `actor` for the capture loop and the store.
- Every transform gets a unit test with a real-world input, not a synthetic one.
- Every control gets an accessibility label as it is written.

## Working notes

Responses to Can: Turkish for discussion, English for code and technical writing. Guessing about macOS APIs and entitlements costs a day: say when unsure.

## Commits and branches

- Conventional commits (`feat:`, `fix:`, `refactor:`, `docs:`, `test:`, `chore:`), one logical change each.
- Branch per feature (`feat/transform-bar`, `fix/panel-focus`); never commit to `main` directly once the repo is public.
- Never commit `*.xcuserdatad`, provisioning profiles, signing certificates, API keys, the user's own clipboard database.
