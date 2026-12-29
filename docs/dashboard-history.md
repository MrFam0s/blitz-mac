# Git history on the dashboard

Use **App Store** (the default) or **TestFlight** above the dashboard cards
to choose the comparison. Blitz remembers the choice. Status, counts, sorting
and availability always describe the App Store.

- **App Store** compares against the last confirmed submission for that
  platform. A draft can appear on a card without an earlier submission.
  Neither a draft nor a later beta upload advances the submission baseline.
- **TestFlight** compares against the most recently uploaded valid, unexpired
  build for the same app and platform. Blitz reads its upload time, version
  and build number from Apple when this mode is selected. This doesn't imply
  approval or availability to any tester group. Loading, failed lookups and
  missing eligible uploads have separate labels. None uses the store draft
  as a substitute.
- A matching version and build keep the usual help. A newer remote version
  or build gets a short notice. Versions are compared numerically before build
  numbers, which can restart with a new version. In TestFlight mode a lower
  local version with a higher build number can still show committed changes
  if the uploaded source is a proven ancestor of the local checkout.

Hover over a differing version line for up to five recent commits affecting
app files since the selected build. Click it for all commits in that range,
including documentation, project settings, tests, tooling and store metadata.
File paths determine the categories. Mixed commits stay visible even when
their titles sound cosmetic. The rest of the card opens the project as usual.

The comparison starts after the source commit and ends at the checked-out
commit. Each page uses the same two revisions. Uncommitted files stay out
of both views. Missing or conflicting evidence and empty comparisons leave
the hover preview hidden. Click a differing version with an eligible baseline
for a short explanation.

## Matching a build

Blitz reads Git locally on demand. Both comparisons require the Apple app
ID, bundle ID, platform, build number, Apple build ID and a unique ancestor
of the local commit. The App Store comparison requires an App Review or
distribution state. Its store version may differ from the binary version.
TestFlight requires an exact binary marketing version and uses only upload
receipts or verified historical mappings. A version tag alone, an upload
reservation or an estimated match does not establish a baseline. A failed
dashboard refresh suppresses comparisons for the affected apps.

Blitz records the Git revision before and after archiving. A verified IPA or
PKG export gets a private receipt under `~/.blitz/build-history/`. During
upload Blitz matches the exported bytes by SHA-256 and records the Apple build
ID when available. Prebuilt files retain their original source identity.

Older projects can contain release records in `.blitz/store-V-B/release-record.json`,
`.blitz/release-V-B.json` or `.blitz/release-V[-B]/release-report.json`, where V
and B represent the store version and build number. Blitz checks the target,
submission date, state, build identity and source commit. Reports missing
version fields require matching historical Xcode settings. A dirty checkout
is excluded unless the report explicitly lists only root-level agent
instructions (`AGENTS.md` or `CLAUDE.md`) as unrelated changes. Reading a
report never changes any project or App Store data.

The bundled `blitz-release` skill describes how to retain the official CLI's
`xcode archive --project --source-provenance`, export and upload JSON in a
separate, Git-ignored `.blitz/build-history/APPID-PLATFORM-BUILDNUMBER-UNIQUE/`
directory per run. These receipts can detect a conflict. They require separate
confirmation to establish a comparison because they lack the Blitz digest
check. Do not mix receipts or repeat uploads.

## Historical records

For older releases, maintain an optional `docs/blitz-builds.json` array in
the project root. Add records only from verified build logs, upload responses
and matching source commits. Use the actual binary version, the platform code
`IOS` or `MAC_OS` and the full Git object ID. This is display evidence only.
It does not change tags, distribution or release approvals.

```json
[
  {
    "appID": "123456789",
    "bundleID": "org.example.App",
    "platform": "IOS",
    "version": "2.0",
    "buildNumber": "42",
    "buildID": "11111111-2222-3333-4444-555555555555",
    "commit": "0123456789abcdef0123456789abcdef01234567",
    "dirty": false
  }
]
```

Check whether build identifiers can be shared before committing such a file.
Keep signing material, account credentials and raw submission records private.
