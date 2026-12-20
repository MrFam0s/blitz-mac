# Maintained iPhone MCP

Official upstream: https://github.com/blitzdotdev/iPhone-mcp (MIT).
Pinned source: **0.1.18**, commit `3259f756279cd8cb6bc507b46369111fb5672fa2`,
held as `deps/iPhone-mcp`. The upstream license is included in every package.
The local package identifies itself as **0.1.18-blitz.5**.

`maintenance.patch` contains the source changes and regression tests. Build with
the Node/npm pair in `config/node-toolchain.json` using
`bash scripts/build-iphone-mcp.sh`. This exports the exact
upstream commit, applies the patch, installs lockfile dependencies, runs tests and
packs the result. No npm publication is required. `package-lock.json` fixes
the install dependency tree. Package metadata records the upstream commit and
overlay SHA-256. The release bundle includes the tarball
and checksum; the installer uses `npm ci --omit=dev` in a staging directory
and builds the required native addon before replacing the installed
package and retains a backup. Never replace it with `@latest` during an update.

The build validates `BLITZ_NODE_BIN` when explicitly supplied, otherwise it checks
the active Node directory followed by the installed Blitz runtime. Both Node and
npm must match the central manifest. npm 12 consumes `package-lock.json` and
excludes both lockfile names from `npm pack`. This private app distribution
explicitly includes the verified source `package-lock.json` after npm selects
the payload files, then calculates the final checksum. A conflicting legacy
shrinkwrap is rejected. Installation requires this exact lock and uses `npm ci`. See `docs/node-toolchain.md` for toolchain updates and runtime isolation.

The generated package also records an exact `allowScripts` entry for
`unix-dgram@2.0.7`. Build and installation keep dependency lifecycle scripts
disabled during `npm ci`, then rebuild only this addon. Both verify that Node
can load `unix-dgram` before packaging or replacing the existing installation.
No global npm policy is changed. The stdio startup test reports an early
process exit with bounded diagnostics instead of hiding a missing native addon
behind a timeout.

The overlay creates one private IDB companion socket per selected simulator,
without global discovery/cache or `idb kill`. CLI exit status acknowledges each
input; requests are serialized and bounded, and failed inputs are not replayed.
Text is sent directly as HID input using the selected simulator's active keyboard
preference. German QWERTZ (including umlauts) and US QWERTY are supported; unknown
layouts or unsupported characters fail before any part of the text is sent.
iOS autocorrection and smart punctuation still apply, so callers should verify
with `describe_after`. No pasteboard or paste permission is used; text travels on
stdin rather than process arguments. Subprocesses receive only OS/tool-path environment variables. EOF and shutdown
release owned helpers. Multiple booted simulators require an explicit UDID.

Each tool call holds its clients through all of its steps. Closing a session
waits for its pending calls, then releases only clients no other session uses.
Every 30 seconds the pool checks inactive companions against a read-only
CoreSimulator inventory. Two consecutive matching reports must confirm that
the UDID is missing or unavailable. New use invalidates an in-flight check.
Idle clients expire after two minutes even if the stdio connection stays open.
Cleanup signals only the child spawned for that private socket. A foreign
process holding a simulator file open is outside this pool's ownership.

`launch_app` accepts an optional `launchArguments` array with an explicit
simulator UDID. For example, `["--demo", "--title", "Demo Club"]` passes three
literal arguments after the bundle ID. The helper uses a single
`simctl launch --terminate-running-process` invocation so the selected app
reads the new arguments at startup. An empty array starts a fresh process
without arguments. Omitting the field preserves ordinary activation, including
on physical devices. Verify the mode on screen before capturing it.

`scan_ui` and display dimensions use the same companion rather than the obsolete
native ax-scan linked to old IDB frameworks.

For iPhone Duo screenshots, a compatible local AXe identifies the active panel
on the selected simulator. The native capture is bound to its display ID, UUID
and boot session, including in book posture or with a letterboxed app window.
An explicit `display: "outer"` or `"inner"` must match the active panel.
A change of panel or boot during capture fails the request. The native PNG path
and inline preview in touch coordinates remain available to existing clients.
Without compatible AXe, the CoreSimulator capture path requires an unambiguous
panel match on Duo.

Xcode 27 simulated entries in devicectl are excluded from physical phone
discovery. Physical-device control remains on the existing WDA path and
must be verified separately on hardware.

The configured executable and MCP server name stay unchanged. Existing running
MCP processes retain their loaded code until their client reconnects; fresh
sessions report `0.1.18-blitz.5` during initialize.
