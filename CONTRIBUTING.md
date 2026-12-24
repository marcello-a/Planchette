# Contributing to Planchette

Thanks for helping build Planchette. This covers building, testing, the common
tasks, and releasing. For the code map and design rationale see
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md); for the rules AI/agents follow see
[AGENTS.md](AGENTS.md).

## Prerequisites

- macOS 14+ with Xcode 16+ (Swift 5.9+) and the Metal Toolchain
  (`xcodebuild -downloadComponent MetalToolchain` if a build complains).
- The Ghostty submodule and a matching Zig toolchain (pinned; see below).

## First-time setup

```sh
git clone --recurse-submodules https://github.com/marcello-a/Planchette.git
cd Planchette
# If you cloned without --recurse-submodules:
git submodule update --init

# Zig 0.15.2 is used to build GhosttyKit (the app's terminal engine).
# The project keeps a local copy under .tooling/ (gitignored):
mkdir -p .tooling && curl -sL https://ziglang.org/download/0.15.2/zig-aarch64-macos-0.15.2.tar.xz \
  | tar xJ -C .tooling && mv .tooling/zig-* .tooling/zig

# Build GhosttyKit from the pinned submodule (once, ~a few minutes). Our patches go on
# top first (vendor/patches/ghostty; a second run is a no-op):
sh scripts/apply-ghostty-patches.sh
cd vendor/ghostty
../../.tooling/zig/zig build -Demit-macos-app=false -Dxcframework-target=native -Doptimize=ReleaseFast
cp -R macos/GhosttyKit.xcframework ../../macos/Planchette/
cd ../..
```

**On macOS 27, download GhosttyKit instead.** Zig 0.15.2 does not link there: its own
build runner stops with `undefined symbol: _abort`, `_bzero`, … whatever the SDK. CI builds
on macos-15 and uploads the framework of every run as the artifact `GhosttyKit`; take the one
of the latest green run on `main`:

```sh
RUN="$(gh run list --repo marcello-a/Planchette --workflow release.yml --branch main \
  --status success --limit 1 --json databaseId -q '.[0].databaseId')"
gh run download "$RUN" --repo marcello-a/Planchette -n GhosttyKit -D /tmp/ghosttykit
ditto -x -k /tmp/ghosttykit/GhosttyKit.xcframework.zip macos/Planchette/
```

Artifacts are kept 90 days. A pull request that changes the submodule builds its own, in
its **Checks** run.

## Build & run (dev)

```sh
cd macos/Planchette
swift build
GHOSTTY_RESOURCES_DIR=$PWD/../../vendor/ghostty/zig-out/share/ghostty ./.build/debug/Planchette
```

The env var points libghostty at its resources during development; the packaged
`.app` bundles them instead.

**A dev run opens your real workspace** — the same `state.json`, the same durable terminals —
even while the installed app runs. `$HOME` does not isolate it; `PLANCHETTE_STATE_DIR` does
(state, scrollback, presets, socket and the tmux server all move with it):

```sh
PLANCHETTE_STATE_DIR=/tmp/demo GHOSTTY_RESOURCES_DIR=$PWD/../../vendor/ghostty/zig-out/share/ghostty \
  ./.build/debug/Planchette
```

An isolated instance polls no review requests (its PR pills still ask `gh`), never
writes into `~/.claude`, and shows no first-use hints. An unbundled build reports version `0.0.0`.

## Test

Every pull request runs the **Checks** workflow (`.github/workflows/checks.yml`): it builds
GhosttyKit and the app, runs `swift test` and the release rules, and never releases.

```sh
cd macos/Planchette
swift test
```

The unit tests cover the pure logic — attention states and hooks, the tab strip,
search ranking, the review rules, the project panel's rows and tree lines, drag
payloads, persistence, localization and Help completeness, and more. Every pure
helper gets a test. Keep them green on a slow machine: git in a fixture through
`fixtureGit`, order and progress asserted, never a time limit (AGENTS.md →
"Tests must survive a slow machine").

The hook forwarder has a test of its own, which CI also runs:

```sh
sh scripts/test-hook-helper.sh             # the native helper against the shell script, byte for byte
sh scripts/test-hook-helper.sh --bench 200 # CPU per event of each
```

**Drive the app for what unit tests cannot see.** `scripts/perf/` starts an
isolated instance and checks the real thing; read its README ("Safety") first:

| Script | Checks |
|---|---|
| `tab_split.py` | tabs, splits and their drag and drop |
| `sidebar_drag.py` | dragging projects, terminals and folders in the project panel |
| `notepad.py` | the notepad: typing, sending, saving |
| `reviews_flow.py` | the Reviews panel from request to sent, with a fake `claude` |
| `state_sync.py`, `background_tasks.py` | states and background work against the real `claude` |
| `screenshots.py` | not a check: retakes the pictures in `docs/images` |

Scripts that drag or type move your pointer and take the keyboard: they wait until the
machine has been idle, and a window that is not on screen (another Space, a sleeping
display) has nothing to drive. Run them through `scripts/perf/with_displays.sh`.

## Common tasks

**Add a user-facing string.** Add a case to `LKey` in `Localization.swift` and a
value in **every** language table (English is mandatory — a test fails
otherwise). Use `L10n.t(.yourKey)`; never hardcode display text.

**Add a language.** Add a case to `AppLanguage`, a `displayName`, and a full
table in `Localization.swift`. The English table is the fallback for any missing
key.

**Add a persisted setting.** Add the field to `PersistedState` (both `init`s) and
to `AppState`; wire it through `saveNow`, `applyRestore`, `startFresh`, and the
early load in `AppState.init`. Give it a default via `decodeIfPresent` so old
state files keep loading.

**Add a control.** Give it a `.help(...)` tooltip (localized) — every control
has one.

**Add a feature.** After the control and its strings, add one line to
`Help.sections` in `Help.swift` so it appears in the searchable Help tab. The
entry references the `LKey`s of the control's own label and tooltip, so the help
page and the UI cannot drift apart. `HelpTests` fails if an entry points at a key
with no text.

**Add a feature hint.** A big new feature gets a first-use hint — ask the
maintainer first (AGENTS.md rule 8): a `FeatureHint` case, its content in
`FeatureHintContent.of`, a looping `hints/<name>.gif` recorded from the real app by a
`scripts/perf` scene, `offerHint` where the feature becomes useful (never from restore
code) and `completeHint` where it is used.

**Change the control API.** `docs/API.md` is the contract other programs read: a
command or a response field that changes there changes in the same commit, and the
`planchette` CLI (`hook/planchette`) gets the matching subcommand or flag.

**Change what the UI looks like.** Retake the pictures the README shows:
`scripts/perf/with_displays.sh 900 python3 scripts/perf/screenshots.py <binary> <scene…>`
(`levels` makes the side-by-side detail levels picture).

**Claude and Codex hooks.** A packaged app installs them by itself at launch
(`HookInstaller`: the forwarder into `~/.claude/settings.json`, and into
`~/.codex/hooks.json` when `~/.codex` exists), with a backup and through symlinks
into a dotfiles repo. `hook/install-hooks.sh` is the manual route. The hook is a
no-op outside Planchette terminals, so it is safe to leave installed. The forwarder
the hooks run is the native helper (`hook/planchette-hook.c`) where it runs and the shell
script (`hook/planchette-hook`) otherwise, under the same name; a change to one is a
change to both, and `scripts/test-hook-helper.sh` holds them to the same bytes.

**The default `review-pr` skill** lives in `skills/review-pr` and is bundled into the
app. A user without a skill of that name gets it installed at the first review; it is
kept current while its `.planchette-default` marker is there, and a skill of the
user's own is never written. Keep its three-file contract (`findings.json`,
`decisions.json`, `sent.json`) in step with `ReviewRequests.swift`.

**The Reviews mode is an alpha**, off by default (Settings → General → Alpha,
`reviewsEnabled` in the state). While it is off, nothing polls GitHub and the toolbar has no
Reviews icon — a `scripts/perf` scene that shows it seeds `"reviewsEnabled": true`.

## Packaging

```sh
sh scripts/package.sh            # → dist/Planchette.app, .dmg, .zip and SHA256SUMS
```

The `.zip` is what the in-app updater downloads, checked against `SHA256SUMS`. The
bundle carries the Ghostty resources and terminfo, the hook forwarder (the native
helper, universal and signed in `Contents/Helpers`, and the shell script) and the
`planchette` CLI, the screen rules, the hint pictures and the default `review-pr` skill.
Building the helper needs only the Xcode / Command Line Tools `clang`.

A release also carries the Linux preview: `release.yml`'s `linux-release` job builds
`planchette-<version>-linux-x86_64.tar.gz` and `-aarch64.tar.gz` (each with a `.sha256`)
from the release's tag with `linux/scripts/package.sh` and attaches them once the macOS
assets are up — only for a release that run made itself. A release published another
way (from a Mac with `scripts/release.sh`, or one whose Linux job failed) gets its
tarballs from a manual run of the workflow with `linux_tag` set (e.g. `v0.2.57`), which
builds only the Linux job. It never touches `SHA256SUMS` or the macOS files; keep Linux asset names
clear of the suffixes the updater matches (`.zip`, `.dmg`, `SHA256SUMS`, `screen-rules.json`).

`scripts/install.sh` is the user-facing counterpart: it pulls the latest release,
verifies it against `SHA256SUMS`, installs it and clears the quarantine flag.
Keep it working when the release assets change — the README points people at it
as the primary install route.

The app is ad-hoc signed by default. A Developer ID build without Gatekeeper's
"could not verify" warning needs a paid Apple Developer account, and then works
from the environment — `package.sh` needs no edit:

```sh
PLANCHETTE_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" \
PLANCHETTE_NOTARY_PROFILE=planchette \
sh scripts/package.sh
```

The identity signs the hook helper and the app with the hardened runtime and a secure
timestamp, keeps the default designated requirement (which includes the team), and
gives the app `macos/Planchette/Planchette.entitlements` (Apple events, for the
iTerm2 / Terminal migration; the microphone, for voice input in a terminal). With notary credentials — a keychain profile from
`xcrun notarytool store-credentials planchette`, or an App Store Connect API key as
`PLANCHETTE_NOTARY_KEY` / `_KEY_ID` / `_ISSUER` — the script then notarizes and staples
the app and the DMG. Without them it signs and stops there.

In CI, the same happens when the repository has these secrets (`release.yml`,
"Signing identity"); without them a release stays ad-hoc signed:

| Secret | Value |
|---|---|
| `MACOS_CERTIFICATE_P12` | the Developer ID Application certificate with its key, exported as `.p12`, base64 |
| `MACOS_CERTIFICATE_PASSWORD` | the password of that `.p12` |
| `NOTARY_API_KEY_P8` | the App Store Connect API key (`AuthKey_XXXX.p8`), its text |
| `NOTARY_API_KEY_ID` | its key ID |
| `NOTARY_API_ISSUER` | its issuer ID |

This path is not tried with a real identity yet; the first notarized release is the
test. Expect one thing on that update: the designated requirement changes from the
pinned identifier to the team's, so macOS asks once more for the folders each
terminal reads (see below). After that, answers survive updates again.

`THIRD_PARTY_NOTICES.md` holds the licenses of libghostty and of what it links and
bundles; `package.sh` copies it into the bundle, and the About panel's credits point at
it. It is generated: after a Ghostty bump (or a new linked library), run
`sh scripts/third-party-notices.sh` with GhosttyKit built, and commit the result.

The ad-hoc signature carries a designated requirement pinned to the bundle identifier
(`designated => identifier "build.planchette.app"`), and `package.sh` fails the build
without it. Do not drop it: macOS stores every privacy answer (Documents, Desktop,
Downloads, network volumes, …) against that requirement. The default ad-hoc requirement
is the cdhash of one build, so each update made macOS ask for every folder again.

## Releasing (versioning)

Releases are cut from the default branch and drive the in-app updater.

**A merge releases when its PR asks for it.** Every push to `main` builds GhosttyKit and
runs the tests. The PR template has a **Trigger new release** checkbox, off by default.
Only when it is ticked does `scripts/auto-release.sh` run and decide
([`.github/workflows/release.yml`](.github/workflows/release.yml)). Unticked, or a push
without a PR, is a build and nothing more. A manual run of the workflow always may release.

- The commits since the last release carry a `feat:`, `fix:` or `perf:` → the patch
  number goes up by one, in a `chore: release vX.Y.Z` commit the workflow pushes, and
  that version is published.
- They carry only `chore:`, `docs:`, `test:`, `style:` or `refactor:` → a build, and
  nothing is published. A merge that changes nothing a user can see offers no update.
- `[skip release]` in the head commit's message → a build, and nothing is published.

So the commit type is the switch: write it for what the change does to a user.

For a minor or major bump, or a release with notes of your own, bump `VERSION` by hand
in the PR and write the version's `CHANGELOG.md` section there. A `VERSION` that names a
version not published yet is released as written, whatever the commits say.

The release body is the version's `CHANGELOG.md` section, and the app reads it back for
"What's new". Put your entries under `## [Unreleased]` in the same PR: the workflow
moves them under the new version. With none there, the notes list the commits instead —
readable, but yours are better.

The workflow pushes the release commit to `main` with its own token, which needs a
`main` that does not block it (a branch protection rule would; the run then fails,
visibly, and nothing is published).

`scripts/test-auto-release.sh` tests these rules in throwaway repositories and runs in
CI before the release step; run it after any change to `scripts/auto-release.sh`.

To cut one by hand instead — the workflow runs the same script, so the result
is identical:

```sh
scripts/release.sh 0.2.0
```

This tags `v0.2.0`, builds the DMG, and creates a GitHub Release with it.
`UpdateService` compares the latest release tag to the running version and
offers the update. Requirements: a clean tree on `main`, and `gh` authenticated.

Version numbers follow semantic versioning. A packaged build's version comes from
the git tag (`git describe`); an untagged one reports `0.0.0-dev`, and an unbundled
dev run `0.0.0`.

## Coding style

- Swift API Design Guidelines; match the surrounding code.
- Comments explain *why*, not *what*. Keep them where the constraint isn't
  obvious from the code.
- Keep the main thread free: subprocess/network work goes off-main, then hops
  back to `@MainActor` for state.
- No new external dependencies without maintainer sign-off.
- Conventional-commit messages (`feat:`, `fix:`, `chore:`, `docs:`).
