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
- **Clean up after merge:** Merge via `gh pr merge --squash --delete-branch` (which deletes the remote branch), pull `main` in the primary checkout, verify the worktree is clean and its `HEAD` matches the merged PR head before removing it, then delete the local branch:
  ```bash
  git -C /Volumes/M2/ZeroKit pull --ff-only origin main
  git -C /Volumes/M2/ZeroKit worktree remove /Volumes/M2/ZeroKit-wt-<topic>
  git -C /Volumes/M2/ZeroKit branch -D wt/<topic>   # only after confirming zero unmerged local commits
  ```

---

## 2. Verification Gates Before Opening a PR

Run these inside your worktree before pushing:

1. **Always:** `swift run zerokit lint` exits `0` (silent when clean), `swift run zerokit doctor` passes (verifying GPU/tooling and `.metallib` sync), and `swift test` passes with **0 failures and 0 new warnings**.
2. **Whenever `ZeroKitCore`, `ZeroKitIOS`, `ZeroKitUI`, or `Examples/iOSShowcase` changed:**
   `./Scripts/build-ios-sim.sh --no-launch` passes with 0 errors (enforces zero AppKit/UIKit/SwiftUI leakage into pure modules).
3. **Clean diff check (`git status --short`):** Never commit local-only artifacts (`Docs/Media/*.mp4`, `*.app`, `*.xcarchive`, temporary screenshots/logs).

---

## 3. Pull Requests & Landing on `main`

- **All changes happen on dedicated worktree branches and land via Pull Request** (`gh pr create --base main --head wt/<topic>`). Direct pushes and force-pushes to `main` remain blocked.
- **Mandatory Blind Astra Merge Gate (Hard Requirement):**
  - **Every PR must pass an independent, blind, read-only Codex Astra (`gpt-6.3-astra`, `model_reasoning_effort="high"`, `-s read-only`) review returning `Verdict: Approved` before it may be merged to `main`.**
  - **Approval bar:** `P0` and `P1` defects (crashes, data loss, GPU/memory safety, security, regressions, broken contracts) are hard merge blockers. `P2` edge cases and `Nit` items are non-blocking — fix worthwhile `P2`s on the first remediation pass, re-run Section 2 gates, and re-run a blind Astra check. Astra returns `Verdict: Approved` when zero `P0`/`P1` defects remain (listing any minor `P2`/nits as non-blocking follow-ups rather than blocking merge in endless re-audit loops).
  - Run Astra against the exact PR diff / branch head (never feed Astra leading conclusions), and include both the local verification results and the Astra `Verdict: Approved` summary in the PR description / comment before merging.
- **Local Mac Studio verification is the build/test gate (non-blocking GitHub CI):**
  - GitHub's hosted `macos-26` runners are frequently queued for 15+ minutes and lack a real Metal GPU, so GitHub Actions CI runs **asynchronously** as a clean-machine / `x86_64` safety net rather than blocking day-to-day PR merges.
  - Before merging any code PR, all Section 2 local verification gates (`swift run zerokit lint`, `swift test` with live Metal GPU, `./Scripts/build-ios-sim.sh --no-launch` when applicable, `swift run zerokit doctor`) **and** the mandatory blind Codex Astra `Verdict: Approved` review **must pass**.
- **Standard / additive PRs (bug fixes, tests, internal perf, new components/blocks, docs):**
  - Open the PR with a brief summary + local verification results + Astra `Verdict: Approved`, then squash-merge (`gh pr merge --squash --delete-branch`) — no need to wait on GitHub's `macos-26` runner queue.
  - If async CI on `main` ever reports a red check (e.g. `x86_64` or clean-checkout issue), treat fixing it as immediate top priority.
- **Human-gated PRs (wait for explicit user approval before merging, in addition to Astra approval):**
  - Breaking public API changes in `ZeroKitCore`, `ZeroKitMac`, or `ZeroKitIOS`
  - Major architectural changes or dependency additions
  - Release / version-bump / `CHANGELOG.md` PRs (ensure GitHub CI is green on `main` before tagging a release)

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

- **`ZeroKitCore` and `ZeroKitUI` must stay 100% pure Swift + Metal** — zero `AppKit`, `UIKit`, or `SwiftUI` imports.
- **No private Apple API strings in iOS-linked code:** Keep `Examples/iOSShowcase` and any iOS-linked modules free of private UIKit/QuartzCore symbol literals (verified by `./Scripts/build-ios-testflight.sh`).
- **Keep `README.md`, `Sources/ZeroKitUI/README.md`, and `BlueprintRegistry.swift` in sync** whenever adding or renaming components, blocks, or CLI commands.
- **Inspect Light & Dark rendered screenshots** before declaring any user-visible UI change done.
