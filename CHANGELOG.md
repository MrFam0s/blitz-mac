# Changelog

## 1.0.101 (build 135)

- Review simulator storage, project assignments and last use in Settings → Maintenance. Set separate inactivity periods for primary and additional devices, or protect individual simulators.
- Check for inactive simulators at launch at most once a day. The sidebar also warns when less than 20 GB is available.
- Confirm each reset individually. Blitz rechecks the selected device and its project before erasing its contents. Running and ambiguously assigned simulators stay protected.

## 1.0.101 (build 134)

- Inspect localized organic search placements and place approved images or videos in editable drafts through MCP or `blitz-neo search-media`.
- Verify the original asset before changing media type, restore it after a confirmed rejection when safe and retain a recovery record for interrupted changes.
- Check every localized search placement during release preparation, validation and final submission. Compare planned asset IDs with the draft using `expectedSearchMedia`.

## 1.0.101 (build 133)

- Allow an app version to proceed while Apple reviews a separate submission containing only verified Asset Library videos or images.
- Point to App Review when a competing submission or draft is open. Keep the retry lock for writes whose outcome is unknown.

## 1.0.101 (build 132)

- Switch between App Store and TestFlight comparisons on the dashboard. Each platform uses its latest valid, unexpired beta upload. Store status and submission history stay independent.
- Show committed changes since the selected TestFlight build when the upload maps to a verified Git revision, including projects linked into a subdirectory of a repository.

## 1.0.101 (build 131)

- Show committed changes since the last verified App Store submission for each platform. Keep the preview hidden for drafts, uncertain matches and empty comparisons. Show a short notice when the store is ahead.
- Recognize earlier project release reports and keep the comparison fixed while loading more commits.

## 1.0.101 (build 130)

- Hover over an App Store Connect and local version difference to see recent project changes. Click for full Git history, including documentation and project settings.
- Remember source revisions for Blitz archives and match uploaded IPA and PKG files by digest. Distinguish exact Apple build matches from estimates and uncommitted changes.

## 1.0.101 (build 129)

- Match Apple Developer contact fields in German and English even when the topic is outside the form. Keep related apps separate and explain which check prevented a preview.

## 1.0.101 (build 128)

- Finish Apple's sign-in for a review inquiry inside the contact window. Recheck the account and build before displaying the filled draft. Stop if Apple repeats the challenge.

## 1.0.101 (build 127)

- Keep the message editor open while confirming the Apple Account. A fresh preview checks the current submission before sending.

## 1.0.101 (build 126)

- Prepare and check new App Review requests in Blitz using Apple's topic-specific contact forms. Open Safari only on request.
- Preview a form, authorize the exact message and read a delivery receipt through the release CLI or MCP. A missing confirmation prevents automatic resending.

## 1.0.100 (build 125)

- Contact Apple from the review timeline. Prepare a status inquiry or an expedited request with the verified submission details, then finish it in Apple's form. Edit German or English drafts manually or use optional on-device writing assistance.
- Read and reply to an existing App Review conversation for unresolved issues. Blitz checks for a changed target, new messages and existing drafts before sending. It records delivery separately from the release and checks for a reply after an interrupted request.
- The same workflow is available through `blitz-neo review`, three MCP tools and the bundled `blitz-release` skill.

## 1.0.99 (build 124)

- The dashboard compares the displayed App Store Connect version and build with the linked Xcode app target for each platform. It highlights only confirmed differences and refreshes the local numbers when you return to Blitz Neo.
- The comparison also reads simple, project-local target xcconfig files. Ambiguous targets and unresolved settings do not trigger a difference.

## 1.0.99 (build 123)

- The dashboard shows the version and attached build for each platform's displayed App Store status. Shared iOS and macOS listings show both platforms separately. Local projects use the matching Xcode application target when its settings are unambiguous.
- MCP discovery works while Blitz Neo is closed. The first tool call launches the app as needed. Dedicated project simulators are named and verified in Device Hub.
- Blitz Neo and the bundled CLI now share ASC 7.21.3.

## 1.0.98 (build 122)

- Downsample project and App Store Connect icons to the actual display resolution so fine lines stay smooth at small sizes.

## 1.0.98 (build 121)

- Use the active iPhone Duo display reported by AXe for the live preview and touch checks. This restores the preview on simulators where idb cannot discover the display and prevents input on a different panel after folding.

## 1.0.98 (build 120)

- Recover project simulators after an Xcode or runtime change. Blitz keeps compatible devices and can reconnect an exact match or create an empty replacement on request. Opening the simulator tab or listing devices never starts or creates one.
- Check, repair or start a simulator from MCP by project and profile. Primary, Duo and screenshot devices can be managed separately. Selecting a device now requires a project ID and saves the choice without starting it.
- The bundled simulator skill follows the verified selection. The optional iPhone MCP 0.1.18-blitz.5 releases its own idle and unavailable helpers while protecting active and shared sessions.

## 1.0.97 (build 119)

- Inspect, pause and restore one In-App Purchase in Monetization, through the new Blitz Neo iap commands or through MCP. The previous territories and future-country setting are saved on this Mac. Blitz checks the product and reads back the result.
- Joint review supports an explicitly selected In-App Purchase that should stay off sale. Missing availability and incomplete selections remain blocking.
- The bundled release skills explain sale changes and review without sale. Blitz Neo and the CLI now share ASC 7.20.0.

## 1.0.96 (build 118)

- The iPhone MCP can start an app on its project simulator with launch arguments such as `--demo`. Pass the simulator UDID and `launchArguments` to `launch_app`. An empty array restarts the app without arguments. Omitting the field keeps the previous activation behavior.
- The bundled simulator skill and project instructions explain how to launch and verify demo and test modes.
- Blitz Neo and its CLI now share ASC 7.15.0. An unanswered age rating questionnaire produces one blocking issue. For partially completed questionnaires, validation identifies the missing answers.

## 1.0.95 (build 117)

- The overview, submission dialog and final submission check use the same screenshot requirements for the build being checked. If iPad support is unknown and no delivered iPad screenshot is available, all three treat the requirement as unverified. A verified iPhone-only build needs no iPad screenshots.

## 1.0.94 (build 116)

- Blitz checks the saved Apple web session at startup and when a chat requests authentication. A verified session for the requested account, provider and capabilities can be reused without interrupting the user.
- Settings → Integrations shows the Apple account and the last session check. Choose **Sign in again** to open Apple’s sign-in window.

## 1.0.93 (build 115)

- Release preparation identifies the earlier operation when an uncertain submission blocks a different version or build.
- The release workflow checks the public Store version and its attached build before preparing a confirmed replacement. The previous operation retains its submission history.

## 1.0.92 (build 114)

- The agent opened from the readiness checklist receives the selected App Store record and the local Blitz tool names. For Content Rights it can read the declaration with the bundled ASC CLI.
- Terminal sessions without a linked project receive Blitz’s Store instructions. Project instructions and the bundled release skill cover individual Store checks as well as submissions.

## 1.0.92 (build 113)

- Store-only apps can display their uploaded build icon in the dashboard and version overview before a build is attached to the Store version.
- The screenshot editor and readiness checklist recognize medium and large iPhone galleries. The checklist distinguishes delivered screenshots, missing requirements and unknown device support.
- The overview checks whether Apple has published the app’s privacy details using the existing session.

## 1.0.91 (build 112)

- Blitz Neo and its terminal CLI now use ASC 7.9.0. Preview video and age-rating workflows explicitly select the app that owns the version.
- This build also includes the platform-specific customer review replies introduced in build 111, both in the app and through MCP.

## 1.0.90 (build 111)

- Reply to customer reviews and edit existing replies in **Insights → Reviews** or from a project chat using the Blitz Neo MCP. The reviews list and its App Store Connect link follow the selected iOS or macOS platform.

## 1.0.90 (build 110)

- App chats can use Blitz Neo to read and file mainland China declarations, upload localized preview videos and set their posters, and check or change storefront availability.
- The bundled release instructions use the registered project and Apple account for each operation. After a Store edit, the chat can verify the original version and build through Blitz.

## 1.0.89 (build 109)

- Release validation checks the mainland China storefront and Apple’s AI-generated content declaration and security assessment for the selected app. It reports each outstanding requirement before adding the version to review.
- When Apple refuses to add an item to a review draft with HTTP 409, Blitz clears the earlier readiness result and requires a fresh validation of the same draft before continuation.

## 1.0.88 (build 108)

- Age-rating checks cover Apple’s Shared Location and Dating and Relationships
  questions. An explicit “No” counts as a completed answer.
- When those missing answers are completed after preparation, the release CLI
  and MCP can renew the confirmation for the existing review draft. Blitz
  verifies the updated questionnaire and rechecks readiness before submission.

## 1.0.87 (build 107)

- Blitz stays open if a chat disconnects while you are signing in to Apple.
- If the App Store Connect or simulator helper disconnects, Blitz reports the
  failed request. A new request can reconnect without repeating the earlier one.

## 1.0.86 (build 106)

- Store updates can proceed when Apple retains empty review drafts without a
  platform. Blitz checks that each draft belongs to a published, older version
  of the same app and platform. After an interruption, Blitz can resume the
  recorded draft for the update.

## 1.0.85 (build 105)

- The update dialog reads release notes from the default branch and displays
  entries whose version heading includes a build number.
- When you return to the Simulator tab, a stopped device waits for **Start
  simulator**. Blitz can reconnect to a running device and show its preview.
- Blitz and its iPhone MCP can identify the active iPhone Duo display when
  taking screenshots in book posture with a compatible AXe installation.

## 1.0.84 (build 104)

- Returning to the Simulator tab reconnects to the running project simulator
  when its preview is available. Use **Start simulator** to boot a stopped
  device or **Open preview** to reopen its viewer window.

## 1.0.83 (build 103)

- Blitz and its iPhone MCP use a compatible AXe to identify the active iPhone
  Duo display when saving a screenshot, including in book posture. The MCP
  returns the captured panel’s role and identifiers alongside the original PNG
  path and preview.
- The Simulator tab offers to restart a stopped project simulator or reopen a
  closed preview. Permission settings appear only for a permission error.

## 1.0.82 (build 102)

- Blitz and its macOS MCP can fold the selected project’s iPhone Duo using an
  installed copy of AXe with hinge support. AXe targets the simulator by UDID
  and reports the measured angle and active display after the transition.
- On Macs without compatible AXe, Blitz can still operate Xcode’s Device Hub
  when authorized under Accessibility.

## 1.0.81 (build 101)

- Importing or creating an app installs the project simulator skill for Codex
  and Claude Code. Existing registered projects receive it when Blitz starts.
- App chats use the project's simulator for iOS and iPadOS tests, UI interaction
  and full-resolution screenshots. Native macOS targets use the Mac.

## 1.0.80 (build 100)

- Use a project’s selected iPhone or iPad simulator in Blitz. On iPhone Duo,
  change the fold position and interact with the active display in a flat preview.
  The camera button saves a full-resolution PNG.
- App chats can request a Duo pose and capture the active, outer or inner display.
  The screenshot preview and touch coordinates follow the orientation of that display.
- Import outer and inner screenshots into one iPhone Duo set per Store language.
  Blitz validates the four native sizes and keeps same-named images separate.

## 1.0.80 (build 99)

- Sort dashboard apps by name, status or date in either direction and remember
  the selection. Dates use changes observed by Blitz, falling back to the newest
  version draft's creation date; unknown dates remain last.
- Label each dashboard entry with its known platforms, distinguishing macOS,
  iOS and shared Store listings without combining separate app records.
- Keep dashboard rows in place while refreshing. Show names, platforms and status
  in a compact grid with direct controls for sorting and reversing the order.
- Add a color dot after each dashboard status and a size slider for app icons
  and text. Icons start at 56 points and the dashboard remembers the chosen size.
- Group dashboard apps by platform with a shared sort order inside each section.
  Apps that support both iOS and macOS appear once in their own section.

## 1.0.79

- Update the shared ASC app/CLI helper from 6.6.1 to 7.2.0, retaining the Blitz
  protocol adapter and selected-account binding.
- Adapt readiness and session import to ASC 7 and prevent inherited token
  commands or web brokers from overriding the app account.
- Publish build 94 as a regular Apple Silicon DMG, including the login recovery,
  complete review communication and guarded resubmission fixes from 1.0.76–1.0.78.

## 1.0.78

- Distinguish App Review replies, corrected review items awaiting resubmission,
  and a confirmed queued review. Keep undated drafts visible and show incomplete
  review data as unverified.
- Prepare and confirm exact rejected-item corrections through the shared native,
  CLI and MCP release workflow, then resubmit the existing review. Preserve
  accepted items, app/build identity, product selection and the original journal.
- Remove duplicate overview submission actions and explain the remaining step
  consistently in German and English. Update the bundled release skill.

## 1.0.77

- Show app-wide App Review messages even when Apple provides no version marker.
  Keep unassigned conversations separate from confirmed version/platform matches.
- Read Apple's version relationships and distinguish reviewer messages from
  developer replies. Recover this metadata from existing local archives.
- Preserve cached messages during refresh failures and provide explicit refresh
  and App Store Connect actions instead of incorrectly reporting no feedback.

## 1.0.76

- Keep the Apple sign-in page visible and interactive while it loads. Report
  stalled page loads or browser callbacks instead of waiting indefinitely.
- Reload the login window without deleting its saved browser authentication.
  Ignore late callbacks after cancellation, reload or a browser-process crash.
- Switching accounts opens a fresh isolated browser store immediately; delayed
  cleanup cannot erase the new account's cookies or block the new login.

## 1.0.75

- Allow an explicitly prepared resubmission after App Review corrections through
  the shared release CLI and MCP workflow. Reuse the existing review and its exact
  app, build and purchase/subscription selection; preserve the original journal.
- Distinguish the previously acknowledged submission from the current Apple
  review state. Unknown final-send outcomes still require read-only reconciliation.
- Publish build 90 as a regular, signed and notarized Apple Silicon DMG release.
  Updates are installed manually from the DMG; the legacy in-app updater does
  not install this format.

## 1.0.74

- Support German and English, selected automatically from macOS or in Settings.
- Recognize modern Xcode JSON5 projects and distinguish app targets from tests,
  frameworks and extensions while preserving Bundle-ID spelling and case.
- Simplify app identity selection and unify import, setup and release dialogs.
- Inspect project paths only after confirmation, avoiding scans while typing.

## 1.0.73 — first Blitz Neo public preview

- Share the maintained AmoSystems fork as an Apple Silicon download with its
  own identity, interface, CLI/MCP release workflow and project-specific simulators.
- Submit app versions together with explicitly selected in-app purchases,
  subscriptions and subscription-group metadata, preserving exact selection and
  recovery of existing review drafts.
- Stabilize review-image fingerprints against Apple's rotating download tokens
  and recognize fully verified selected purchases that are ready for submission.
- Prepare a signed drag-and-drop DMG instead of running the legacy installer.
  The download does not install simulator runtimes or change Xcode selection.
- Enforce the declared minimum macOS version for bundled native binaries and
  include dependency license notices in the application.
- Refresh public documentation and contribution instructions. The detailed
  changes between the earlier fork builds and this preview are in MAINTENANCE.md.

## 1.0.42 (maintenance fork)
- Bundle a pinned, tested iPhone MCP maintenance package instead of installing npm latest.
- Isolate simulator IDB connections, confirm completed inputs, bound failures and release helpers on disconnect.
- Require explicit selection among multiple booted simulators; exclude Xcode 27 simulated devices from physical-phone discovery.
- Use actual simulator dimensions and the maintained companion for screenshots and UI scans.
- Respect German and US simulator keyboard layouts, including German umlauts; reject unsupported text before sending any input.

## 1.0.41 (maintenance fork)
- Open the selected simulator in Xcode 27 Device Hub, while retaining the legacy Simulator launch path for older Xcode installations.
- Use the actual Device Hub screen bounds for capture and touch coordinates, excluding its top and bottom controls.
- Show permission settings only for the relevant screen-recording or accessibility failure.
- Restrict GitHub jobs to free public standard runners, without Actions artifact uploads or Go caches.

## 1.0.40 (maintenance fork)
- Run Swift regressions, ASC transport/protocol/CLI checks, and a verified release bundle on maintenance pushes and pull requests.
- Remember each project’s simulator, start it only when needed, and preserve running devices when switching or quitting Blitz.
- Bind simulator capture to the selected device; reject ambiguous windows instead of displaying another device.
- Show dashboard refresh failures, partial status failures, saved-data age, and retry/settings actions.
- Preserve cached statuses on failed requests and ignore results from obsolete account or project requests.
- Fix resource discovery under Swift Testing and portable ASC source extraction.

## 1.0.39 (maintenance fork)
- Remove the three-dot menus from dashboard app cards; Remove and Restore remain available by right-clicking each card.
- Hide automatic keyboard focus effects in the SwiftUI interface while keeping keyboard navigation available.

## 1.0.38 (maintenance fork)
- Remove apps from My Apps through their menu without deleting local projects or App Store Connect records.
- Keep hidden apps hidden across refreshes and restarts; restore them through Undo, Hidden Apps, or an explicit re-import.
- Search the dashboard by app name or bundle ID, with clearer app labels and accessible card actions.
- Show local projects even before ASC apps load or when the ASC account has no apps.
- Keep dashboard actions in a footer so they do not cover app cards; overview counts exclude hidden apps.

## 1.0.37 (maintenance fork)
- Build the embedded ASC helper against official ASC 5.15.0, sharing that version with Blitz's CLI wrapper.
- Retain Blitz's JSON-lines protocol and full HTTP responses while applying current upstream target validation and redirect protection.
- Respect globally configured Blitz MCP servers without rewriting project-level Codex settings.
- Pin and verify the ASC source/version in the build, with retained license and provenance.

## 1.0.36 (maintenance fork)
- Remember Apple sign-in browser state and provide an explicit account-switch reset.
- Stop logging login cookie value fragments and account email addresses.
- Handle gzip-encoded Apple web API responses in embedded ASC skills.
- Avoid duplicate external agent launches while preserving retry after failure.
- Repair stale test fixtures and support an explicit Swift build engine override.
- Use this fork as the update source. See MAINTENANCE.md for build and signing limitations.

## 1.0.35
- Blitz now detects all of your apps in App Store Connect and imports them into the dashboard, no more manual bundleID setup for existing projects. 
- Screenshot tab has been greatly simplified 

## 1.0.34
- Security updates
- Onboarding Improvements
- Simplified UI: Merge app details and store listing tab into one

## 1.0.33
- Fixed codex breaking in built-in terminal
- Show Review messages only when the attached version is selected in Overview tab
- Lots of bug fixes
- Minimal usage analytics to improve Blitz - no personal info whatsoever logged

## 1.0.32
Features
- Live gesture visualization overlays to see agents tap/swipe on simulator
- Automatically discover bundle IDs when importing projects already on App Store

Bug fixes
- Improved release version selection/update flow by ignoring stale historical versions when choosing defaults
- Improved imported project metadata/icon hydration and local blitz-iphone MCP command resolution

## 1.0.31
- New App Wall showing average review time, rejection ratio, and # rejects until success
- Version-aware ASC release workflow with create/update flow and unified version picker
- Better ASC diagnostics, fetch resilience, and project switching reliability
- Dashboard and app grid polish, plus improved launch logging

## 1.0.30
- New built-in terminal 
- New Dashboard and App navigation
- Project switching performance improvements
- Share ASC auth between asc-cli and Blitz MCP tools  
- Improved release/update reliability and simulator behavior
- Localization fixes (screenshot, store listing, overview tab)

## 1.0.29
- Faster App Store Connect setup with improved onboarding, credential entry, and bundle ID guidance
- Better review workflows with rejection feedback in Overview and Review, plus a submission history timeline
- More reliable ASC automation: pricing fixes, auth/session handling, screenshot support, and terminal fallbacks
- Release pipeline improvements including Intel builds, leaner packaging, and better Codex/MCP project setup

## 1.0.26
- ASC CLI skills: auto-provision 21 App Store Connect skills into each project's .claude/skills/
- Auto-install asc CLI if not present on the system
- Fix Apple ID email not captured during auto-create flow (sync XHR + ephemeral URLSession fallback)
- Auto-create via Claude Code now cd's into project dir so skills are discovered
- Fix shell injection in Terminal launch for auto-create flow

## 1.0.25
- Add App Store rejection feedback 
- Screenshot track-based workflow: arrange, reorder, and sync screenshots to ASC
- Paginate in-app purchases and subscriptions (up to 200 per page)
- App store review agent for Claude Code available in Blitz projects
- New MCP tools: screenshots_add_asset, screenshots_set_track, screenshots_save, get_rejection_feedback

## 1.0.24
Mac App Support! Now you can import or create macOS applications and upload to the App Store. 

## 1.0.23
- Improve auto-update UX: faster dialog, indeterminate progress, no admin prompt

## 1.0.20
- Better instructions for App Store Connect API key generation

## 1.0.19
- Hardcode FPS to 50

## 1.0.18
- MCP tool bug fix

## 1.0.11 
- Clear TCC bug fix

## 1.0.10
- Simulator bug fixes and pkg script fix

## 1.0.9
- Fix MCP bridge dropping responses when Claude Code sends notifications (root cause of asc_fill_form hanging)
- Fix App Store build for Xcode 26 (manual distribution signing, export method "app-store")
- Add early guard when provisioning profile is missing from app_store_build
- Fix MCP server rejecting notification messages that have no JSON-RPC id
- Add --max-time to bridge script curl to prevent silent hangs
- Add RN project template, remove warm-template logic
- Fix screenshot counts showing 0 in submission readiness
- Fix sidebar push caused by HSplitView in detail views

## 1.0.8
- Test Auto Update UI fix
## 1.0.7
- Auto Update UI fix 

## 1.0.6 
- Test Auto-Update Logic 

## 1.0.5
- Bug fixes

## 1.0.4
- Bug fixes

## 1.0.3
- Fix app crash on launch caused by Bundle.module failing to locate SPM resource bundle in .app
- Add auto-update: app checks for updates on launch and can download/install in-place
- Embed pkg-scripts in .app bundle for auto-updater to run postinstall on update

## 1.0.2
- Initial release of blitz-macos: native Swift rewrite of Blitz
