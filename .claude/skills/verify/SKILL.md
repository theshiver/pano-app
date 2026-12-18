---
name: verify
description: Verify a Pano change before calling it done - the same lint, build and test steps CI runs, then a look at the running app for UI changes. Use after any code change in this repo, and when asked to verify, test or check a change.
---

# Verify a Pano change

1. Run what CI runs (`.github/workflows/ci.yml`). All must pass:
   ```bash
   xcrun swift-format lint --recursive --strict Pano Packages
   xcodebuild build -project Pano.xcodeproj -scheme Pano -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO
   xcodebuild test  -project Pano.xcodeproj -scheme Pano -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO
   ```
   If `project.yml` changed, run `xcodegen` first and check that `Pano/Pano.entitlements` still holds exactly the entitlements CLAUDE.md lists.

2. For a logic change in `Packages/`, make sure a test covers the new behaviour and one input that should fail or be ignored.

3. For a UI or panel change, launch the built app, trigger the changed flow and take a screenshot. Check the panel focus behaviour CLAUDE.md describes (the previous app keeps focus).

4. Report: pass/fail per step with the relevant output, the screenshot if taken, and anything you could not check (App Store build, notarization, sandbox prompts on a clean machine).
