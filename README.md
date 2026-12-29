# Blitz Neo

<img src="src/resources/blitz-icon.png" width="128" alt="Blitz Neo app icon" />

Blitz Neo is an independently maintained macOS developer workspace by AmoSystems,
based on [Blitz](https://github.com/blitzdotdev/blitz-mac). It combines App Store
Connect management, an integrated coding terminal, MCP tools and simulator
controls. This is an independent maintenance fork, not an official Blitz successor.

**[Download the latest release](https://github.com/MrFam0s/blitz-mac/releases/latest)**
for Apple Silicon Macs. Releases are distributed through GitHub,
not the Mac App Store. Read the release notes for the downloadable artifact,
verification results and known limitations.

[AmoSystems](https://amosystems.org/) ·
[Contributing](CONTRIBUTING.md) ·
[Release CLI and MCP](docs/release-workflow.md)

## Features

- App overview, version drafts, listing text, screenshots, pricing and review data.
- Read customer reviews for the selected platform under **Insights → Reviews**. Reply to a review or edit its existing public response in Blitz Neo. The macOS MCP exposes the same actions through `store_customer_reviews_list` and `store_customer_review_reply`.
- TestFlight builds, groups, beta information and feedback.
- [Local Git history for version differences](docs/dashboard-history.md) on the dashboard.
- Cached views and layouts that adapt beside the integrated terminal.
- German and English interface, following macOS or a selection in Settings.
- Project-specific simulator selection and device tooling.
- Coding assistants through the terminal and compatible MCP tools.
- Separate draft creation and an explicitly started publication workflow.
- A shared release CLI and MCP backend for existing development chats, with
  explicit app/platform/build selection and resumable submission records.
- Joint review of an app version and explicitly selected in-app purchases,
  subscriptions and subscription groups through that CLI/MCP workflow.
- [Contact Apple App Review](docs/release-workflow.md#contact-apple-app-review) in Blitz, preview new requests and track delivery receipts through the app, CLI or MCP.
  from the review timeline, CLI or MCP. Prepare a status inquiry or expedited
  request for Apple's form, or reply to a matching review conversation.
- One pinned ASC implementation shared by the app and its CLI wrapper.

## Install and connect

The public download targets **Apple Silicon (arm64), macOS 14 or later**. Intel
builds are not included. Full Xcode and the appropriate simulator runtimes are
needed for Apple app builds and simulator features. An internet connection is
required for Apple services and downloading any additional development tools.

1. Download the DMG from the [release page](https://github.com/MrFam0s/blitz-mac/releases/latest),
   open the download and drag **Blitz Neo.app** into **Applications**. Check that
   page for signing and notarization details.
2. Open `/Applications/Blitz Neo.app`, connect your own App Store Connect account
   and import a project. Some Apple operations also require an interactive web
   sign-in; the app cannot extend Apple's session lifetime.
3. Use **Settings → Integrations** to inspect the local MCP/CLI connection and
   copy configuration for your coding assistant. Your assistant needs its own
   installation, account and permissions.

After the first launch, coding assistants can connect to the macOS MCP helper
and list tools while Blitz Neo is closed. The first tool call opens the installed
app in the background if needed. Release commands from `~/.blitz/bin/blitz-neo`
use the same startup behavior. The bundled `asc` CLI runs independently. See the
[release workflow](docs/release-workflow.md) for requests and examples. A prepared
release does not submit itself. Final submission requires explicit confirmation
of the exact operation and passes the same checks through the UI, CLI and MCP.
Apple still decides whether to approve and publish the app.

The drag-and-drop app installs the native ASC and macOS MCP/CLI helpers on
launch. It does not install the optional iPhone MCP or `idb`, download simulator
runtimes, or change your selected Xcode. Existing developer setups remain usable;
a fresh Mac needs those optional device dependencies configured separately.
Project-specific simulators and parallel development remain supported. Multiple
simulators can share one installed runtime.

Open **Settings → Maintenance → Simulators** to see device data sizes, project
assignments and last use. Blitz checks at launch at most once every 24 hours.
You can turn that check off, refresh manually or permanently protect individual
devices. The default inactivity periods are 30 days for primary devices and
14 days for additional test and screenshot profiles. Each can be set to 7, 14,
30 or 60 days. The sidebar links to maintenance when free space falls below
20 GB or a check finds a suggestion. The reported data size is an estimate of
current usage. The amount freed by a reset may differ.

Only shut-down devices with a unique, verified project profile and a known
Xcode usage date can be suggested. Stock names, conflicting registrations,
missing usage data and devices matching the size of an unused simulator on
the same runtime are protected. **No automatic erase takes place.** Confirming
a reset in Settings erases installed apps, sign-ins, test data and settings on
one device. Its UDID, project assignment and runtime remain. Blitz rechecks the
assignment and device state, defers during detected Xcode builds or tests and
never shuts down a simulator for maintenance.

For simulator control from a chat, install the matching Xcode simulator runtime,
the `idb` CLI and `idb_companion`. If you already have the [Blitz Node runtime](docs/node-toolchain.md),
install or update the iPhone MCP from the downloaded app, then reconnect your MCP client:

```bash
resources="/Applications/Blitz Neo.app/Contents/Resources"
bash "$resources/pkg-scripts/install-iphone-mcp.sh" "$HOME/.blitz/node-runtime" "$resources"/iphone-mcp/*.tgz
```

Importing an app installs the `blitz-project-simulator` skill and project
instructions for Codex and Claude Code. A request such as “test the app and take a
screenshot” uses the project's simulator for iOS and iPadOS, or the Mac for a
native macOS target. Registered projects also receive the skill at startup.

Call `blitz_macos.simulator_project_status` with the registered `projectId`
and an optional `profileId` (default `primary`). This and `simulator_list_devices`
are read-only. Check `diagnosis` and `proposedAction` before using the returned
`udid`. A `candidateUDID` is only a proposed replacement. `simulator_repair`
reconnects one exact match or creates an empty replacement on a compatible
stable runtime. `simulator_start` also boots it. Neither switches the visible project.

Use `simulator_select_device` with `projectId` and an explicit `udid` to save a
choice without booting. Add `profileId` and `purpose` (`standard`, `duo` or
`screenshot`) to register a separate device. A `pinnedRuntime` may be an exact
runtime ID or numeric version. Omit it to preserve the pin or pass an empty
string to clear it. A vanished legacy UDID without device evidence requires an
explicit choice. Pass the verified UDID to `blitz-iphone` for taps, swipes and screenshots. To launch a demo on the simulator,
call `launch_app` with that explicit `udid`, the installed app's `bundleId` and
`launchArguments: ["--demo"]` if the app supports that flag. Each string is one
argument. Supplying the array restarts just that app. Use `[]` to restart in
normal mode or omit the field to bring a running app to the foreground.

For iPhone Duo, use the fold controls in
Blitz or call `blitz_macos.simulator_set_pose` with the active project ID, its selected
simulator UDID and the desired pose. Blitz prefers a local AXe installation that supports
`axe hinge`. This controls the simulator by UDID without requiring macOS Accessibility
permission for Blitz Neo. When AXe hinge support is unavailable, Blitz can use Xcode
Device Hub with Accessibility permission for Blitz Neo.

On iPhone Duo, the live preview, touch checks, native screenshot export and iPhone MCP
(`0.1.18-blitz.5`) use a compatible AXe to identify the active panel even when
the app occupies only part of it. In `get_screenshot`, use `display: "outer"`
or `"inner"` to require that panel. The native PNG retains its full resolution.
If your Codex configuration has an `enabled_tools` list for `blitz_macos`,
include the simulator tools above and `simulator_set_pose` to expose them to the chat.

To update, quit Blitz Neo and replace it using the latest DMG. The current in-app
updater does not install DMG downloads; a regular GitHub release does not change
that installation method.

## Identity and existing installations

The app is **Blitz Neo**, with bundle ID `org.amosystems.BlitzNeo`, installed as
`/Applications/Blitz Neo.app`. The internal Swift executable is still `Blitz`.

Existing `~/.blitz` projects, settings, CLI wrappers, Keychain service names and
MCP server names (`blitz_macos`, `blitz-iphone`) remain stable for compatibility.
Selected UI preferences and window layout migrate once from `com.blitz.macos`;
existing Neo preferences take precedence. Existing cache directories are retained.

macOS sees the new bundle identifier as a new app. Screen Recording,
Accessibility and Keychain access may require renewed user consent, and Apple's
web login may need to be completed again. Permissions are not bypassed or reset.
Quit an existing Blitz Neo instance before replacing its app bundle. Keep your
project folders and `~/.blitz` data when updating.

## Build and test

See [MAINTENANCE.md](MAINTENANCE.md) for the exact pinned toolchain, helper
provenance, validation history and platform-specific limitations.

Source builds require Xcode with the macOS SDK and Swift tools, Python 3,
**Go 1.27.5** as selected by the pinned ASC `go.mod` toolchain directive, and the exact
**Node 26.13.1 / npm 12.2.2** pair in
[config/node-toolchain.json](config/node-toolchain.json). See
[Node setup](docs/node-toolchain.md) for toolchain selection. `GO` can select a Go
executable; `BLITZ_NODE_BIN` can select the Node/npm `bin` directory. The resolver
checks these versions and does not install missing tools.

```bash
git clone https://github.com/MrFam0s/blitz-mac.git
cd blitz-mac
git submodule update --init --recursive

# Verified compatibility workflow with Xcode 27.
swift test --build-system native --jobs 4
BLITZ_SWIFT_BUILD_SYSTEM=native BLITZ_BUILD_JOBS=4 bash scripts/bundle.sh release
open ".build/Blitz Neo.app"
```

The native build engine is a local compatibility fallback. A normal SwiftPM
build may be used with the appropriate Xcode toolchain components installed.
The bundle is ad-hoc signed unless `APPLE_SIGNING_IDENTITY` selects your own
Developer ID identity. Signing does not notarize or publish the app.
Maintainers can prepare a signed DMG with `npm run release`. After reviewing
the GitHub draft, use `npm run release:publish -- "$tag"` to publish it and
update the release documentation. See the [public release guide](docs/public-release.md).

The ASC helper is built from the pinned official source with the protocol adapter
in [helpers/asc-overlay](helpers/asc-overlay/README.md). Do not substitute an
ordinary standalone ASC binary. The app and terminal share the same helper.
The bundle script also builds and tests the maintained iPhone MCP from its pinned
source; source builds download dependency packages as needed.

Run the checks locally on a Mac. Maintainers can also start the GitHub build
checks manually. See [CONTRIBUTING.md](CONTRIBUTING.md) for the review workflow.

## Data and privacy

Settings, registered-project links, tools, logs and release operation records are
stored locally under `~/.blitz`. Imported project source stays in its original
folder, with Blitz metadata in `.blitz/project.json`. The app also uses standard
macOS preferences and cache directories. Registered projects receive managed
assistant instructions and skills; see [release routing](docs/release-workflow.md).

Store data is requested from Apple for the selected account. Authentication uses
Keychain and private local credential/session files. These files, local state and
verification logs must not be committed or included in public bug reports. Coding
assistants use their own account, network and permission settings.

Maintenance builds do not embed analytics configuration. The old community App
Wall has been removed. Existing MCP transport names and local paths remain
unchanged to keep configured clients working.

## Attribution and license

Blitz Neo modifies Blitz by Minjune Song and Palash Bansal. The original copyright
and attribution notices are retained in [LICENSE](LICENSE) and [NOTICE](NOTICE).
This repository is licensed under Apache 2.0. Third-party helpers retain their own licenses;
see their respective source and overlay documentation.

The new icon is an original generated concept adapted for this fork. Its production
asset and generation details are documented in [branding/README.md](branding/README.md).
Use of a new name does not imply endorsement by the original authors or Apple.
