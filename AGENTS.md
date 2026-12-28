# ZeroKit Agent Rules & Workflow

Concise rules for coding agents contributing to the ZeroKit repository. Keep the primary checkout always green, isolate edits in git worktrees, land changes via PRs, and avoid version churn.

---

## 1. Multi-Agent Worktree Isolation

- **`/Volumes/M2/ZeroKit` (`main`) is read-only / pull-only.** Never edit files directly in the primary checkout so concurrent agents, verification oracles, and downstream apps always see a clean, compiling `main`.
- **Create a dedicated git worktree for every task:**
  ```bash
  git fetch origin main
  git worktree add /Volumes/M2/ZeroKit-wt-<topic> -b wt/<topic> origin/main
  ```
- **Clean up after merge:** Once the PR merges, pull `main` in the primary checkout and delete the worktree and local branch:
  ```bash
  git -C /Volumes/M2/ZeroKit pull --ff-only origin main
  git -C /Volumes/M2/ZeroKit worktree remove /Volumes/M2/ZeroKit-wt-<topic>
  git -C /Volumes/M2/ZeroKit branch -d wt/<topic>
  ```

---

## 2. Verification Gates Before Opening a PR

Run these inside your worktree before pushing:

1. **Always:** `swift test` passes with **0 failures and 0 new warnings**.
2. **Whenever `ZeroKitCore`, `ZeroKitIOS`, `ZeroKitRecipes`, or `Examples/iOSShowcase` changed:**
   `./Scripts/build-ios-sim.sh --no-launch` passes with 0 errors (enforces zero AppKit/UIKit/SwiftUI leakage into pure modules).
3. **Whenever shaders (`.swift` MSL sources), components, or blocks changed:**
   `swift run zerokit doctor` passes (and precompiled `.metallib` blobs stay in sync).
4. **Clean diff check (`git status --short`):** Never commit local-only artifacts (`Docs/Media/*.mp4`, `*.app`, `*.xcarchive`, temporary screenshots/logs).

---

## 3. Pull Requests & Landing on `main`

- **All changes land via Pull Request** (`gh pr create --base main --head wt/<topic>`). Direct pushes to `main` are blocked by GitHub branch protection.
- **Hard CI gate (no broken merges):** `main` enforces the required status check `macOS arm64 + x86_64 + iOS Simulator + CLI Smoke` (`enforce_admins: true`). **Never merge a PR while CI is failing or pending, and never bypass branch protection.**
- **Standard / additive PRs (bug fixes, tests, internal perf, new recipes/blueprints, docs):**
  - Open the PR with a brief summary + local verification results (`swift test`, iOS build, doctor).
  - Enable GitHub auto-merge (`gh pr merge --squash --auto --delete-branch`) so GitHub itself merges the PR automatically **only after CI turns green** and deletes the remote branch.
- **Human-gated PRs (do NOT enable `--auto` — wait for explicit user approval):**
  - Breaking public API changes in `ZeroKitCore`, `ZeroKitMac`, or `ZeroKitIOS`
  - Major architectural changes or dependency additions
  - Release / version-bump / `CHANGELOG.md` PRs

---

## 4. Releases, Notarization & TestFlight

- **Normal PRs never bump versions or cut releases.** Accumulate improvements on `main` and release intentionally in batches.
- **Explicit user approval is required** before:
  - Creating a git tag or GitHub Release (`vX.Y.Z`)
  - Signing/notarizing and uploading `ZeroKitShowcase-macOS-arm64.zip`
  - Running `./Scripts/build-ios-testflight.sh --upload` (always archive & run static audits locally first without `--upload` so an active Apple Beta App Review queue is never accidentally reset)
- **SemVer rhythm:**
  - **Patch (`v1.2.x`):** Batched fixes, CI/perf hardening, small upstream helpers, or new copy-and-own blueprints with zero breaking API changes.
  - **Minor (`v1.x.0`):** Meaningful new subsystem or headline capability, accompanied by a `CHANGELOG.md` update and fresh notarized macOS Showcase build.
  - **Major (`vX.0.0`):** Breaking public API changes only (prefer additive APIs with deprecation aliases).

---

## 5. Architecture Guardrails

- **`ZeroKitCore` and `ZeroKitRecipes` must stay 100% pure Swift + Metal** — zero `AppKit`, `UIKit`, or `SwiftUI` imports.
- **No private Apple API strings in iOS-linked code:** Keep `Examples/iOSShowcase` and any iOS-linked modules free of private UIKit/QuartzCore symbol literals (verified by `./Scripts/build-ios-testflight.sh`).
- **Keep `README.md`, `Sources/ZeroKitRecipes/README.md`, and `BlueprintRegistry.swift` in sync** whenever adding or renaming components, blocks, or CLI commands.
