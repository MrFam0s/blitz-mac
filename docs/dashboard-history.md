# Git history on the dashboard

Hover over the version line when the linked Xcode app and the selected App Store
Connect version or build differ. Click the line to keep the full history open.
The rest of the card still opens the project. Each platform uses its own link.

The preview shows up to five recent commit subjects that touch potential app
files. The full view also includes documentation, project settings, tests,
tooling and store metadata. These groups are based on file paths. They cannot
tell whether a change affects users. Mixed changes stay visible. The view
shows the current page count with a plus sign when more commits are available.
Uncommitted changes and commits after a known local build are listed separately.

Blitz reads Git locally on demand. No GitHub token or network request is needed.
It retains a small in-memory cache of immutable commit ranges. The dashboard
always uses the build attached to the displayed store version, even if a more
recent TestFlight build exists.

## Matching a build

Blitz checks the Git revision before and after archiving. A verified IPA or PKG
export gets a private receipt under `~/.blitz/build-history/`. On upload Blitz
matches the exact bytes by SHA-256 and records the Apple build ID when available.
The upload reservation ID alone is insufficient. Files chosen outside the
pipeline are never assigned the current revision simply because they were
uploaded from that checkout.

A clean, unique match uses the Apple app ID, bundle ID, platform, build number,
build ID and commit ancestry. The store draft and binary marketing versions can
differ. A dirty checkout, an export without confirmed upload or a project tag
whose historical app configuration matches the version and build can give an
**estimate**. An unresolved comparison shows recent local history instead.
Missing Git or incomplete history never prevents a release.

The bundled `blitz-release` skill describes how to retain the official CLI's
`xcode archive --project --source-provenance`, export and upload JSON in a
separate, Git-ignored `.blitz/build-history/APPID-PLATFORM-BUILDNUMBER-UNIQUE/`
directory per run. These provide estimates because the CLI receipts lack the
Blitz export-to-upload digest check. Do not mix receipts or repeat uploads.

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
