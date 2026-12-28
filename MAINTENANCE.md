# Blitz Neo maintenance fork

This is a personal maintenance fork of [Blitz](https://github.com/blitzdotdev/blitz-mac).
The fork keeps one permanent branch, `main`. To prepare an ASC update, branch
from `main` as `chore/asc-<version>` and open a draft pull request against
`main` for review. The working branch can be deleted after the merge.
Published versions are identified by their release tags.

## ASC 7.23.0 integration

The shared helper advances from ASC 7.21.3 to [7.23.0](https://github.com/rorkai/App-Store-Connect-CLI/releases/tag/7.23.0).
The official annotated tag object `4a53b5119c5146ad1e1f60915fa6eaf3ad048673`
resolves to commit `370ce191b0b8031a679ebae5d12988ea45bd8057`.
The module still specifies Go 1.27.0 and toolchain go1.27.5.

ASC distinguishes draft submissions from active reviews, rechecks the build
and subscriptions before a second submission, and scopes TestFlight actions
to the selected tester, group and build. The Blitz adapter keeps strict,
app-bound readiness checks. The compliance patch now matches upstream's
typed errors without changing the Blitz checks or the selected requirement.
The bundle verifier reads the pin from `scripts/build-asc-helper.sh` and
checks the protocol ping, `cli.exec` and direct CLI against the same binary.

## ASC 7.21.3 integration

The shared helper advances from ASC 7.20.0 to [7.21.3](https://github.com/rorkai/App-Store-Connect-CLI/releases/tag/7.21.3).
The official annotated tag object `33e562f0ccc5db53a9dcd29679ffa6a8476c6dd2`
resolves to commit `09c79965a3c82cafd9f88f85d62a77562cc04a3e`.
The module still specifies Go 1.27.0 and toolchain go1.27.5.

The CLI adds diagnostics for TestFlight invitations, rejected preview poster
times and metadata conflicts. The upstream review doctor can now report
unreadable subscription groups separately. Blitz keeps strict, deep readiness
checks with that opt-in disabled. The compliance patch is unchanged apart
from its versioned filename. The bundle verifier reads the new version and
commit from the build script and checks both CLI paths against the RPC ping.

## ASC 7.20.0 integration

The shared helper advances from ASC 7.15.0 to [7.20.0](https://github.com/rorkai/App-Store-Connect-CLI/releases/tag/7.20.0).
The annotated tag `353d9eb9dcf5bae2a69a9dee4fb2b6a9a3fafc34` resolves to
`9c9392238d1ad9f9c479f1a828f9280c0d106b4d`. Upstream specifies Go 1.27.0
and toolchain go1.27.5. The app and CLI share the same executable. The bundle
verifier checks both the version and the commit against the build script.
Upstream checks the selected app for numeric purchase lookups and verifies
the product and territory of price points during setup.

## ASC 7.15.0 integration

The shared helper advances from ASC 7.9.0 to 7.15.0. The official annotated
tag object `6398d0de7de24897dbd93720564ed2b9c38f6d75` resolves to commit
`736a2b2bf2465b2e5d8a1d6c600c11c5f96e2f00`. The upstream module still
specifies Go 1.27.0 and toolchain go1.27.4. The bundle verifier checks the
embedded helper against the version and commit in the helper build script.

Upstream now also returns a key ID when constructing an authenticated request.
The Blitz raw transport takes the resulting request and passes HTTP status,
headers and response body through to the app. The CLI and JSON-lines protocol
are built into the same executable. The integration retains the provider-bound
China compliance reader and the test-only stdout capture fix.

Release validation now reports one blocker for an entirely unanswered age
questionnaire. A partially completed questionnaire still identifies the
individual missing answers. The regression fixtures cover both responses.

In-app purchase setup can now reuse matching products, configure availability
and upload the review screenshot. See the [upstream release notes](https://github.com/rorkai/App-Store-Connect-CLI/releases/tag/7.15.0).

## ASC 7.9.0 integration

The shared helper advances from ASC 7.2.0 to the official 7.9.0 release.
The annotated tag object `3473e69b0a303d3bbda87a753ecc1a4d84aff333`
resolves to `73acf9fddb94c733aa63244997aab907c5cca3a9`. Bundle verification
reads the expected version and commit from the helper build script.
The upstream module continues to request Go 1.27.4.

The upstream CLI now supports Shared Location and Dating and Relationships
through metadata, the questionnaire and release validation. The old age-rating
patch has been removed. The remaining patch binds the China declaration to
the requirement verified for the selected app and preserves upstream dry-run
and read-only behavior.

The newer CLI checks app ownership even when given a version resource ID.
Blitz passes the bound app ID to the preview-localization lookup and the release
skill supplies it when reading or editing the version's age questionnaire.
The [upstream changes](https://github.com/rorkai/App-Store-Connect-CLI/compare/7.2.0...7.9.0)
also cover review recovery, screenshot replacement, TestFlight group assignment
and CLI receipts after partial writes.

On macOS 27.2.1 with Xcode 27.2 and Go 1.27.4, 1,925 top-level Go tests
passed, including the direct CLI / protocol comparison over 2,052 cases.
The Swift suite passed all 793 Swift Testing cases and both XCTest cases.
The release bundle passed strict, recursive Developer ID signature verification.
Its embedded helper passed the pin, protocol ping and direct/`cli.exec` checks.
All Store-facing tests used isolated configurations and fixtures.

## 1.0.85 build 105 — release from main

The update dialog resolves CHANGELOG.md through GitHub's default branch. It
matches the requested version in headings with or without a build number. When
multiple builds share a version, it uses the most recent entry.

## 1.0.84 build 104 — manual simulator startup

When the Simulator tab appears, Blitz checks the current CoreSimulator inventory
for the project's selected device. A running device can supply its native
framebuffer or an existing viewer window. Starting the device and opening a
viewer window require an explicit action.

## 1.0.83 build 103 — iPhone Duo screenshot capture

The native export and iPhone MCP 0.1.18-blitz.3 bind each AXe capture to the
selected simulator, its boot session and the active display's ID and UUID.
Both validate the capture receipt and PNG dimensions before returning the image.
The Simulator tab distinguishes a stopped project device from a closed preview
window. Reopening the preview is explicit. The two idle states were rendered
in German and English. All 737 Swift tests, 30 iPhone MCP tests and 45 installer,
packaging and Node runtime tests passed.

## 1.0.82 build 102 — simulator hinge control via AXe

The app and the macOS MCP can operate the selected project simulator by UDID
with a compatible local AXe. The Device Hub path remains available with
Accessibility permission. A failed direct move is reported to the caller
without sending a second command.

All 730 Swift tests and nine release metadata tests passed. On a temporary
iPhone Duo running iOS 27.2, the shared Swift handler using AXe 2.1.1 returned
confirmed results for all three positions. Separate AXe hinge and display
queries agreed: closed 0° on the outer display, tabletop 90° mechanical
(94.6° sensed) on the inner display, and open 180° on the inner display.
The bundled ASC 7.2.0 helper passed its source, protocol and CLI checks.
Apple notarized the disk image and Gatekeeper accepted both image and app.
DMG SHA-256: `8d16a6721737ee578f062390e69e76fb2fde8248e2cae47a4861f242490d8b9c`.

## 1.0.81 build 101 — project simulator instructions on import

Blitz installs the project simulator skill in both Codex and Claude Code skill
directories and links it from the project's instructions. Import from the UI
or the macOS MCP completes the local setup before reporting success. Reimport
preserves project-authored instructions. Startup also updates registered projects.

All 726 Swift tests passed, including immediate availability after import and
repeat imports. The ASC 7.2.0 helper passed its Go, protocol and direct CLI checks.
The iPhone MCP passed 22 Node and seven Python tests. The package and installer
checks passed with the pinned Node and npm versions. Apple accepted the notarization
and Gatekeeper accepted the stapled Apple Silicon DMG and its app.
The DMG SHA-256 is `e14dfa1addcd8fcf23ca59f0651f57d2e07b4c4501078f3ff82418b0f73e21e9`.

## 1.0.80 build 100 — simulator controls and iPhone Duo

Projects can select an installed iPhone or iPad simulator. Duo previews, touch
input and full-resolution screenshots follow the active display. The native MCP
can change the fold position of the selected project device. The bundled iPhone
MCP is 0.1.18-blitz.2. Store screenshot sets accept the native inner and outer
sizes in either orientation. The three fold positions were exercised on a
dedicated iOS 27.2 simulator, including a tap on the far side of the open display.

All 723 Swift tests passed, as did 22 Node and seven Python iPhone MCP tests,
17 installer tests, 13 packaging tests and nine release metadata tests. Both
the stapled Apple Silicon DMG and its app passed Gatekeeper assessment.
The DMG SHA-256 is `d554ec9bb48e878e54eac154d05483911d8c92e8c3baa81c5c7c8d44d4730f4f`.

## 1.0.80 build 99 — dashboard platform groups and sorting

The Apple Silicon DMG packages the dashboard changes tested in builds 95–98.
The release passed 714 Swift tests. The dashboard was also checked in German
and English, at narrow and wide window sizes, in both light and dark mode.
Apple accepted notarization submission `afd629ee-f0ba-4868-9624-989f0cc7b2be`.
Gatekeeper accepted both the stapled DMG and its bundled application.
The final DMG SHA-256 is
`a315cca9a83a70077344276acc1e80ebfadcaafd2be9b73ab045cd5323cc2714`.

## 1.0.79 build 94 — regular release with ASC 7.2.0

The reviewed ASC update in PR #3 was explicitly approved and merged. This release
advances the app version/build to 1.0.79 (94), updates the public packaging notes
and corrects the README's Go toolchain prerequisite to 1.27.4. It also includes
the previously local 1.0.76–1.0.78 authentication and review-flow corrections.
The identical application/adapter source already passed 700 Swift tests, 1,563
top-level Go tests and the full 2,015-case CLI comparison. Release metadata,
signed packaging and notarization were verified separately. All nine release
metadata tests pass. Apple accepted notarization `90ac107c-14e0-4595-babd-49840e531e8e`;
ticket stapling/validation, strict/deep signatures, and Gatekeeper assessment
of both DMG and its read-only mounted app pass. Final DMG SHA-256:
`2291f479b4a4737cf303b71b540bc080fd13b6f677dbde54a2c82af797deffb3`.
The installed app is replaced from this verified artifact with a rollback copy.

## ASC 7.2.0 integration validation

The shared app/CLI helper advances from official ASC 6.6.1
(`d8ccc609bb0bcb3a4fd169c5fee388d5ba02018b`) to stable 7.2.0
(`1bf81d53a6cd04e7364bee6e2f15a85ba52ac463`). GitHub release metadata,
the annotated tag `a55f0afd068405860ab2c12f1537ec610643d476` and its
peeled commit agree. The source submodule remains unmodified. The app version
and build number remained unchanged during the initial update preparation.

ASC 7 moves readiness checks to explicit command dependencies and changes
internal session-cache and HTTP-client signatures. The small Blitz overlay now
uses these interfaces while retaining provider/team verification, cache
compare-and-swap, and raw HTTP status/header/body semantics. The full CLI tree
still runs through the same upstream entry point as direct terminal commands.
Inherited token commands and web-session brokers are removed from the app's
daemon environment so they cannot override the selected account. Explicit
terminal configuration is unchanged. The existing environment regression first
failed for all three new overrides, then passed with the filter. Offline tests
also exclude inherited account and broker configuration.

Release notes for 7.0.0, 7.1.0 and 7.2.0 were reviewed. Relevant improvements
include unreleased app-information selection, initial-release metadata handling,
review diagnostics, TestFlight tester/group handling and territory-specific IAP
pricing. The existing Xcode Cloud stdout test workaround is still required;
both upstream helper bodies were rechecked, and only a temporary Go test overlay
is used. Optional FIDO2 support remains outside this helper build.

The upstream module declares Go 1.27.0 with toolchain Go 1.27.4. The official
Go 1.27.4 darwin/arm64 archive was installed only under this project's work area
and verified against go.dev's SHA-256:
`91a44a2b8a716600ad94a4f143e156116620db8828086a6e3602291be9bd0bb4`.
Validation on macOS 27.2.1 / Xcode 27.2 / Swift 6.4.2 / Go 1.27.4:
- Isolated `scripts/test-asc-helper.sh` passes: 1,563 top-level Go tests,
  including the full 2,015-case CLI comparison; transport, readiness, session
  import and protocol/version/`cli.exec` checks pass. No tests were skipped.
- `swift test --build-system native --jobs 4` passes all 700 tests in 14 suites,
  with `BLITZ_TEST_ASCD` pointing to the new helper. The real parser regression
  uses fictional cookies and a temporary cache.
- Independent source/integration review found no remaining actionable defect.
- `BLITZ_SWIFT_BUILD_SYSTEM=native BLITZ_BUILD_JOBS=4 bash scripts/bundle.sh release`
  passes with `BLITZ_ASCD_PATH` pointing to the newly built helper. The unchanged
  iPhone MCP archive was reused after checksum/lock/toolchain/pin verification.
- Strict/deep `codesign` verification passes for the Apple Silicon Developer ID
  bundle; the helper inside that signed bundle also passes the isolated protocol
  and CLI checks. No UI or device run was needed for this adapter-only update.

The initial update preparation performed no Store mutation, device test, app
installation, release publication, merge or global Codex/Blitz configuration
change. The subsequent 1.0.79 publication and local installation were explicitly
authorized separately.

## 1.0.78 build 93 — explicit review resolution and resubmission

Current review/submission/item state is independent of a historical acknowledged
operation or Resolution Center reply. The UI and MCP expose a factual next step,
keep undated drafts, reject ambiguous or inconsistent evidence, and discard stale
concurrent refreshes. Review pages fetch all pages with scope-preserving links.
One overview action opens the preview; a separate confirmation performs writes.
The progress card precedes long historical review notes.

Read-only `prepare-resubmission` can explicitly plan `resolveRejectedItems` for
verified corrections. Its fresh digest binds the exact rejected item IDs and the
original app, build, release mode, submission and complete product selection.
Confirmed submit resolves only those items, rechecks their states/content and
resubmits the same review. Accepted siblings remain unchanged. Real ASC lifecycle
findings are normalized only with matching, current, bound evidence; unrelated
readiness issues remain blocking. Original journals are preserved. Applied
resolution timeouts can continue the same child after a verified read; uncertain
final sends never replay. CLI success requires consistent current Apple evidence,
and authorization flags reject non-Boolean JSON values. Bundled skills and routing
explain reply, item resolution and final send separately.

Validation: 700 Swift tests in 14 suites, isolated ASC/helper/CLI/session tests,
nine localization regressions plus the 1,357-key DE/EN audit, nine release metadata
checks and skill validation pass. Independent protocol/state/recovery review is
clear. Forty offscreen production status-component renders cover DE/EN, light/dark
appearance, 340/680-point width, rejection with reply, prepared resubmission,
confirmed queue, incomplete data and conflicting states. The native Release bundle and strict/deep Developer ID signature verification
also pass. No real Store mutation or actual resubmission was used as a test.
Public release/tag/DMG publication is not part of this local correction.

## 1.0.77 build 92 — complete App Review communication

App-wide Resolution Center messages remain visible when the reviewer supplies no
English version marker. Explicit Apple version relationships take precedence;
ambiguous or absent version/platform links appear in a separate conversation
section and MCP result, without inventing a version or submission ID. Reviewer
messages and developer replies retain their actual actor roles. Informational or
multi-version threads do not create assumed version-rejection events or headers.

Existing projections migrate from the unchanged raw archive. Failed legacy
migration retains content but discards unverified target claims. Strict page
parsing and pagination failures remain errors; failed refreshes preserve cached
messages and do not establish a successful-fetch timestamp. The native request
uses the app-wide version relationship query supported by the pinned ASC client.

Validation: 670 Swift tests in 13 suites pass, including archive migration,
missing/ambiguous version markers, exact platform identity, actor preservation,
malformed-page failures and unchanged release guards. All isolated ASC/helper,
CLI-validation and session tests pass. Nine localization regressions plus the
1,332-key DE/EN audit, nine release-metadata checks and the native Release bundle
with strict/deep Developer ID verification pass. Independent review is clear.
The real feedback component was rendered offscreen at 340/680 points in DE/EN,
light/dark appearance, including cached-data errors, expired authentication,
empty results and unknown senders. Live UI automation was unavailable; no Apple
mutation or new login was performed. No public release/tag is part of this fix.

## 1.0.76 build 91 — Apple sign-in recovery

The sign-in browser has a native 30-second navigation deadline armed before the
initial load and the Developer Portal handoff. Missing JavaScript/cookie callbacks
are bounded separately. A stalled load or terminated WebContent process stops
validation and offers a reload; progress no longer obscures Apple's page.
Cancellation and navigation identity discard stale callbacks before they can
update a replacement window or capture a session.

Reload retains the same app-scoped persistent cookie store. Only the explicit
account-switch action selects a fresh store, while cleanup targets the previous
store without waiting for its callback. Existing installs retain their original
store identity. Native/CLI authentication and release checks are unchanged.

Validation: 654 Swift tests in 12 suites, including 20 targeted authentication and
recovery tests, pass. Nine localization regressions and the complete 1,319-key
DE/EN catalog audit, nine release-metadata checks and the native signed Release
bundle pass. Offline previews built from the production coordinator confirm
navigation timeout/failure followed by successful reload, usable input after a
stalled secondary resource, and readable controls/messages in German/English,
light/dark appearance at the actual 560-point dialog width. Fixture differences
are local pages, volatile storage and a shortened two-second deadline. No real
Apple login, cookie capture, Store write or public release is used for validation.

## 1.0.75 build 90 — regular public release

Promotes the guarded resubmission correction from build 89 to a distinct public
version. The release is distributed as a Developer ID-signed, notarized Apple
Silicon DMG, with no prerelease flag. README, changelog and installation wording
now describe the regular release and manual DMG update path. The existing
ZIP/PKG updater is unchanged and does not install this DMG.

The correction's app/build identity checks, exact review-item selection,
historical journal and uncertain-write recovery remain unchanged. This release
does not install itself locally or submit any app to App Store Connect.

Validation: 641 Swift tests in 12 suites, nine release-metadata checks and nine
localization regressions plus the complete 1,314-key catalog audit pass. The
release metadata and publication instructions received an independent review.

## 1.0.74 build 89 — resubmission after review corrections

The guarded release workflow distinguishes the original acknowledged submission
from Apple's current review state. An explicit resubmission preparation preserves
the old journal and binds a fresh content digest to the same app/build and exact
purchase/subscription selection. It accepts only an existing review whose selected
items have all been updated to ready for review. The final guarded send reuses
that review and never creates or adds items. Unknown final-send outcomes remain
read-only reconciliation cases; ordinary unsubmitted-draft recovery is unchanged.

Validation: all 641 Swift tests in 12 suites pass, including the targeted
69-test release workflow run. Nine release-metadata checks, the DE/EN localization
audit and an independent state/identity/retry review pass. The native Release
bundle and installed build 89 pass deep/strict Developer ID signature verification.
The bundled CLI exposes the separate preparation command. The existing pinned
Go 1.27.3 toolchain supplied dependency notices; no toolchain was installed.
No public Blitz release or tag is part of this correction.

## 1.0.74 build 88 — German and English interface

The maintained source now includes complete German/English interface catalogs.
Settings → General → Language offers Automatic (macOS), Deutsch and English.
Automatic follows ordered supported macOS language preferences and falls back to
English. Selection applies at the next app launch, including native menus and
file panels; changing it never recreates terminal sessions. Preferences stay in
Blitz Neo's own domain. Store content, identity/protocol values, terminal output,
unknown Apple states and original external diagnostics are not translated.

All explicitly localized messages are audited against both catalogs, including
interpolation parity and shared wording. User interpolations are inserted as data,
not interpreted as format strings. Dashboard platform summaries now cache stable
codes and translate at display time, with compatibility for old cached labels.
See [localization maintenance](docs/localization.md) for adding text and checks.

Validation: 634 Swift tests in 12 suites, nine localization-audit regression
tests, the source/catalog audit (1,314 keys, no missing translations or token
mismatches), nine release-metadata checks, native release bundle and strict/deep
Developer ID signature verification passed. Independent reviews found and fixed
the cached-language issue and confirmed stable identities and release guards.
Installed build 88 was checked with automatic German, explicit English after
relaunch (including native menus), and return to automatic German. Settings,
overview, version-draft dialog, app information, screenshots, monetization,
TestFlight and analytics were inspected with the side terminal; original German
and Korean Store content remained unchanged. Isolated real-component previews
verified DE/EN long messages at 440 points in light/dark appearance. Test terminal
and preview apps were closed; the installed app remains on Automatic (macOS).
No Store mutations, public release/tag or paid cloud CI are part of this update.

## 1.0.74 build 87 — German application interface

Dashboard, navigation, menus, app information, review, screenshots, TestFlight,
analytics, reviews, simulator controls, terminal controls and onboarding now use
German interface text. Dialog actions, empty/loading states, accessibility labels,
tooltips and locally generated setup/error messages follow the same terminology.
The application bundle declares German for native macOS menus and file panels;
permission explanations are German as well. German known-state labels retain the
distinction between Apple's approval and confirmed Store availability.

Display helpers translate only system-owned fields and values. App identities,
Apple status codes, stored navigation values, release field keys, locale tags and
user-authored Store content remain unchanged. Unknown Apple statuses and external
Apple/CLI diagnostics keep their original content. Product-readiness tooltips
explain the workflow without displaying internal skill/API instructions; those
instructions remain available to agents. Embedded demonstration recordings retain
their original footage. No account, Store record or release operation is changed.

Validation: all 627 Swift tests in 12 suites and nine release-metadata checks pass.
New regressions protect user-authored values that resemble system labels, unknown
Apple states and stable navigation/readiness keys. Independent review finds no
change to identity, approval or submission behavior. The native Release bundle
passes deep/strict codesign verification and is installed under Applications.
Rendered checks cover the Dashboard, overview, app information, screenshots,
review, TestFlight builds/groups/beta information, analytics, feedback and settings
with the side terminal open. System menus also display German. Isolated genuine
UI components with synthetic data cover unknown states and loading/error layouts
in narrow dark appearance. This exposed and fixed truncated error actions; they
now wrap below the explanation. Embedded onboarding and live approval dialogs
were reviewed in source, without resetting accounts or triggering a Store action.

## 1.0.74 build 86 — consistent release and utility dialogs

Version drafts, release handoffs and submission previews now use the same
headings, field labels and spacing as project setup. Short dialogs fit their
content; long content scrolls above a fixed action row. The handoff button explicitly says it copies an assignment;
opening the dialog does not start an agent or submit a release. Version state
and Store availability remain distinct, while repeated status labels are removed.

Apple sign-in places account actions below the browser rather than squeezing
them into the header. Blitz update cards provide one dismissal action and retain
complete, scrollable error details. Icon generation and screenshot previews use
the same dialog hierarchy. Purchase/subscription forms keep visible labels after
entry and identify their creation and individual submission actions. The obsolete
first-purchase website-only notice now explains the supported joint CLI/MCP flow.
Monetization no longer repeats the release-target picker above its version bar.
The navigation entry is now “Monetarisierung”; pricing, purchase/subscription
forms, confirmation dialogs, product statuses and progress messages are German.
Apple enum values, product identifiers, prices and Store-localization selection
are unchanged. The product type uses a menu so translated labels fit narrow panes.

Identity, authentication, draft creation, build selection, readiness and submission
logic remain unchanged. All 625 Swift tests pass. Independent reviews cover
rendering branches and preserved target, build and session handling. The native
Release bundle is signed and verified with deep/strict codesign. Rendered checks
cover drafts, handoffs, submission status, icon and screenshot previews and the
product form, including an open side terminal. Long updater notes/errors and
Apple sign-in chrome are checked in isolated previews with no-op services, in
light/dark appearances. This does not test a live login or updater transaction;
no Store creation, upload, submission or product mutation is used for validation.

## 1.0.74 build 85 — consistent import and app setup dialogs

Project import, local creation, release-target setup, Store identity registration
and the API-connection form now share headings, persistent field labels, spacing
and German action wording. Controls keep accessible names while their redundant
visual labels are hidden. The registration form no longer repeats the same
Bundle-ID as a second preview. File selection and saving credentials are separate
actions, and long forms scroll without losing their footer actions.

The import picker includes the actual selected saved identity even when it is
absent from the current project sources, avoiding an incorrect displayed ID after
switching targets. A valid selection cannot be cleared through a placeholder.
Release-target details keep long Bundle-IDs fully readable and selectable.
Local project actions in the Dashboard and File menu use matching wording;
Store creation remains a separate, explicitly confirmed operation.

An interactive check exposed a pre-existing freeze when typing an absolute path:
each keystroke could recursively scan the filesystem starting at `/`. Detection
now runs only after explicit path confirmation or folder selection. Editing a
path invalidates the old result and disables import; Return in the path field
checks the folder without importing. Invalid/root paths fail before traversal.

Validation: 625 Swift tests pass. Independent code reviews cover the setup views
and path/identity handling. The signed native Release bundle is verified with
deep/strict codesign. UI checks cover local creation, Store setup with a side
terminal, release-target details, import typing/Return/folder selection, invalid
paths and a saved target absent from the discovered IDs. No project import or
Apple mutation is performed; fixture and existing project identity files remain
unchanged. Credential and post-registration presentation is reviewed in source;
the existing sign-in is preserved and no live registration is used for testing.

## 1.0.74 build 84 — clearer app identity selection

The Bundle-ID selector shows a single labeled identity. A sole value is readable
and selectable as text; multiple app identities use an unlabeled picker under
the same heading. Detected and previously saved values have distinct captions.
Manual entry is explicit, with no hidden override or fallback when the field is
blank; returning to the project selection clears it. Refresh does not auto-apply
an ASC match while a manual identity is being edited. Project/target changes
reset the manual mode.

German copy distinguishes using a local identity from opening the separate new
app setup. The repeated current-ID warning and stale guidance about selecting
test/extension identities are removed. Actions wrap in narrow panes. All 625
existing Swift tests pass; this presentation change adds no Apple mutation.
The signed release bundle was installed and checked in the UI, including blank
manual input, entering a value, and returning to the unchanged project identity.

## 1.0.74 build 83 — modern Xcode project identities

Import and release-target discovery now share an application-target reader for
both `project.pbxproj` and Xcode's JSON5 `project.xcproj`. Unit tests, UI tests,
frameworks, extensions and orphaned legacy target objects cannot supply the app
identity. Exact bundle-ID case, target/configuration membership and project-level
inheritance are preserved. A concrete app-linked Info.plist can supply a missing
ID; an unrelated plist or unresolved build variable cannot override the target.
Ambiguous app targets still require explicit selection. External xcconfig and
SDK/architecture-dependent identities are not guessed.

Build/signing target selection and transactional bundle-ID editing also accept
the modern format. Narrow source-range edits preserve comments and unrelated
targets; failed metadata writes restore the actual project file unless Xcode
changed it concurrently. Xcode's new-format unconditional settings take precedence
over sibling configuration entries. A single-configuration change therefore
expands an unconditional value into explicit configuration values, retaining the
previous effective values for all unselected configurations.

Validation: 625 Swift tests pass, including old/new-format discovery, exact case,
app/test separation, inheritance, multiple apps, malformed/ambiguous input,
conditional settings and transactional rollback. All 48 offline app-creation,
auth-recovery and migration checks and nine release-metadata checks pass. The
unchanged ASC 6.6.1 helper passes isolated protocol/CLI verification. Read-only
scans cover 16 registered projects, and a real modern project's identity matches
Xcode's resolved Release settings. Xcode independently verifies a temporary copy's
Release-only edit while Debug retains its original identity. No live app project
or Apple Store record is changed by these integration checks. The signed native
Release bundle passes deep/strict signature and macOS 14 deployment verification.
A public release and notarization are separate from this local maintenance build.

## 1.0.73 build 82 — public preview packaging

The first public preview uses a signed drag-and-drop DMG. It does not run the
legacy PKG scripts, switch Xcode, accept Xcode licenses or download simulator
runtimes. Per-project simulator selection remains unchanged. Native ASC and
macOS MCP/CLI provisioning still happens on app launch; optional iPhone MCP/idb
setup on a fresh Mac remains separate. The existing installed app is not changed
by the packaging command.

The public-distribution audit found that CGO had inherited macOS 27.2 for the
ASC executable even though the app declares macOS 14.0. The helper build now
passes explicit deployment flags, and both bundling and public packaging reject
any native component newer than the central deployment target. The binary is
rebuilt with a macOS 14.0 load command. This is a binary compatibility check,
not a claim of a completed runtime test on every older supported macOS version.

The app now includes the original SwiftTerm license, the exact Go runtime
license and notices for all 74 Go modules linked into ASC. Collection uses
local build sources only and fails if a required license is missing.
`npm run release` now prepares the DMG; the obsolete command that bumped,
committed and pushed tags to upstream `origin master` has been removed.
README, contribution guidance and public release instructions describe this
fork, the download and its prerequisites. GitHub source hosting stays public;
the description/homepage are corrected and Issues are enabled.

Validation: 600 Swift tests, nine release metadata regressions, four ASC test
overlay checks, ASC API/helper/validation tests (including the full CLI-surface
comparison), targeted web-session tests and isolated protocol/CLI smoke checks
pass locally. No live Store submission or device operation is used as a test.
Apple accepted notarization of the signed DMG. The attached ticket validates
with Apple's stapler, and Gatekeeper accepts it as Notarized Developer ID.
ASC's post-staple identity check reported a conservative artifact-change error;
the native independent validations confirm the ticket without repeating the
mutation. Build/runtime checks ran on macOS 27.2.1; a clean Mac and macOS 14
runtime test remain outside this preview's completed verification.

## 1.0.73 build 81 — selected purchases ready for joint review

ASC reports `READY_TO_SUBMIT` as a generic IAP readiness warning. The joint
release validator now recognizes that expected status only for an explicitly
selected IAP with fresh, complete catalog, metadata, review-image, price and
availability evidence. Warning ID, severity, resource type/ID, state field and
status message must all match. Unselected products, unknown or changed statuses,
incomplete evidence and all unrelated findings remain blocking. This adds no
Store write and does not change protected content or an existing operation's
digest; the same prepared operation can be revalidated.

Validation: 69 focused release tests and all 600 Swift tests in 11 suites pass
with the native build engine. Regressions cover the selected ready case, foreign
and unselected IDs, malformed findings, fresh nonready states and missing
metadata, media or prices. The signed native Release build passes deep/strict
verification and is installed as build 81 under Applications; build 80 is kept
for rollback. This remains a local maintenance build, not a public release.

## 1.0.73 build 80 — stable review screenshot fingerprints

A real joint-release preparation exposed Apple's rotating IAP review-screenshot
`assetToken`: successive reads changed the token while resource ID, source
checksum, file size, other attributes and all prices remained unchanged. The
fingerprint now excludes that token only when a nonempty source checksum exists.
Checksum, resource and size changes remain protected; assets without a usable
checksum keep their token identity and fail readiness if no identity is present.
No submission, recovery, ownership or exact-product-selection guard is bypassed.

Validation: 59 focused release tests and all 596 Swift tests in 11 suites pass
using the documented native build system. New parameterized regressions cover
IAP/subscription screenshots, token rotation, real replacement, and missing,
empty or whitespace checksums. ASC, Node/npm and product-selection scope are
unchanged. This is a local maintenance build, not a public Blitz release.
The signed Release bundle passes deep/strict verification and is installed
as build 80 under Applications. Build 79 is retained under `.build/rollback/`;
startup and the read-only release-target command pass with the replacement.

## 1.0.73 — joint app and commerce review

The shared release backend now accepts an explicit set of IAP, subscription and
subscription-group metadata versions through CLI and MCP `reviewItems`. The
account/app/platform/build binding, selected resource versions and protected
product metadata, review media, pricing and availability participate in the
immutable preparation. Product discovery never implicitly selects every pending
product. The public version APIs replace the former Iris attachment guidance.

Fresh validation checks product ownership, complete version histories, group
requirements and uploaded assets. Only the exact legacy first-of-type attachment
findings can be replaced by verified evidence for the prepared selection; other
blockers and unknown findings remain. Product lifecycle transitions are separate
from protected content. Final verification also checks current media readiness.

One journaled draft contains the app and exact selected product set. Every item
boundary and confirmed ID is durable. Recovery adds only missing authorized
items to the known draft; unknown item writes require reconciliation and an
uncertain final submit is never replayed. Extra, foreign, missing or replaced
items prevent submission. Existing app-only journals remain compatible, and the
manual app-only preview cannot silently replace a prepared joint selection.

The release and commerce-selection skills, CLI help, MCP schema, project routing
and handoff templates describe the same flow. Startup synchronizes both managed
skills for registered projects; upstream skill refresh cannot overwrite them.
The Overview now offers selection guidance for both initial and later releases,
without private web-session attachment polling.

Validation: all 594 Swift tests pass, including synthetic end-to-end joint
submissions, each product-write interruption, lost replies, altered content and
item identity, unknown final outcomes, legacy journals, CLI/MCP input validation
and managed skill distribution. No real Store submission or mutation is used
for these tests. ASC remains at 6.6.1 and Node/npm pins remain unchanged.
The signed native arm64 bundle passes deep/strict verification and is installed
as build 79 under Applications. The installed MCP reports 1.0.73 with 44 tools;
its product-selection schema, read-only state and CLI/MCP rejection of retargeting
were checked. Both skills match the bundle in 56 copies across 14 registered
projects. Dashboard and Overview were inspected in the running app; build 78 is
retained for rollback. No paid GitHub workflow or global configuration change.

## 1.0.72 — truthful settings and integration status

Settings now distinguish the local MCP listener from agent configuration. Manual
setup follows the selected agent; existing global entries are never duplicated
or rewritten. Codex tool selection is identified separately from approvals.
The misleading external-ASC toggle is replaced by installation status for ASC
and the Blitz Neo release CLI, with exact command copying. Optional shell setup
remains available separately and can be repaired or removed.

The unused cursor/size and automatic-tab-navigation controls are removed from
the UI; stored legacy fields are retained for compatibility. Terminal selection,
Codex resume and effective action permissions remain. Claude permission updates
now support both directions and preserve unrelated settings. The API-key removal
label explicitly distinguishes it from the separate Apple web session.

The update check now explains absent public fork releases, missing installation
assets and network/API failures instead of silently returning to idle. Check
errors no longer open a blocking installation overlay; update labels are German.

Validation: all 560 Swift tests pass, including 20 added regressions. The signed
native arm64 release build and strict bundle signature verification pass. The
installed MCP reports 1.0.72 with 44 tools; a read-only app-state request and ASC
6.6.1 version/protocol probes pass. All four Settings sections were checked in
the installed app, including half-width layout and the absent-public-release
message. No Store mutations, authentication changes or GitHub Actions runs.
Build 78 is installed; build 77 is retained for rollback. Global Codex MCP
configuration and the user's existing permission choices remain unchanged.

## 1.0.71 — centrally pinned Node LTS and locked MCP packaging

`config/node-toolchain.json` now defines the tested Node 26.13.1/npm 12.2.2 pair
and official archive checksums. Local builds, GitHub setup and the bundled
installer consume it directly. A matching system installation can build Blitz;
the installed iPhone MCP continues to use its own private runtime. Neither path
silently follows a moving `current` or `latest` alias. ASC's documentation website
retains its independent upstream Node configuration.

The maintained packer includes npm 12's omitted `package-lock.json` from the
verified source and normalizes archive metadata. This private application archive
uses `npm ci`; it does not depend on the removed shrinkwrap installation behavior.
It rejects unsafe archive members,
unexpected locks and mismatched source/toolchain provenance. Installation uses
the locked dependency tree, enables only the required native module build and
checks both native loading and the MCP initialization/EOF exchange.

Node, npm and the MCP are prepared and validated together before an atomic runtime
exchange. The previous complete runtime remains available for rollback; failed
downloads, checksums, builds or initialization preserve it. Installation locks
prevent concurrent changes, and a healthy matching installation is verified
without being downloaded again. A damaged installation is rebuilt in staging.
See `docs/node-toolchain.md` for the toolchain update procedure.

Validation (2026-11-12): all 540 Swift tests, the ASC protocol/full CLI comparison
and auth regressions, 43 creation/recovery checks, five app-migration checks,
three IDB installer checks and four ASC test-overlay checks pass. Node-specific
validation includes 13 archive checks (with real offline npm 12 `ci`), 17 MCP
installer checks and 15 runtime/resolver checks. The real Node 26 build passes
18 MCP JavaScript and seven HID Python tests. Independent reviews covered the
installer transactions, archive contract and central CI/build integration.

A complete isolated runtime installation, reuse through the bundled installer,
and installation at the real private runtime all pass with macOS's Python 3.9.
Version 1.0.71/build 77 is installed under Applications with the existing Developer
ID requirement; build 76 and the old private runtime are retained for rollback.
The UI reports build 77. The installed native module/MCP initialization and
strict/deep codesign checks pass. CI YAML and shell syntax were checked locally;
no cloud workflow or Store mutation was run. ASC remains at 6.6.1.

## 1.0.70 — resumable review drafts and shared web authentication

Review submission now treats `READY_FOR_REVIEW` as the expected state after adding
the version item, separately from the UI's metadata-editing rules. Active review
drafts take precedence over dated, historical `COMPLETE` submissions. Each write
boundary and confirmed resource identity is journaled; sanitized phase/error
diagnostics distinguish an Apple rejection from an unverified response.

Read-only status can identify an unambiguous `resumableSubmissionId`. The explicit
`submit` continuation supplies that exact `resumeSubmissionId` with the original
operation and confirmation digest. It checks identity, prepared content, build,
release mode and fresh readiness again and sends only the existing draft. An
uncertain final submit cannot be replayed. Legacy journals and confirmation
digests remain intact; volatile App Info state transitions are handled separately
from substantive metadata changes. CLI, MCP and the bundled release skill share
this path; no direct-submit fallback or journal reset is introduced.

Browser authentication now uses `web.session.import` with isolated validation and
atomic compare-and-swap against the canonical ASC cache. Existing equally capable
or stronger valid CLI sessions remain intact, including their Developer Portal
cookies and provider/team binding. Provider/account conflicts, concurrent login
changes and unverifiable current sessions prevent replacement. The native browser
retains its own session and legacy-script export without rewriting the shared ASC
Keychain cache at startup. Developer Portal capability is reported separately;
`asc_web_auth` can request it explicitly for a diagnosed Portal-login gap.

Validation (2026-11-12): 540 Swift tests, 43 offline creation/recovery Python
checks, the ASC package and full helper/CLI compatibility comparison pass. The
session-import/provider/cookie regressions and four test-overlay generator checks
pass with isolated configuration and no account access. A final focused legacy
recovery regression also confirms that the evidence assertion is required.
Independent reviews covered release recovery, authentication and CLI/MCP/skill
contracts. The signed native release includes 18 iPhone MCP JavaScript and seven
HID Python checks and passes strict/deep codesign verification.

Version 1.0.70/build 76 is installed under Applications with the same Developer ID
requirement; build 75 is retained for rollback. The running UI reports build 76,
and the shared ASC helper matches the signed bundled helper byte-for-byte.
Installed read-only status recognizes the existing EntryCheck Mobile 1.2.0/build 8
draft as resumable, in READY_FOR_REVIEW, preserving the original operation,
target, content and confirmation digests and automatic release mode. No final
submission was performed. Fresh installed validation reports ready with zero
blockers, warnings or unverified checks, including current Business agreements
and the exact Developer Portal team license. Browser sign-in was tested offline rather than opening
a live login flow that could modify the working session.

ASC remains pinned to 6.6.1. No Store upload, submission, agreement acceptance,
global tool configuration or cloud workflow is part of this maintenance check.

## 1.0.69 — platform-specific release targets and readiness corrections

Projects can now hold explicit iOS and macOS release targets. Each target keeps
its exact bundle ID, platform, build scheme/configuration/destination and verified
Store binding. A shared Store record retains the same app ID, bundle ID and SKU;
separate records retain separate identities. Existing records are not merged.
Native macOS and Mac Catalyst destinations are distinguished; an unresolved
Xcode identity must be supplied explicitly instead of borrowing another target's
bundle ID. Existing single-target projects continue to work without migration.

The target picker, import/setup flow, dashboard links, forms, screenshots,
TestFlight builds, caches and in-flight write checks use the selected target.
Adding or verifying a local binding does not create or submit anything at Apple.
The CLI adds `release targets`; multi-target preparation requires an explicit
`releaseTargetId`. Operations freeze that identity, and signed profiles are scoped
to account, platform and bundle ID. Both managed skills explain shared versus
separate records and independent platform releases.

Readiness now determines first publication from complete, fresh platform history,
not a hard-coded version number. This removes the spurious first-release
What's New warning for versions such as 1.2.0 while retaining changelog checks for
actual updates. The read-only `release.readiness` helper uses one app/provider-bound
web session and reports Business agreements separately from the Developer Program
license. A fresh, unambiguous Developer Portal team match is required; unrelated
single-team or prefix fallbacks cannot provide a false positive. Unknown evidence
stays blocked with a specific diagnostic and recovery guidance. Real Apple errors,
changed content, incorrect builds and uncertain submissions remain blocked.

Validation (2026-11-11): 517 Swift tests, 43 offline creation/recovery Python
checks, the full ASC package, helper/CLI compatibility, validate and exact-team
regressions pass. The ASC upstream Xcode Cloud output test had a synchronous-pipe
deadlock on this Mac; a drift-checked, test-only Go overlay reuses its existing
concurrent capture helper. Four generator regressions pass; no production ASC
source is changed by that workaround.

The signed native release passes, including 18 iPhone MCP JavaScript tests, seven
HID Python tests and six atomic installer checks. A global npm 12 upgrade exposed
both a skipped native addon build and omitted shrinkwrap in its tarball. Packaging
now selects the existing supported Blitz Node 22/npm 10 runtime, keeps the exact
native-addon lifecycle policy, verifies the binding, and rejects incompatible
packaging tools. The startup test reports early process failures directly.

Live read-only verification of EntryCheck Mobile 1.2.0/build 8 confirms that
What's New is not applicable to this first publication and both Business
agreements are active. Developer Program license evidence remains unverified
because its Portal team could not be unambiguously bound; this is reported
separately, without mislabeling the Business contracts or suppressing the unknown.
No app was created, uploaded or submitted during verification.

ASC remains pinned to 6.6.1. No cloud workflow or global npm configuration changed.

Version 1.0.69/build 75 is installed under Applications with the existing
Developer ID requirement; build 74 is retained for rollback. The installed target
menu, both Store-binding modes, macOS/iOS overview and Mac-only TestFlight list
were inspected without saving project targets or changing Apple records. Two
remaining iOS-only web links now open the selected app's neutral Store page.
The installed CLI exposes `targets` and resolves the existing EntryCheck project
correctly. Startup synchronizes all 28 routing prefixes and 56 skill copies across
14 registered projects. Opening a project can also apply the pre-existing exact
legacy TestFlight-example migration; authored project content is otherwise kept.

## 1.0.68 — project shortcuts for updates and app creation

Registered app projects now receive a small managed prefix in `AGENTS.md` and
`CLAUDE.md`, and in `AGENTS.override.md` when present. It routes an explicit
"Update einreichen" request to the `blitz-release` skill and the Blitz Neo CLI,
including the project's preparation, tests, exact build/upload and guarded final
submission. Automatic publication after approval is the default unless the user
or an explicit release policy specifies otherwise. Preparation-only requests stop
without submission or an unsolicited request to publish.

"App im App Store neu erstellen" routes separately to `asc-app-create-ui`. It
checks for an existing app first, respects intentional Debug/Release identity
differences and uses Blitz's confirmed creation operation. It creates only the
app record, without uploading or submitting the first version. Stored routing
instructions alone never start a release or create an app.

The prefix takes precedence over obsolete generic submission examples while
preserving authored project rules. Placing it first also keeps it discoverable
in very large instruction documents. Updates are idempotent, replace only the
marked section and reject malformed markers or instruction-file symlinks.
Startup installs both managed skills and the routing locally for registered
projects; project setup installs the routing for newly created/imported apps.

Validation (2026-11-11): all 479 Swift tests pass, including prefix preservation,
idempotence, imported project aliases, overrides, malformed markers and instruction
symlinks. A deterministic concurrent-save regression verifies that a changed file
displaced during the final atomic exchange is retained at a reported conflict
path instead of deleted. Independent behavioral review covers the two short
requests, preparation-only scope, existing records and uncertain submissions.
Skill YAML/name/description validation passed via Ruby's YAML parser; the bundled
Python validator could not run because PyYAML is unavailable. No global Python
package was installed.

The signed native release, strict/deep Developer ID verification and unchanged
ASC 6.6.1 helper contract pass. Build 74 is installed under Applications with
build 73 retained for rollback. The installed UI and MCP handshake report 1.0.68.
Post-startup verification found all 28 instruction files across 14 registered
projects have exactly the new prefix plus their original bytes. All 56 copies of
the two managed skills match source, the creation scripts are unchanged and no
conflict files were produced. No app was created, uploaded or submitted at Apple;
no cloud workflow was run. Unrelated project changes were not committed.

## 1.0.67 — releases from the existing development chat

Creation and release dialogs now offer a copyable handoff to the existing
development chat, with the Blitz terminal retained as an alternative. Creation
handoffs preserve the confirmed identity and operation. Release handoffs create
`docs/blitz-product.md` only if missing, keeping verified product facts separate
from chat history. The bundled `blitz-release` skill is synchronized locally into
both agent directories of every registered project, including imported symlinks;
authored documents and unrelated skills remain untouched.

The manual submission UI, five release MCP tools and thin `blitz-neo release`
CLI share one durable backend and the existing ASC helper. Exact project/path,
account, app, case-sensitive bundle ID, platform, version and build are explicit.
Preparation and validation read Apple without submitting. Final submission checks
fresh readiness, the attached build, release mode and a fingerprint of metadata,
ordered media and review information. Saved journals contain no credentials or
raw review text. Per-app/platform process locks and durable write-intent states
prevent concurrent or repeated mutations after an uncertain response. Status
reconciles known effects without replaying a submission. The manual UI preserves
the existing supported release mode and rejects missing or scheduled modes rather
than silently enabling automatic publication.

Existing UI-bound Store tools now require an explicit `expectedTarget` and check
it before navigation, approval, local draft changes and outbound writes. A changed
selection/account or expired task scope cannot affect another app. The CLI uses
JSON request data, rejects malformed responses, reports blocked validation and
unconfirmed submission as failures, and needs no second server or credentials.
The socket transport never retries after sending begins. Nonblocking reads drain
large buffered replies even after the peer closes, avoiding a macOS `setsockopt`
failure reproduced with the complete MCP tool list.

Validation (2026-11-11): all 470 Swift tests and 41 offline creation Python tests
pass. Coverage includes changed targets/content/builds, durable recovery, process
locks, exact handoffs, startup skill sync, incomplete JSON:API responses, actual
Unix-socket reply loss, large fragmented UTF-8 replies and saturated queues.
Independent reviews found and verified the final corrections. A real read-only
Apple snapshot for Muehlenstein completed and correctly refused preparation of
its already released version. No Store mutation or duplicate submission was used
for validation; functional release decisions still require project evidence.

See [the release workflow](docs/release-workflow.md) for CLI/MCP fields, project
facts, authorization and recovery. Older chats may need to refresh their cached
MCP tool list; the installed CLI uses the same current backend immediately.
ASC remains pinned to 6.6.1. No paid CI or cloud workflow was started.

The native release build and strict/deep Developer ID signature verification pass,
with the previous designated requirement. ASC ping, direct CLI version and
`cli.exec` checks pass without account access. Build 73 is installed under
Applications; build 71 and the intermediate build 72 remain available for rollback.
The installed UI shows the expected version/build and the handoff dialog was
inspected without starting a release. The installed CLI returns the intended
context, all 43 MCP tools are discoverable, missing/mismatched write targets are
rejected, and an unknown operation fails cleanly. Installed and built helper
binaries are byte-identical. The user's completed submission was not repeated.
The release skill matches the bundled source in all 28 copies across the 14
registered projects after startup synchronization.

## 1.0.66 — resume app creation after expired authentication

The creation workflow no longer treats a failed account-verification GET as a
possibly completed app-creation POST. An initial `401/account_verification` with
`creationAttempted=false` and an explicit recovery allowance can continue once
after successful web authentication. The agent rechecks the still-active Blitz
operation, all identity values and the original API account before continuation.
No redundant ten-check app lookup or identity-form reset is requested for this
known pre-creation authentication failure.

The static script adds `--resume-after-auth` and a private, nonsecret operation
journal keyed by operation ID, independent of the identity-file path. An exclusive
process lock and atomic durable state writes consume the initial attempt/resume
before network access and mark the POST boundary before sending. Only the exact
recorded initial pre-POST 401 permits one continuation; changed identities/accounts,
concurrent invocations, copied identity files, repeated resumes, POST errors,
unknown outcomes and crashes remain blocked. The renewed session is read afresh
and its account checked again; each attempt freezes one session for GET and POST.
Journals contain only an identity digest and state, never cookies or Apple bodies.

The shared creation prompt and bundled skill describe the same stage-dependent
recovery. MCP setup state provides nonsecret expected API-account IDs only for an
active operation; reopened/invalidated forms remain unusable. Existing skill sync
updates both agent directories atomically before launching a newly confirmed
operation. Previously invalidated operations are deliberately not revived.

Validation (2026-11-11): all 419 Swift tests and 41 offline Python tests pass,
including 18 new recovery tests. They cover fresh-session GET/GET/POST ordering,
one POST, exact identity, process concurrency, request-boundary crashes, failed
and repeated authentication, account mismatch and private journal output. An
independent review found no remaining blockers. The existing manually triggered
maintenance check includes both Python suites; no cloud check was started.

The signed native release and strict/deep Developer ID checks pass with the
previous designated requirement. ASC 6.6.1 is unchanged; its protocol ping, CLI
version and cli.exec checks pass without account access. Installed build 71 under
Applications, retaining build 70 for rollback. Installed app/local CLI helpers
are identical, and bundled plus both project skill copies match the reviewed
source. EntryCheckMobile's name, bundle ID, SKU, locale and platform remain
unchanged in the reopened identity form. No fresh login, app-creation POST,
Store mutation or device action was performed for validation; the already
invalidated prior operation requires a new user confirmation.

## 1.0.65 — consistent storefront status across tabs

App overview, the shared version header, Review, submission preview and version
history now distinguish Apple's approval from actual Store availability. Current
approved versions are labeled "Approved for distribution"; only a confirmed
available release receives "Live on the App Store". Removed apps show "Not on the
App Store", and historical releases are described as previously released.

The app manager shares a short-lived availability read across tabs, bound to the
project, app and account/credential revision. A normal tab visit reuses fresh
results for up to 120 seconds; explicit refresh checks again. Missing, expired or
failed evidence never produces a green live badge. Delayed replies cannot update
another context, and canceling one waiting view does not cancel another tab's
shared read. Listing caches cannot establish storefront availability.

MCP tab responses expose `storeAvailability` separately from Apple's version
workflow state. Overview `liveVersion` and diagnostics require the same confirmed
evidence as the UI; `distributionReadyVersion` preserves the separate approval
fact. Version creation, metadata copying and submission/editability rules are
unchanged. No availability settings are written.

Validation (2026-11-11): all 414 Swift tests pass, including 23 new manager, UI
presentation and MCP cases. Independent review found and verified corrections
for shared-request cancellation and unnecessary forced reads on tab entry, with
no remaining blockers. Build 70 retains ASC 6.6.1 and the existing Developer ID.
The native release build, strict/deep signature check and helper ping/direct CLI/
`cli.exec` checks pass. The designated signing requirement is unchanged.

Installed 1.0.65/build 70 under Applications and verified ClubBundle's overview,
Review, App Information and Screenshots headers as unavailable. MCP reads across
all eleven release/insight/TestFlight tabs confirm unavailable with no status
read failures; the overview omits `liveVersion` and retains the approved version.
Muehlenstein is still correctly shown live in the UI and MCP. Build 69 is retained
for rollback. No Store mutations, device actions or cloud workflows were used.

## 1.0.64 — dashboard storefront availability

The dashboard no longer treats an approved/distributable version as proof that
an app is currently sold. For previously published apps it reads app availability
and all territory pages. Live requires an eligible current version and at least
one enabled territory with Apple's `AVAILABLE` content status. Removed apps show
a neutral minus badge and "Not on the App Store" instead of a green checkmark.

The latest publication boundary is resolved per platform; newer removal/replacement
states prevent old live/review states from resurfacing. The current `appVersionState`
takes precedence over the deprecated `appStoreState` for dashboard classification.
Review/rejection flags remain independent. Draft-only apps need no availability
record. Failed, unknown or incomplete availability reads remain visibly unknown;
previously confirmed status is retained as stale, never presented as fresh proof.
Old version-only disk caches retain app names/icons but discard their status/counts.

Availability reads validate resource types/IDs and endpoint scope, follow every
page, and reject cycles, changed filters and contradictory duplicate resources.
No availability settings are written. Read-only verification found ClubBundle's
version still marked ready while all 175 territories had `available=false` and
`CANNOT_SELL`, reproducing the original false live badge.

Validation (2026-11-11): all 391 Swift tests pass, including availability, pagination,
unknown/error/cache, multi-platform history and delayed-account regression cases.
Independent review found no remaining blockers. The native release build and
strict/deep Developer ID verification pass with the previous signing requirement.
ASC 6.6.1 is unchanged; protocol ping, direct CLI and `cli.exec` pass, and installed
app/local CLI helpers are byte-identical. Installed UI and refreshed cache show
ClubBundle unavailable and the live total corrected from seven to six, with no
failed status reads. Build 69 is installed under Applications; build 68 is retained
for rollback. No Store mutations, device actions or cloud workflows were used.

## 1.0.63 — ASC 6.6.1 and project icon audit

Build 68 updates the shared app/terminal ASC implementation from 5.17.0
(`ecad9f122524248749b6c44bb01e951734131889`) to stable 6.6.1
(`d8ccc609bb0bcb3a4fd169c5fee388d5ba02018b`), built with project-local Go 1.27.3.
GitHub release metadata excludes drafts/prereleases; annotated tag
`d54ea184b13d49fa5273734ef3b016b9c1eaf51b` resolves to the same commit through
the API and git. The tag is unsigned; verification establishes matching
release/ref/commit identity, not a cryptographic signature. This supersedes the
uninstalled 6.5.3 candidate in the existing update PR.

The Blitz JSON-lines adapter remains unchanged. The 6.6 updates improve upload
processing/recovery, screenshot preflight validation and inline signing-key
handling. Removed ASC 6 commands are not used by Blitz; the actual upload and
web-session import arguments and response fields remain compatible. HTTP status,
headers and error bodies retain the adapter's existing semantics.

The app daemon now removes inherited `ASC_BEARER_TOKEN` and `ASC_KEY_TYPE`, so
CLI uploads cannot silently override the account/API host selected in Blitz.
The direct terminal CLI preserves its caller's explicit environment. An offline
regression checks the subprocess boundary with fictional credentials.

All 13 imported local apps were checked against their active project icon sources
using the production loader and actual image decoding. Each resolves to a complete
1024x1024 icon; generated/stale copies and Icon Composer layers are not preferred.
ContactHelper and EntryCheck use complete native Composer previews. All icons
also render correctly in the installed dashboard after refresh. No additional
icon-code change or modification of those app projects was needed.

Validation (2026-11-11): the helper build and full `internal/asc` / `internal/helper`
Go packages pass, including all 1,998 CLI compatibility cases and mocked HTTP
status/header/error/redirect tests. All 369 Swift tests pass with the native build
system and four jobs. The release bundle uses the newly built helper and passes
strict/deep Developer ID verification with the previous signing requirement.
Protocol ping, direct CLI version and `cli.exec` pass without account access.
Installed app and local CLI helpers are byte-identical and report ASC 6.6.1.
Independent compatibility and final diff reviews found no remaining blockers.

Blitz Neo 1.0.63/build 68 is installed under Applications; the prior 1.0.62/build 67
bundle is retained for rollback. No Store mutations, device actions, paid cloud
runs or global Codex configuration changes were used.

Limitation: upstream's optional native FIDO2 backend is not compiled into this
helper. Fresh CLI login with a USB security key remains unavailable; existing
Blitz WebKit sign-in/session import is unchanged. This is an absent optional
ASC 6 feature, not a removed 5.17 capability.

## 1.0.62 — Icon Composer project icons

Local icon discovery understands Icon Composer `.icon` documents, including
ContactHelper's macOS icon, alongside asset catalogs. Readiness validates the
configured source independently of preview rendering. The complete 1024-pixel
preview is exported by Apple's signed Icon Composer tool; individual transparent
layers are never presented as the finished icon. Preview caching incorporates
source content, platform and renderer revision, with atomic writes and bounded
renderer execution. Dashboard refresh invalidates the local source/image cache.

The Icon tab identifies Composer sources, opens them in Icon Composer and explains
when their preview is unavailable. PNG/color imports are disabled for these
sources because those actions would not update the active layered document.
ContactHelper's source, bundle ID, SKU and Store records are not changed.
Build 67 retains ASC 5.17.0 and the existing Developer ID signing identity.

Validation (2026-11-05): all 368 Swift tests pass, including 19 new tests for
Composer source selection, native preview caching, failed/late rendering,
invalid source files and target membership. Independent review identified and
closed stale catalog fallback and render/source race cases. ContactHelper's real
Xcode resource and complete native 1024x1024 export were checked without changing
its project. The signed release and installed bundle pass strict deep codesign
verification; designated requirement and signing team match build 66. ASC 5.17.0
protocol ping, CLI version and cli.exec pass without account access. Installed UI
inspection confirms the dashboard/sidebar icon, full Icon-tab preview and
readiness “App Icon: Configured”. No Store mutations or cloud workflow runs were
used. The previous 1.0.61 / 66 bundle is retained for rollback.

## 1.0.61 — app-creation conflict diagnosis and recovery

App creation preserves bounded, sanitized Apple error codes, titles, details and
identity field pointers. Failures in account verification are distinguished from
failures in the creation POST; cookie values, authorization data and arbitrary
response bodies are excluded. Dry runs explicitly validate local syntax/payload
only and do not claim that a name, SKU or bundle ID is available at Apple. The
creation script does not retry POSTs or change the confirmed identity.

The new `asc_reopen_app_setup` MCP tool returns the current registered operation
to its identity form, preserving exact name, bundle ID, SKU, platform and primary
locale. It performs no Apple mutation, invalidates the previous confirmation and
rejects stale project/account/operation IDs. `get_tab_state` exposes the setup
phase. Delayed confirmations and bundle-candidate discovery cannot replace the
reopened form. Restoring an identity does not regenerate its SKU.

Build 66 retains ASC 5.17.0, the existing bundle identifier and Developer ID.
Validation (2026-11-05): all 349 Swift tests and 23 offline Python tests pass,
including stage-specific HTTP 409, single-POST behavior, safe error output,
identity preservation, stale context rejection and delayed confirmation. An
independent review caught and verified guards for delayed candidate selection,
including the project reload await. The release and installed bundles pass
strict deep signature verification with the previous designated requirement.
Protocol ping, CLI version and cli.exec pass with ASC 5.17.0; installed app and
shared CLI helpers are byte-identical. Installed UI inspection confirms build 66
and unchanged ContactHelper identity fields; bundled and project-managed creation
scripts match source. Recovery/creation errors are tested offline: no app-creation
POST, Store upload or cloud workflow was used. The previous 1.0.60 / 65 bundle is
retained for rollback. The historical Apple 409 detail was discarded by the old
script and cannot be reconstructed; successful bundle registration alone does
not establish why Apple rejected the separate app record.

## 1.0.60 — consistent TestFlight data and relationships

Builds display marketing version, build number and platform together, with
processing, internal/external beta status and expiry kept distinct. Read-only
build details show assigned groups and individual testers; group details show
assigned builds and group members. These are separate relationships, not proof
of installation or permission to invite/distribute. Narrow views use compact
selectors with vertically flowing details. Unknown, unloaded and failed states
are distinct from confirmed empty lists.

Group, beta-localization, feedback and relationship reads follow all API pages.
Pagination retains the original endpoint/filters and rejects cycles or changed
scope. Relationship reads validate their exact app and parent resource. The
bounded detail cache stays in memory, rejects late replies after context changes,
and retains confirmed values with an explicit warning on refresh failure. Tester
and feedback bodies are omitted from API/daemon logs and feedback diagnostics.

Review loads stage their data before a guarded commit, so delayed review replies
cannot overwrite another app's TestFlight builds. The same captured context is
checked throughout review secondary loading. Iris feedback also captures its
project/account/version and request ownership, so late results and cleanup cannot
replace a newer request. MCP tab reads capture header and
data atomically after loading, expose complete build identities/history and can
read selected relationships through explicit buildId/groupId parameters.

Beta Info sends only changed fields; clearing an optional field sends explicit
JSON null instead of silently retaining its previous value. Tester and artifact
instructions match ASC 5.17.0. Exact obsolete examples in previously generated
project guides are migrated without replacing the rest of the user's document.

Build 65 retains ASC 5.17.0, the bundle identifier and Developer ID identity.
Validation (2026-11-03): all 344 Swift tests pass, including delayed account,
project and version switches, pagination scope/cycles, anonymous testers, explicit
field clearing and privacy-safe diagnostics. Independent reviews covered service,
manager, UI and MCP changes. The signed release and installed bundle pass strict
deep Developer ID verification. Signing identity and designated requirement match
the previous release. Protocol ping, direct CLI and cli.exec pass with ASC 5.17.0;
the installed app and shared CLI helpers are byte-identical.

Read-only live verification checks both directions of build/group relationships
and group members. It caught Apple's rejection of combined app/build relationship
filters on betaGroups; the corrected request uses the build filter and validates
every returned group's app, with a regression fixture for the HTTP 400 restriction.
Installed UI checks confirm build identities, beta/expiry statuses, group and
individual assignments, and compact selectors/details beside the terminal. Beta
Info loads successfully. No tester invitations, distribution changes, uploads or
Store mutations are used as tests; no cloud workflow is dispatched. Mutation
behavior is validated offline. The previous 1.0.59 / 64 bundle is retained for
rollback; user data and credentials remain in place.

## 1.0.59 — consistent existing-app updates

Release operations capture the project, app, account, platform and selected
version before asynchronous work or MCP approval. Late reads cannot replace the
current version's build; mutations recheck the original target. Version and build
histories follow pagination, platform-specific versions stay separate, and new
version numbers must be numeric and greater than the existing platform history.
Opening the submission preview is read-only. Its build choices must match the
app, platform and marketing version; submission revalidates the selected build
and fresh readiness before attaching it.

Draft creation respects an explicit no-copy choice and rejects a missing source.
Review-data read failures remain errors. Existing-localization conflicts are
resolved against the exact locale; incomplete copying preserves the created draft
and reports partial completion instead of inviting another version creation.
Changelog requirements include previously published versions removed from sale
or replaced. Existing authored release notes remain protected, and missing notes
are checked for each loaded locale.

Build uploads require an explicit IPA/PKG path and inspect a private snapshot of
that artifact with process arguments rather than interpolated shell commands.
Binary plists and macOS component/distribution packages are supported. Metadata
must match the captured app/platform/version, numeric build ordering uses the
correct platform/version scope, and encryption declarations retain their actual
Boolean value. PKG uploads pass verified version and build flags to ASC. Archive
and export metadata must agree; Xcode automatic renumbering is disabled. Pipeline
operation ownership prevents concurrent starts and clears progress after selection
changes. Unknown upload outcomes require reconciliation before retrying; a failed
follow-up does not claim that build attachment succeeded.

Each explicit automatic-release request reaches the existing target's terminal as
one safe multiline paste. Opening a terminal without a new task still only focuses
it. The release workflow reconciles the private release state and exclusive lock,
uses the exact prepared draft/build, preserves authored content, and distinguishes
an already completed release from a genuinely newer update. These agent-driven
release steps remain workflow instructions, not a deterministic Swift transaction
or a guarantee of Apple's eventual review acceptance.

Build 64 retains ASC 5.17.0 and the existing Developer ID and bundle identifier.

Validation (2026-11-03): all 313 Swift tests and 11 offline Python creation
tests pass. The complete ASC `internal/asc` and `internal/helper` suites pass,
including CLI compatibility. Independent reviews covered version/platform
selection, approval-time target identity, artifact metadata, build association,
changelog preservation and repeated terminal requests. Synthetic binary-plist
IPAs and component/distribution PKGs exercise artifact handling without uploads.
The release bundle passes strict deep Developer ID verification; protocol ping,
direct CLI and cli.exec pass with ASC 5.17.0. The signing identity and designated
requirement match the previous installed release. No Apple uploads, build
attachments, draft creation or review submissions are used as tests, and no
cloud workflow is dispatched. Automatic publication has not been exercised
end-to-end against Apple. The installed 1.0.59 / 64 bundle also passes strict
deep signature verification and its helper passes protocol ping, direct CLI and
cli.exec; app and shared CLI helpers are byte-identical. Native startup shows
the correct version/build. The draft dialog visibly rejects malformed and
already-existing version numbers, and supports the explicit no-copy selection.
The dialog was cancelled without creating a draft. Existing build data refreshes
successfully from Apple. The previous installed bundle is retained for rollback;
existing user data and credentials remain in place.

## 1.0.58 — consistent app creation identities

New project creation reserves its directory exclusively before metadata or
scaffolding starts. Existing paths and imported source links are never replaced.
Templates preserve the original public name and capitalization, use separate
technical identifiers, and serialize React Native display names as JSON.
Re-import keeps existing names, explicit identifiers and unrelated build settings.

Bundle registration and app confirmation capture the project, account and an
operation ID. Results from an older operation or changed project cannot update
another project. The complete dotted ASCII bundle ID, public app name, SKU,
platform and language are confirmed together; Apple’s canonical bundle-ID spelling
is displayed and used. Confirmation reads back every identity field from Apple.
The agent uses a bundled static Python script with a validated JSON data file.
Before creation, the same web session must return the confirmed API key and
issuer/provider identity; missing or conflicting account metadata stops the POST.
Creation instructions and script are installed synchronously and atomically before
launch. Capability conflicts remain errors rather than unverified successes.

Xcode changes target only the selected application's build configurations.
Extensions, tests and other apps retain their IDs and signing settings. Ambiguous
schemes and conditional overrides stop before edits; archiving verifies resolved
settings and no longer overrides bundle IDs globally. Explicit bundle-ID edits
update Xcode and project metadata in the same actor turn, reverting the local
Xcode edit if metadata persistence fails and the file is still unchanged.
Build 63 retains ASC 5.17.0.

Validation (2026-11-03): all 273 Swift tests and 11 offline Python creation tests
pass. Independent reviews covered project reservation/import, captured account
and operation identity, safe JSON payloads, atomic skill refresh, target-scoped
Xcode edits and rollback. Both real Swift templates also build in temporary
iOS Simulator/macOS projects with correct mixed-case bundle IDs and quoted public
display names. The native release bundle and installed app pass strict deep
Developer ID verification with the same designated requirement as build 62.
Protocol ping, direct CLI and cli.exec pass with ASC 5.17.0; app and shared CLI
helpers are byte-identical. The exact creation script and skill are in the bundle.
Native startup shows 1.0.58 / 63; the creation dialog retains ClubBundle spelling,
the full dotted mixed-case ID stays intact, and an invalid spaced SKU disables
registration with a specific explanation. Test fields were restored without
registering an identifier or app. The old installed bundle is retained for rollback.
No live Apple registration or app creation is used as a test; no cloud workflow
is dispatched. Provider verification is exercised with mocked responses, not
with a real creation request.

## 1.0.57 — preserve bundle-ID capitalization

The bundle-ID setup form keeps the original capitalization when prefilling the
project name, displaying the identifier and registering it. `ClubBundle` now
produces `org.amosystems.ClubBundle`, without silently lowercasing the suffix.
The app-creation prompt and bundled skill explicitly preserve the supplied ID.
Existing project metadata and Apple records are not migrated or renamed.
Build 62 retains ASC 5.17.0.

Validation (2026-11-03): four targeted bundle-ID regressions and all 233 Swift
tests pass. Independent review found no blocker. The native release build,
strict deep Developer ID verification and bundled/installed ASC protocol and
CLI checks pass. Native startup shows 1.0.57 / 62 and the existing lowercase
ClubBundle ID unchanged. No Apple registration or app creation was performed
as a test. The previous installed build is retained for rollback; no cloud CI
was triggered.

## 1.0.56 — app-name-based SKUs

The App Store Connect creation prompt now resolves the confirmed public app name
before assigning `<AppName>-iOS` (or `-macOS` for a macOS project). It preserves
capitalization and no longer appends four random digits to the bundle-ID suffix.
This keeps renamed apps independent of old project-folder and bundle-ID names.
Invalid or already-used SKUs require an explicit alternative instead of an
automatically generated suffix. Existing App Store Connect records are unchanged.

Validation (2026-11-03): all 229 Swift tests pass after rebuilding the changed
view with `swift test --build-system native --jobs 4`; independent source review
found no blocker. Build 61 packages this change with the unchanged ASC 5.17.0
helper. The bundled app-creation skill follows the same confirmed-name and SKU
rules, maps iOS/macOS to the selected API platform, and asks before changing a
conflicting SKU. No live app creation is used as a test.

The release bundle and installed app pass strict deep Developer ID verification
with the same designated requirement as build 60. Bundled and installed ASC
protocol ping, direct CLI and cli.exec checks pass without account access.
The new creation prompt and matching skill are present in the bundle. Native
startup verification shows version 1.0.56, build 61 and the existing dashboard.
The previous installed bundle is retained locally for rollback. No Store
records or global configuration were changed; no cloud CI was triggered.

## 1.0.55 — prefer the Xcode icon source

Dashboard refresh previously rescanned icons but could still select an obsolete
generated working copy over a changed Xcode asset of equal resolution. The icon
loader now chooses the largest valid image in an AppIcon catalog and uses
`assets/AppIcon/icon_1024.png` only when no usable catalog image exists.

Icon imports also update every configured default-appearance image in the selected catalog
at its declared pixel dimensions, instead of writing the 1024-pixel source to
only the first filename. Separate dark/tinted files are preserved. Invalid
filenames and dimensions are rejected before catalog writes, and save errors
are shown in the existing import alert. Build 60 retains ASC 5.17.0.

Validation: all 229 Swift tests pass, including regressions for stale generated
copies, invalid catalog fallback, all configured icon sizes and safe import
failures. Independent review found no remaining blocker. The native release
build and strict deep Developer ID verification pass; the installed bundle
retains the previous designated requirement. Installed protocol ping, direct
CLI and cli.exec report ASC 5.17.0, with byte-identical app and terminal helpers.
Native dashboard verification after refresh shows the updated DocReview icon
and the remaining project icons. The previous installed bundle is retained for
rollback. No Store mutations or cloud CI runs were performed.

## 1.0.54 — refresh dashboard icons and adopt ASC 5.17.0

The dashboard's explicit refresh also reloads icons from linked local projects
and App Store image URLs, including images replaced at the same path or URL.
Local projects are rescanned for the best available icon resolution. A failed
image refresh keeps the last displayed icon instead of replacing it with a
placeholder. Local icons can refresh even when ASC credentials are unavailable.

Build 59 adopts the reviewed ASC 5.17.0 update from PR #1. The app and terminal
continue to use the same bundled protocol adapter and CLI implementation.
The local installation retains the existing Developer ID identity and bundle
identifier; no GitHub release, Store upload or global configuration change is
part of this update.

Validation: all 221 Swift tests pass, including six new icon-refresh regressions.
These cover replaced local files, newly available larger icons, concurrent loads,
remote URL changes, same-URL downloads, failed-image retention, remount caching
and stale responses. Independent review found no remaining blocker. The native
release bundle and installed app pass strict deep Developer ID verification with
the same designated requirement as build 58. Protocol ping, direct CLI and
cli.exec all report the pinned ASC 5.17.0; installed app and terminal helpers are
byte-identical. Native UI checks confirm build 59, successful Dashboard refresh,
the updated linked-project icon and filtering/clearing search. Remote image
replacement/failure was tested with injected responses, not Store mutations.
The previous installed bundle is retained as a local rollback copy.

## ASC 5.17.0 integration

The maintenance update advances official ASC from 5.15.0
(`b9520c3865b54c5c02f905793ac3565fc2885aee`) to stable release 5.17.0
(`ecad9f122524248749b6c44bb01e951734131889`). The annotated upstream tag
`0766d513b600786bf75c53c858a7565227e7ffe0` resolves to that commit; the
GitHub release was published on 2026-10-25. The tag is unsigned, so verification
here means agreement between the official API, Git ref and checked-out commit.
Go 1.27.3 is required by the new upstream go.mod.

The intervening releases improve web-authentication backoff and locked-account
messages, typed API reads, screenshot set reads/reordering, TestFlight group
resolution and command error classification. The existing Blitz protocol adapter
and the shared implementation for app and CLI are retained. Historical validation
entries below intentionally preserve the ASC version tested at that time.

The update was initially prepared as a draft, then approved and merged in PR #1.
The preparation did not alter the installed app, live Apple data or global
Codex/Blitz configuration. Local installation is recorded with build 59 above.

Validation on macOS 27.0.1 / Xcode 27.1 / Apple Swift 6.4 / Go 1.27.3:
- The helper build passes with the unchanged Blitz adapter.
- Staged `go test -p=1 -parallel=4 -count=1 -timeout=20m -json
  ./internal/asc ./internal/helper ./cmd/ascd` passes, without short mode.
  All 2,014 CLI command-tree comparison cases pass; `cmd/ascd` compiles and has
  no test files. HTTP regressions preserve 404/409/429 bodies, status and headers,
  including Retry-After; redirect rejection and read/mutation ordering pass.
- Protocol ping, direct CLI version and `cli.exec version` pass both before
  bundling and from the final bundled helper.
- All 215 Swift tests pass with `--build-system native --jobs 4`.
- The native release bundle uses the newly built helper, with four build jobs.
  Its ad-hoc signature passes `codesign --verify --deep --strict`.
- Independent source review found no blocking compatibility issue. No live Store,
  device, installation or cloud-CI test was run during preparation. Human review
  was subsequently approved for PR #1.

The Go 1.27.3 darwin/arm64 archive was downloaded from the official Go site and
verified before project-local extraction using SHA-256
`dd3908cf20959d798c1e06ebe5b72213f0505ce01373b40ce3110975a6cd99c2`.
The previous project-local toolchain and global configuration remain unchanged.

## 1.0.53 — Blitz Neo identity

The app display name and bundle folder are now Blitz Neo and Blitz Neo.app;
the bundle identifier is `org.amosystems.BlitzNeo`. The executable and Swift
module stay `Blitz`, preserving the existing build and helper structure.
The new N/lightning icon replaces the original icon. The native Dock/Finder
icon uses opaque full-bleed artwork in a compiled asset catalog, separate from
the transparent standalone artwork used inside the app and on the website.
Apple-generated icon metadata and compatibility ICNS are included. Installed
bundles no longer override the system icon with the standalone PNG at launch. This remains a personal
maintenance fork; no new public binary release is published by this change.

`~/.blitz` data, project links, simulator choices, terminal settings, ASC profiles,
Keychain service names and MCP names remain stable. The old cache directories are
kept deliberately. First launch copies only selected UI preferences/window frames
from `com.blitz.macos` without overwriting Neo preferences or copying pending
restart instructions. macOS privacy grants cannot migrate to a new identity;
Screen Recording/Accessibility/Keychain approval or Apple web login may be needed.

The bundle, installer, updater and offline workflows now quote the app path with
spaces. The package installer retains the exact old native app as a recoverable
backup after checking the replacement. It does not reset TCC or delete user data.
Local installation also keeps a rollback bundle. Workflow triggers and the policy
of using free GitHub features only remain unchanged.

Validation (build 58): 215 Swift tests, five offline app-migration checks,
the native release build, strict deep Developer ID signature verification and
the pinned ASC protocol/direct-CLI checks pass. Independent identity and icon
packaging reviews found no blocking issue. Native UI inspection confirmed all
11 projects, the migrated layout/preferences, the new name and build number.
Finder's installed-app preview confirms one full-size icon without the grey
outer tile. A live MCP handshake exposed all 37 existing tools after the rename.
Simulator/physical-device permissions under the new bundle ID and older macOS
icon presentation were not exercised in this change.

## 1.0.52 — consistent detail layouts beside the terminal

Release, TestFlight, Insights, Settings and local tools share page and card
insets, compact toolbars and section heading sizes. Long contact names, group
names, feedback metadata and version history wrap without fixed label columns.
Readiness labels stay visible at narrow widths; long values retain a full-value
tooltip. Save errors and review text are no longer cut off after a fixed number
of lines. Analytics keeps its toolbar above the scrollable content.

Settings switches its section picker to a menu when the segments cannot fit.
Long terminal names stay within the settings row with their full name in a
tooltip. Below 620 points, the Icon page places a compact source panel above the
icon grid in one scroll view. Dashboard counters wrap as complete items, and
the undo message has its own row above the create/import actions. Existing
editing state, save guards and actions remain unchanged.

Native inspection also corrected the empty Beta Info page's vertically centered
toolbar, aligned wrapped locale pickers, expanded Review cards to the same width,
and reduced chart tick density. Build details no longer assume every minimum OS
version belongs to iOS.

Validation: 213 Swift tests and the native release bundle build pass. Independent
review found no blocking issue. Native UI checks covered a 361-point app pane
beside the terminal: Overview, App Information, Screenshots, Monetization, Review
(including long rejection notes), Analytics, Builds, Settings, Icon, Tests and
Dashboard. Groups, Beta Info, Feedback and customer Reviews were checked with
the available empty states; populated variants and save failures were reviewed
in code, without changing Store data. The final fixes were rechecked in installed
build 56, then the approximately 509-point app pane was restored. The existing
Codex conversation resumed without a new task. The bundle passes strict deep
signature verification with the unchanged Developer ID requirement. Simulator
and physical-device behavior was not exercised for these layout changes.

## 1.0.51 — resume project conversations and clarify the working layout

Opening the integrated terminal with Codex selects an existing live Codex tab
for the project, including tabs started by explicit AI actions. Otherwise it runs
`codex resume --last` in the resolved project directory, without a new prompt.
Codex performs its own directory-filtered history lookup and starts a fresh chat
when there is no history. No `--all` lookup or catch-all retry is used. Missing
project directories start fresh without looking up a home-directory conversation.
Symlinked Blitz project paths match their real source directories. Explicit AI
actions retain fresh task prompts; other agents and the plain-shell plus button
keep their existing behavior. Existing permission preferences are unchanged.
Manually started agents inside plain shell tabs are not tracked for tab reuse.

The initial main window is approximately 1230 by 925 points, clamped to the
available screen. macOS remembers subsequent window size and position separately
from onboarding. New settings place the terminal on the right at 480 points,
leaving approximately 550 points for app content; saved layout choices survive.
Version, status and locale sit beside a grouped Store-link/refresh toolbar.
Draft and publishing actions have their own second row and only wrap within
that group when the pane is especially narrow. Compact controls share a leading
edge, utility icons are secondary, and unavailable publishing actions use the
same neutral button treatment as other disabled actions.
Dashboard search sits beside My Apps in a clearly bounded field with an inline
clear button, or in its own full-width row when the header is narrow.

Validation: 213 Swift tests pass. New regressions cover canonical project paths,
invalid directories, suppression of passive tasks, fresh explicit tasks, argument
quoting, permission flags, live-session reuse and project separation, window
sizing and saved layout choices. The installed Codex CLI 0.163.0 was also tested
in an empty project: `resume --last` opened an idle fresh conversation and exited
normally without sending a task. Independent review found no blocking issue.
Native UI verification confirmed project history restoration without a new task,
reuse of the live tab on another toolbar click, a fully visible header at a
361-point app-pane width, and restoration of a resized window after relaunch.
Final build 54 also passed native UI checks for dashboard filtering and clearing,
the search field's separate row beside the terminal, and the compact two-row
version header with neutral disabled actions. The installed bundle passes strict
deep signature verification and retains the existing Developer ID requirement.

## 1.0.50 — narrow detail panes and verified Apple web sign-in

App Information changes to a single column below 800 points without recreating
its form bindings. Version, locale and release actions wrap into complete rows;
refresh dates live in tooltips. Review fields, pricing rows and TestFlight pages
also adapt to narrow detail panes; Builds uses a picker below 720 points. The
App subtab strip scrolls horizontally at a fixed height. Terminal width on the
right and height at the bottom are saved independently when the divider is
released, and clamped to the current window without overwriting that preference.

Screenshot previews fit both the height and width of the detail pane; clicking
an image opens a larger preview. CDN thumbnails preserve the original aspect
ratio, up to 1200 pixels. Processing at Apple and image-loading failures have
distinct labels and retry behavior. A local file with a matching name is never
substituted for a server screenshot, even while Apple is processing it.

Apple sign-in previously accepted the presence of an old `myacinfo` cookie,
even when the Olympus request failed. It now waits for the actual ASC origin,
requires an authenticated Olympus response and validates the portable session
through the bundled ASC CLI before reporting success. Cancelled or superseded
navigation cannot complete a later login callback. Failed validation keeps the
login dialog open; it does not launch Safari or require Computer Use access to
private browser windows. Apple's own account/2FA interaction can still be needed.

The CLI importer uses the official `web auth import --validate --overwrite`
operation and its cache locking, so `asc web` receives the verified session even
when Keychain bypass is enabled. The legacy aggregate export remains available
to existing Blitz skills. Portable cookies are narrowed to their allowed origin,
deduplicated by identity, and staged in a private temporary directory; credentials
and raw helper output never enter logs. The subprocess has cancellation and a
deadline, and temporary credentials are removed on success or failure. Native
Iris requests also scope cookies by origin/path/expiry. Cookie expiry metadata
and the original capture time survive cache backfills.

Validation: 203 Swift tests pass, including the pinned ASC binary's offline
parser/import test with fictitious cookies and an isolated cache. Regressions
cover stale/unauthenticated Olympus responses, superseded/cancelled capture,
cookie scope/expiry, private temporary-file cleanup, rejected or mismatched CLI
receipts, screenshot processing/loading errors and terminal size persistence.
Independent review caught and removed an unverified local screenshot fallback
and corrected the portable cookie scope to match ASC's strict importer.
Native UI checks at 361-point detail width cover App Information, Overview,
Review, Monetization, Analytics and the empty Builds state. A complete Mac
screenshot fits the pane and its larger preview opens independently of the
terminal. Ordinary pointer clicks open the preview in editable EntryCheck and
locked Mühlenstein versions; placeholder retry controls keep their own clicks.
Switching the terminal between bottom and right restores the separate
sizes. The final build counter is 52; the installed app retains its Developer ID.
The live Apple login test did not obtain a confirmed session within the MCP's
five-minute wait; the dialog correctly stayed unverified and was cancelled for
installation. End-to-end authentication still needs the user's completed login.
No Store uploads, submissions or privacy-declaration writes are part of testing.

## 1.0.49 — dashboard, terminal and settings cleanup

Project icons now share one background resolver across the dashboard, sidebar,
icon editor and submission preview. It chooses the largest decodable image by
actual pixel dimensions, independent of asset order or point-size declarations.
At equal resolution, the generated project icon and standard appearance take
precedence over alternate appearances. Missing/corrupt assets and build trees
are skipped. Existing imports pick up the improved selection after restarting.

The integrated terminal retains 10,000 scrollback lines and preserves the current
viewport when output arrives while reading history. Wheel/trackpad input is
forwarded using the full-screen application's negotiated mouse protocol;
programs without mouse reporting receive Page Up/Down in the alternate screen.
Shift-scroll keeps local history control. Normal shell scrolling remains local.
Precise trackpad deltas accumulate instead of dropping small movements.
An installed monospace Nerd Font is preferred (JetBrains Mono, Meslo, Hack,
then Fira Code) for Powerline separators and shell icons, with the system
monospace font as a fallback. No font download or shell changes are needed.

The overview no longer repeats a generic warning banner after partial refreshes.
Dashboard app titles are centered below their icons, including wrapped titles;
status badges sit at the icon corner so they do not shift titles off-center.
Dashboard counts use compact inline chips, with a quieter background and smaller
footer actions. The continuously ticking app-list timestamp is removed; the
refresh tooltip retains the last update date to minute precision. Page toolbars,
titles and outer spacing share one layout across Release, TestFlight, Insights,
Settings and the app tools. Screenshot tracks no longer append two invisible
placeholder widths at each end or jump past that leading artificial padding.
Locked versions show only existing screenshots; editable drafts expose one
trailing add slot, preserving original indices and the ten-image capacity.
Previews align to the top of the content instead of floating in a tall blank area.
The final layout build uses counter 50.
Loading progress remains visible, individual readiness rows still distinguish
failed reads/saved values from missing required fields, and the existing toolbar
refresh button retries the overview. Submission checks still require fresh data.

Settings are grouped into General, Integrations, Permissions and Maintenance.
The existing values and approval behavior are preserved; cursor visibility and
size changes are now saved immediately. Settings stays pinned at the bottom of
the sidebar with version/build metadata underneath, while navigation can scroll
in smaller windows.

`package.json` now maintains an independent positive integer `buildNumber`
(starting at 49 for this release). Increment it for every distributed build,
including rebuilds of the same marketing version. The bundler validates this
counter and writes it to `CFBundleVersion`; `version` remains the source for
`CFBundleShortVersionString`. Both the sidebar and Settings read these bundle
values, so they identify the installed artifact rather than the source checkout.

The Blitz App Wall has been removed completely: community browsing, sync sheets,
launch sync, network services, payload models and build-time ingest configuration.
The dashboard now only shows the user's own apps. Old Wall preferences are inert;
removing this client feature does not delete any previously published server data.

The previously uncommitted iPhone MCP maintenance source is also saved in the
personal [iPhone MCP fork](https://github.com/MrFam0s/iPhone-mcp/tree/maintenance/blitz-tooling).
Its source changes match the already bundled overlay; the runtime package stays
at 0.1.18-blitz.1. Tests run locally; the Maintenance checks workflow remains
manual-only and paused. The maintained branch does not trigger the upstream
main/master workflows. No paid GitHub services are enabled.

Validation: all 183 remaining Swift tests pass (seven retired Wall tests removed),
as do 17 Node and seven Python iPhone MCP tests, eight offline installer tests,
and the ASC/iPhone helper contract checks. Native terminal verification delivered
13 upward and 13 downward wheel events to a full-screen SGR mouse application;
normal shell history retained and scrolled through 800 numbered lines.
The original resumed Codex conversation also scrolled to older tool messages
and returned to the latest response without sending a new prompt.
The installed Developer ID signed app was checked at normal and smaller window
sizes: centered titles, removed refresh banner, all four settings sections,
fixed sidebar footer, and correctly rendered Nerd Font shell separators/icons.
The pinned Settings entry shares the native sidebar row styling and selection
behavior used by the rest of the navigation.
The final build 50 passed all 183 Swift tests again. Native visual checks cover
Release, Insights and TestFlight pages, dashboard layouts with wide and narrow
terminal splits, the locked five-image track at both scroll ends, and an empty
editable draft with exactly one upload slot. Store data was not modified.

## 1.0.36

- Retain Apple sign-in browser cookies in a persistent, app-specific WebKit store ([upstream PR 26](https://github.com/blitzdotdev/blitz-mac/pull/26)). Apple can still expire sessions or require 2FA. The first sign-in after this update establishes the persistent browser state.
- Offer **Use Another Apple ID** to clear that browser's state deliberately. Safari data is separate. Do not log cookie values or account email addresses from the login sheet.
- Decode gzip responses in the bundled ASC web API skills ([PR 29](https://github.com/blitzdotdev/blitz-mac/pull/29)).
- Suppress duplicate external agent launches while allowing immediate retries after failed launches ([PR 30](https://github.com/blitzdotdev/blitz-mac/pull/30)).
- Repair outdated test fixtures to match the existing model initializers.
- Point the updater at this fork so an upstream update cannot silently discard these fixes.

The larger screenshot redesign and the subscription-group feature PR are not included. The embedded ASC daemon and iPhone MCP are unchanged.

## 1.0.37

The embedded helper now builds from official ASC 5.15.0 with a small protocol
adapter maintained in this repository. The CLI wrapper and the app share this
ASC version. The iPhone MCP remains unchanged. When both Blitz MCP servers are
configured globally in Codex, Blitz preserves existing project settings and
does not generate duplicate local server definitions. Existing duplicates can
be removed from project TOML after checking the global settings.

## 1.0.38

My Apps now supports **Remove from Dashboard** in each card's menu and context
menu. This saves a visibility preference only; project files, import links and
App Store Connect records remain intact. **Undo**, **Hidden Apps → Restore to
Dashboard**, and an explicit re-import bring an app back. Visibility is stored
in `~/.blitz/dashboard-hidden-apps.json`, independently of the ASC cache.
Bundle/project identities preserve it when rows are refreshed or relinked.

The dashboard also searches names and bundle IDs, shows local projects without
requiring ASC results, and keeps its action buttons below the scrolling grid.
The overview counts describe visible apps, independent of the search text.
ASC remains at the version pinned by the previous update.

Validated with all 109 Swift tests and a signed release build. On the installed
app, a local-only project was removed, restored with Undo, removed again,
refreshed, and kept hidden through a full restart before being restored through
Hidden Apps. Bundle-ID search and both global MCP server handshakes also passed.

## 1.0.39

Dashboard cards now expose Remove/Restore through their right-click context
menu only, without a separate three-dot button. SwiftUI keyboard focus effects
are hidden in the main window while keyboard navigation remains available.
Validated with all 109 Swift tests, a signed release build, and the installed
app: Tab navigation no longer draws focus rings, and a local-only app can be
removed and restored using the right-click context menu.

## 1.0.40

`Maintenance checks` originally ran on pushes and pull requests targeting
`maintenance/**`. Since 1.0.46 it supports manual dispatch only and is paused on
GitHub because account billing restrictions prevent even free jobs from starting.
Do not re-enable automatic triggers or change spending limits to unblock it.
Local checks and weekly local ASC update preparation remain available.
The workflow needs no Apple secrets and cannot publish or install a
release. It runs Swift tests, the pinned ASC transport/protocol/CLI tests, builds
an ad-hoc signed app, checks its signature and helper contract, and retains a ZIP
with its checksum only for the lifetime of that runner. The weekly ASC update
preparation is unchanged.

### GitHub: free services only

Use only free GitHub features for this fork. All workflow jobs require a public
repository and use standard `macos-15` or `macos-15-intel` runners; do not switch
to larger runners or run these jobs in a private repository. Go caches and
Actions artifact uploads are disabled to avoid additional cloud storage usage.
Builds remain available locally; CI records the checksum in its log.

Never add a payment method, increase a spending limit, enable paid reviews, or
purchase another service to unblock checks. A GitHub account billing restriction
can still prevent a free runner from starting. Report that limitation and use
the local test/build commands below. The weekly ASC updater must follow the same
rule. See [GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions).

Simulator choice is saved in each project's existing `simulatorUDID` metadata.
The dashboard and Store views do not boot devices. The Simulator tab starts only
that project's saved device; a project without a choice asks for one. Missing
choices are reported instead of silently selecting another device. Switching
projects, choosing another device and quitting Blitz leave simulators running.
Screen capture matches the selected device name and refuses ambiguous windows;
use unique names for project simulators with the same device model.

The dashboard shows the app-list timestamp, saved-data state, actionable errors,
and Retry/Settings. Partial status failures retain prior statuses with a warning
and mark affected cards; totals may then be stale or incomplete. Cached data from
a different account is never reused. Late and cancelled requests cannot overwrite
a more recent account or project selection.

Local checks:

```sh
swift test --build-system native
bash scripts/test-asc-helper.sh
BLITZ_ASCD_PATH="$PWD/.build/ascd-helper/ascd" BLITZ_SWIFT_BUILD_SYSTEM=native \
CODESIGN_TIMESTAMP=none bash scripts/bundle.sh release
python3 scripts/verify-asc-helper.py .build/Blitz.app/Contents/Helpers/ascd
```

## 1.0.42

The separate iPhone MCP now ships as a reproducible maintenance package,
`0.1.18-blitz.1`, from pinned upstream source plus the tested overlay in
[helpers/iphone-mcp-overlay](helpers/iphone-mcp-overlay/README.md). The bundle
contains this package and checksum. Installation stages dependencies, validates
the package and retains the previous tree; updates no longer install npm latest.
The existing global `blitz-iphone` entry and executable path remain valid.

Simulator input uses private companion sockets, bounded acknowledged CLI calls,
serialized requests and scoped cleanup. Failed or timed-out actions are never
replayed automatically. No global IDB kill or all-target discovery is used for
simulator input. Both subprocess environments and error messages exclude entered
text and credentials. Multiple booted simulators require an explicit UDID.
Xcode 27's simulated devicectl entries are excluded from physical-device discovery.
The companion supplies screen dimensions and UI scans, without assumptions about
simulator names or legacy ax-scan frameworks. String/numeric key sequences and
fractional touch coordinates are translated to the CLI's actual input format.
Text respects the selected simulator's active German QWERTZ or US QWERTY layout.
German umlauts are supported. Unknown layouts and unsupported characters fail
before any text is sent. No clipboard is used: Xcode 27's `simctl pbcopy` returned
success without copying in live verification. iOS autocorrection/smart punctuation
still apply to HID input; verify the field with `describe_after`.

Build the package before bundling to reuse it:

```sh
# Exact Node/npm pair from config/node-toolchain.json on PATH
bash scripts/build-iphone-mcp.sh
python3 scripts/test-iphone-mcp-installer.py
BLITZ_IPHONE_MCP_TARBALL="$PWD/.build/iphone-mcp/blitzdev-iphone-mcp-0.1.18-blitz.4.tgz" \
BLITZ_SWIFT_BUILD_SYSTEM=native CODESIGN_TIMESTAMP=none bash scripts/bundle.sh release
```

Existing running MCP sessions keep their loaded code until the client reconnects.
New sessions identify the maintenance version during initialize. Physical iPhone
control still uses the existing WDA implementation; simulator checks do not verify
physical-device behavior. GitHub must remain on free public standard runners.

### Local verification, 19 October 2026

- 131 Swift tests, 17 Node MCP tests, 7 Python keyboard tests and 5 offline
  installation transaction tests passed.
- Release bundle built and verified with the existing Developer ID; ASC 5.15.0
  JSON-lines and CLI contract checks passed without account access.
- Actual MCP stdio sessions against the installed package verified discovery,
  exact simulator targeting, screenshots, hierarchy/region scans, taps, swipe,
  Home, text, Backspace, mixed key sequences, ambiguous-target errors and clean EOF.
- German y/z, umlauts, eszett and common Option symbols matched the visible field.
  iOS smart quotes remain enabled. Unsupported emoji failed before any input.
- The owned temporary simulator was deleted. All twelve pre-existing simulators
  retained their names and states. No physical-device control was exercised.
- Global MCP executable/configuration paths are unchanged. Existing clients need
  to reconnect (restart Codex) because their already-loaded server code remains old.
- Installation extracts the staged package and runs `npm ci --omit=dev` against
  `npm-shrinkwrap.json`, then builds only the required native addon. Global npm
  installation was verified to resolve newer libraries and is no longer used.

## 1.0.43 — overview loading and saved metadata

Opening an app now restores its last overview and refreshes independent sections
as they arrive. Text does not wait for screenshot requests. Icon discovery runs
off the UI actor and skips dependency/build trees. Routine overview loads avoid
the full price-point catalog; submission still performs fresh readiness checks.

Store listing metadata is cached per ASC account and bundle ID in
`~/Library/Caches/com.blitz.macos/asc-overviews`. Entries expire after seven days,
are limited to 24 files of at most 2 MiB each, and use hashed filenames and private
file permissions. Review contacts, demo credentials, authentication material,
drafts, image bytes and tester data are excluded. Disk restores always revalidate;
in-memory project snapshots are bounded and normally refresh after two minutes.

Pending fields use loading indicators. Failed requests retain prior values and
show a retryable refresh warning instead of a red missing-field error. Confirmed
missing values remain visible as such. Cancelled requests from earlier project
or version selections cannot overwrite the current overview, and simultaneous
tab refreshes share one task. Submission preview checks current data before its
submit button can become available.

The ASC adapter overlaps at most four GET/HEAD requests. Mutations, session
changes and CLI calls retain ordered execution. The app and CLI still share
ASC 5.15.0; this update changes the adapter, not the pinned upstream version.
`BLITZ_BUILD_JOBS` optionally bounds Swift bundle-build parallelism.

Local automated validation: all 141 Swift tests, ASC transport/helper tests with
the complete CLI compatibility comparison, and helper concurrency tests under
Go's race detector passed. Fixtures cover slow screenshots, partial failures,
retry, project/version changes, account isolation, cache expiry/corruption and
entry-count limits. No Store mutations are used in these tests.

The Developer-ID-signed release bundle and bundled ASC protocol/CLI contract
passed verification. Installed UI checks covered Muehlenstein and Besser Lesen,
switching back, manual refresh and a full quit/restart. Both caches persisted
(about 50 KiB combined, mode 0600), and installed app/CLI helper hashes match.
During refresh/navigation, 129 read-only MCP probes that execute on the UI actor
had a median response of 3.24 ms and maximum of 97.62 ms. This is a local
responsiveness sample, not a network latency guarantee. Slow/failed-network
behavior is covered by controlled fixtures, without disconnecting the user's Mac.

## 1.0.44 — cached release and TestFlight tabs

App Information, screenshot metadata, Builds, Groups and Beta Info now restore
account/app-scoped disk snapshots before revalidating. Version-scoped listing
and screenshot data also require the selected version to match. The metadata
cache holds at most 120 entries, 2 MiB each, expiring after seven days. Successful
overview requests are shared with the information, screenshot and build tabs
rather than fetched again on first entry. Tabs show the saved-data timestamp.

Screenshot previews use a separate account/app/URL-scoped cache, limited to
128 MiB, 300 images and seven days. Preview requests are coalesced and each
hydration batch fetches at most four images concurrently. Tracks appear before
previews finish; unchanged images survive metadata refreshes. Original upload
files, unsaved tracks and editor drafts are not written into this cache.
Background refresh preserves edited text and screenshot ordering. Failed
screenshot baseline checks stop synchronization before any Store write.

TestFlight feedback remains in memory only, bounded to twelve builds per
project, with a two-minute freshness window. Failed refreshes retain existing
comments. The feedback reader now uses Apple’s app-scoped
`betaFeedbackScreenshotSubmissions` endpoint and decodes `createdDate`, `email`
and screenshot arrays; the previous nonexistent `betaFeedback` route returned
HTTP 404. Disk snapshots exclude tester feedback, tester addresses, review
credentials and authentication material. Metadata and previews use mode 0600
inside private cache directories. Late responses are rejected after project
or version changes; explicit refresh and normal edits remain available.

Validation: 157 Swift tests passed, including new scope/version, expiry,
corruption, size/count bounds, preview reuse/coalescing and URL invalidation, failed refresh,
unsaved screenshot preservation and late-response regressions. The ASC helper
and iPhone MCP implementations are unchanged from 1.0.43.

The Developer-ID-signed 1.0.44 release passed the release bundle build, strict
signature verification and bundled ASC protocol/CLI contract and was installed
locally. Live UI checks covered all five cached tabs, feedback, normal quit and
relaunch, and retaining an unsaved Beta Info draft across refresh (then restoring
it without saving). Twenty preview files were reused unchanged after restart.
The current build’s feedback query now confirms an empty result instead of HTTP
404. No Store mutations, uploads or device actions were performed. GitHub remains
restricted to the free public-repository workflow described above.

## 1.0.45 — compact overview header

The overview places the app identity and data timestamp on one line and shows
live version, pending update and total versions as one compact summary. It no
longer repeats the Overview heading or spends a separate row on the timestamp.
Narrow windows fall back to stacked content. Loading, refresh failures, Retry
and rejection details remain visible when relevant; release actions are unchanged.

Validation: all 157 existing Swift tests passed. No new tests were added for
this layout-only change. The signed release build and strict signature check
passed, and 1.0.45 was installed. The rendered Mühlenstein overview was checked
in the installed app after relaunch: the healthy header uses roughly 60% less
height before Submission Readiness at the existing window size. Automated native
window resizing was unavailable, so the narrow-width fallback was not visually
verified. No Store data or release actions were changed.

## 1.0.48 — separate draft preparation from automatic publication

The overview now has two independent actions and dialogs:

- **Versionsentwurf anlegen** creates only an editable Store version, optionally
  copying listing text and review details. It never starts an agent, uploads or
  attaches a build, or submits for review. New versions use MANUAL release until
  an explicit later release action changes that. The new draft is selected so
  screenshots and text can be edited in their existing tabs or through Codex.
- **Update automatisch veröffentlichen** opens a read-only build/Store preview.
  Only its explicit start button launches the configured agent's full workflow.
  For a regular app update it prepares the version/changelog/build and submits
  with AFTER_APPROVAL. For an existing editable draft the preview identifies its
  exact ID/version and tells the user to finish editing before starting.

The automatic workflow carries that exact prepared version in its captured target
JSON, rechecks its ownership/state, and preserves its texts, screenshots, preview
videos and authored What's New. It only fills missing release notes, stops on
required missing information, and never copies old live content over deliberate
draft edits/deletions. It compares protected content again before submission to
detect edits made while building. Verified metadata/media-only changes can justify
an update even without changed app source; merely creating a draft cannot. A new
correctly versioned and tested build is still required. An unrelated draft that
appears after launch is a conflict, not permission to submit it. Session reuse
includes the intended draft ID so an old automatic-new-update prompt is not reused
for a prepared draft. The same app/platform lock still prevents parallel releases.

Native Blitz handles screenshots and text. App Preview videos remain available
through the existing `asc video-previews` commands in the Codex terminal or App
Store Connect; this version does not add a native video editor. The draft dialog
explains this distinction. The action bar wraps onto two rows when needed.

Version creation reads fresh Store state before mutating, rejects duplicate or
in-flight versions, and checks project identity across asynchronous preparation.
An operation ID owns its busy state, so selecting the newly created version does
not leave creation stuck in progress or clear a newer operation's state.

Validation: 182 local Swift tests passed. New tests cover draft-only operations,
MANUAL release, no build attachment, no old changelog copying, stale conflicts,
read failures, target changes, operation cleanup, prepared-version pinning and
release availability. Tests use a recording service with no real Store writes.
The agent-assisted full publication workflow is specified and its target handoff
is tested; it is not a deterministic release engine and is not tested by submitting
an actual app. The native release build, strict Developer ID signature verification
and bundled ASC 5.15.0 protocol/CLI contract passed. Version 1.0.48 was installed
with the same signing requirement, retaining 1.0.47 as a local backup. The installed
UI was checked on live Mühlenstein (both independent dialogs, canonical project,
read-only artifact preview and cancellation) and the existing CleanVersion 1.0
draft (duplicate creation disabled, exact prepared version identified). Layout
and explanations were checked visually. No version, upload, agent release session
or submission was created during verification. GitHub Maintenance checks remains
disabled; no paid GitHub job was started.

## 1.0.47 — respect Apple editability and screenshot identity

Version screenshots now show a lock explanation, with upload, removal, reordering
and Save unavailable outside Apple's five editable version states. Unknown states
are read-only. The same policy protects manager/MCP entry points, refreshes the
relevant Apple resource before writes, and rejects a mixed locked metadata batch
before the first patch. App-info fields use the app-info resource's own status;
fetching app-info no longer assumes the first record is the editable one.
Promotional text, copyright and review contacts remain editable on live versions.
Category, age rating, version text/URLs and other restricted fields are gated.
Product review notes/screenshots and localization use IAP/subscription state,
independently of the app version. Subscription groups must be freshly confirmed
empty before deletion; an unloaded group is not assumed empty. App Information
and TestFlight Beta Info protect edits against project/locale/version switches;
unchanged focus transitions do not write app-information text.

Existing remote screenshots with remembered local source paths are no longer
uploaded again during incremental saves. Remote previews use their Apple asset
identity, never a local file chosen only by filename. Full rebuilds download the
original remote asset instead of reusing a potentially changed local source.
Missing locales no longer silently fall back to another language. A failed final
server refresh is reported as unconfirmed, not as a successful save. Screenshot
writes still span multiple Apple API requests and are not an atomic transaction;
partial upload failures require inspecting/refetching the remote result before
retrying. No automatic removal of suspected duplicates is performed.

Read-only investigation of Mühlenstein 1.4.1 on 2026-10-19 found five screenshots
per device set in all eight localizations, with distinct source checksums within
each set. Downloaded German first/fifth assets were different (gameplay/WLAN).
This does not establish the cause of the reported public Store duplication. The
re-upload and filename-fallback defects existed in pre-maintenance code; the
reported 409 itself is Apple's refusal to delete an already submitted screenshot.

Policy references checked on 2026-10-19:
- [Version screenshot editing](https://developer.apple.com/help/app-store-connect/manage-app-information/manage-your-app-store-assets)
- [Editable properties](https://developer.apple.com/help/app-store-connect/reference/app-information/required-localizable-and-editable-properties/)
- [Version/review information](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/)
- [IAP review information](https://developer.apple.com/help/app-store-connect/manage-in-app-purchases/view-and-edit-in-app-purchase-information)
- [Product states](https://developer.apple.com/help/app-store-connect/reference/in-app-purchases-and-subscriptions/in-app-purchase-statuses)
- [Subscription groups](https://developer.apple.com/help/app-store-connect/manage-subscriptions/offer-auto-renewable-subscriptions)

These are rules for Blitz's existing version-scoped API, not a claim that Apple's
new Asset Library or live creative-asset workflows can never change assets.
The audit also inspected Release, pricing, TestFlight, reviews and analytics:
read-only views stay read-only, and app pricing/beta information do not acquire
an inappropriate live-version lock. Account permissions and further server
constraints still apply; tests do not attempt real Store mutations.

Validation: 177 local Swift tests, including editability matrices, stale-status,
failed-read and changed-target checks, unchanged product review notes, and the
remote screenshot upload/preview regressions. A pre-existing parallel MCP test
race was fixed by placing each test's detached launcher in its temporary directory,
rather than rewriting the live user installation. The signed 1.0.47 release build,
strict/deep codesign verification and ASC helper RPC/CLI contract check passed.
Installed UI checks confirmed Mühlenstein 1.4.1 has five distinct previews, no X
controls, disabled Save/upload, locked name/category/URLs/age rating, and available
copyright/review-contact fields. CleanVersion's existing Prepare for Submission
version retains editable name and screenshot Upload controls. Unchanged TestFlight
Beta Info has disabled Save. No Store writes, submissions or uploads were made.
GitHub Maintenance checks remains disabled_manually; no cloud job was started.

## 1.0.46 — release workflow from the overview

In 1.0.46 the overview had one **Neue Version anlegen** button (replaced by the
two explicit paths in 1.0.48). It opened a read-only local build preview; opening or cancelling the sheet does not create a Store version.
**Prüfen und veröffentlichen** starts the configured coding agent in the built-in
Blitz terminal with the bundled [release workflow](src/resources/release-automation.md).
This is an agent-assisted workflow, not a background scheduler or a deterministic
ASC job engine. The existing agent permission settings are retained. Missing
facts or credentials can require interaction in that terminal. In 1.0.46 the old
manual version form remained available through **Manuell …**; 1.0.48 replaces
that nested entry with its own draft action.

The preview scans the linked project off the UI executor, with entry/depth/count
limits. It excludes simulator and other-bundle apps, reads archived products,
does not follow escaping symlinks, and marks IPA/PKG identity as unverified.
Truncation is shown explicitly. Numeric version comparison is only a hint:
the workflow must establish fresh Store state, artifact identity/provenance and
unreleased changes before making a release. No new confirmed state means no-op.
It prepares version/build numbers, runs project checks, creates truthful release
notes in the existing locales, uploads, verifies readiness and submits with
`AFTER_APPROVAL`. Apple still performs its review before publication.

The target is captured independently of dashboard navigation. The launch rejects
a changed app/project/platform, and repeated starts reuse that target's live
agent session. The workflow instructs the agent to maintain an exclusive project
lock plus durable state/report in `.blitz/release-automation/`, reconcile uncertain
server outcomes, and resume missing steps without duplicate uploads/submissions.
These cross-process release checks are agent instructions, not Swift-enforced
transaction guarantees. Do not represent a waiting-for-review version as live.

GitHub's check annotation for run `39277985967` confirmed that the job never
started because of the account payment/spending restriction. `Maintenance checks`
is disabled on the fork and its source now has only `workflow_dispatch`.
Consequently maintenance pushes/PRs no longer produce these automatic failure
emails. No billing settings or account-wide notification preferences changed.
Local tests and the weekly local ASC update preparation remain in use.

Validation: 164 Swift tests passed, including seven release-workflow regressions.
The Developer-ID-signed release bundle, strict signature verification and bundled
ASC protocol/CLI contract passed. Version 1.0.46 was installed and the actual UI
checked: one overview action, correct canonical project and configured Codex
agent, newest numeric versions/builds first, explicit incomplete-scan warning,
manual fallback and cancellation without creating a version. A transient Store
read failure recovered with Retry. No agent-driven release, real upload or review
submission was executed during validation; the complete Apple release lifecycle
therefore remains unverified end to end. The seven new tests check local inventory,
target identity, session reuse and prompt/resource integration, not agent behavior
or Apple's acceptance of a future release.

## Build and validation

### Xcode 27 / Blitz 1.0.41

The selected Xcode's Device Hub replaces Simulator.app on Xcode 27. Blitz resolves
the viewer from `DEVELOPER_DIR` or `xcode-select -p`, and opens the selected device
in its own compact window using Device Hub's registered `devices:///device/open?id=`
URL handler. This route was verified against the locally installed Device Hub;
it is not a guarantee of a stable Apple API. Older Xcode installations retain
the Simulator.app path and `-CurrentDeviceUDID` launch argument.

Device Hub's capture is restricted to the uniquely named selected device window.
Accessibility provides the actual device screen rectangle, excluding both its
header and bottom controls. Device Hub exposes host and remote accessibility
containers with equivalent screen bounds (within half a point); those count as one
screen, while different candidate rectangles remain an error. A newly opened
window gets a bounded layout retry; permission failures are not retried.
If permission or an unambiguous screen rectangle is
unavailable, Blitz reports the issue instead of sending incorrectly mapped
touches. Changes to Device Hub's accessibility hierarchy may require adapting
this integration. Only the affected permission offers a System Settings action.

On Apple Silicon with macOS 15+ and Xcode 26+, the installer now refreshes the
official IDB companion to **1.7.6**, including when Python's CLI already exists
and during app updates. `scripts/pkg-scripts/install-idb-companion.sh` pins the
release SHA-256, preserves the complete Resources tree and a backup of the prior
installation. Other hosts retain the legacy companion. This fixes the obsolete
1.1.8 companion's SimulatorKit path on Xcode 27. The existing Python client is
unchanged. A manual local app-copy installation can run the same helper script:

```sh
bash scripts/pkg-scripts/install-idb-companion.sh "$HOME/.blitz/idb-companion"
```

Blitz's IDB subprocesses receive only a small environment allowlist, because old
companions log their inherited environment. Agent and App Store credentials are
excluded. The Metal screen's input overlay uses a native AppKit event surface;
SwiftUI's drag recognizer did not deliver taps reliably above the Metal view.
The Simulator view starts a companion for the chosen simulator on its own private
UNIX socket. It does not reuse IDB's global connection cache or enumerate physical
devices; both caused startup failures during Xcode 27 verification. Concurrent
first inputs share one serialized startup. Leaving the view stops only its own
helpers; the pinned companion also exits after 60 seconds without requests.
Late input tasks retain their originating session and UDID and cannot restart a
closed session. A temporary invalid Device Hub AX tree during capture receives a
bounded retry with touches suspended; it does not immediately stop the image.

Validated locally on Xcode 27 with 131 Swift tests, three offline installer
checks, a release build, strict code-signature verification and the bundled ASC
protocol/CLI contract. The installed Developer-ID-signed release starts without
renewed permission prompts and accepts Settings taps and Home input. The full
UI pass also verified scrolling, resize with correct touch mapping, reopening
the selected compact window, and preserving selection across normal quit/reopen;
other simulators retained their names and running states.

The separately installed iPhone MCP package is unchanged. Its handshake was
checked, but device actions through that package and physical iPhones were not
part of this UI verification. Its automatic IDB discovery still uses the global
connection cache/all-target enumeration; the private simulator connection above
applies to the Blitz app only.

Initialize the pinned submodule and install Go as specified by its `go.mod`:

```sh
git submodule update --init --recursive
swift test --build-system native
BLITZ_SWIFT_BUILD_SYSTEM=native \
CODESIGN_TIMESTAMP=none bash scripts/bundle.sh release
```

The `native` build engine avoids requiring the optional Metal toolchain with Xcode 27. It is deprecated by Swift and is a local compatibility fallback; with the Metal toolchain installed, use the default engine. `BLITZ_SWIFT_BUILD_SYSTEM` is optional and does not change the default build engine.

Without `APPLE_SIGNING_IDENTITY`, the bundle is ad-hoc signed, not notarized. Existing Keychain or macOS permissions may require approval for the rebuilt app. The default build compiles the pinned ASC source with the Blitz adapter. `BLITZ_ASCD_PATH` accepts a prebuilt helper only if its protocol and pinned version match. See `helpers/asc-overlay/README.md` for provenance and Go tests.

For local installations, prefer the maintainer's existing personal Developer ID
Application identity via `APPLE_SIGNING_IDENTITY`. Keeping that signing identity
and bundle identifier stable lets macOS recognize subsequent builds. CI can
continue to use ad-hoc signatures without access to private keys. Signing alone
does not notarize the app; do not create, purchase, or export certificates as a
routine build step. A first switch from ad-hoc signing can need renewed consent.

When replacing the official signed app with a local build, macOS can retain the
original app's signing requirement even when Screen Recording appears enabled.
If the `tccd` log reports `Failed to match existing code requirement` for
`com.blitz.macos` and `kTCCServiceScreenCapture`, ask the user to remove the old
Blitz entry in Privacy settings, add `/Applications/Blitz.app` again, and approve
the current app before fully quitting and reopening it. Do not reset unrelated
apps' privacy permissions or claim that toggling the old entry necessarily fixes
the signature mismatch.

## One ASC implementation

Blitz installs its current helper at `~/.blitz/bin/ascd` and a CLI wrapper at
`~/.blitz/bin/asc`. To use this CLI from a general terminal, a wrapper in a
PATH directory can execute `"$HOME/.blitz/bin/asc" "$@"`. A separate official
ASC executable and additional `asc-upstream`/`asc-blitz` aliases are unnecessary.

The Blitz wrapper reuses its existing API-key profile via `ASC_CONFIG_PATH` and
`ASC_BYPASS_KEYCHAIN`. Validate with `asc auth status --validate`; do not copy
credentials or start a new login as a routine migration. Check `command -v asc`
and `asc version` when investigating PATH conflicts. Updating ASC does not itself
extend Apple web-session lifetime; the persistent WebKit fix is separate.

## Devices and MCP

Keep the existing `blitz_macos` and `blitz-iphone` Codex server names when moving their settings into `~/.codex/config.toml`; project settings can override global settings. Do not launch duplicate servers under new aliases. The iPhone server is a separate npm project and can also be used without the Blitz GUI.
