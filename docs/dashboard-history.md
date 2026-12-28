# Git history on the dashboard

Hover over a differing version line to see up to five recent commits affecting
app files since the last confirmed App Store submission for that platform.
Click the line for all commits in that comparison, including changes to
documentation, project settings, tests, tooling and store metadata. The rest
of the card opens the project as usual. The categories come from file paths.
A mixed commit stays visible even if its title sounds cosmetic.

- When the version and build match, the card keeps its usual help.
- A newer App Store version or build gets a short notice. Versions are compared
  numerically before build numbers, which can restart with a new version.
- For a newer local project, Blitz needs a submitted store version and an
  exact match between its Apple build ID and a Git commit. The comparison
  excludes that commit and includes subsequent committed work through the
  current checkout. Each page uses the same two revisions.
- Uncommitted files stay out of both views. A TestFlight upload or a draft
  awaiting submission never advances the baseline. A draft can still appear
  on a card without an earlier submission.
- Missing, conflicting or unconfirmed evidence leaves the hover preview
  hidden. Click a differing submitted version for a short explanation. An
  empty comparison also stays hidden.

## Matching a build

Blitz reads Git locally on demand. The comparison requires the selected
platform's App Review or distribution state, the Apple app ID, bundle ID,
platform, build number, Apple build ID and a unique ancestor of the local
commit. The selected store version and the binary marketing version can differ.
A version tag, an upload reservation, an estimated match or an unverified
checkout is insufficient. A failed dashboard refresh suppresses comparisons
for the affected apps.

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
