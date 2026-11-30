#!/bin/bash
# Isolated adapter tests: no live Apple profile or API requests.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
GO_BINARY="${GO:-go}"
TEST_JOBS="${BLITZ_ASC_TEST_JOBS:-2}"
case "$TEST_JOBS" in
    1|2|3|4) ;;
    *) echo "ERROR: BLITZ_ASC_TEST_JOBS must be 1, 2, 3 or 4." >&2; exit 1 ;;
esac
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT
# Keep account credentials, external sign-in commands and live-test switches
# out of both Go test binaries and the production helper used for smoke tests.
for variable in "${!ASC_@}"; do
    unset "$variable"
done
export ASC_CONFIG_PATH="$TEST_DIR/absent-config.json"
export ASC_WEB_SESSION_CACHE_DIR="$TEST_DIR/web-sessions"
# Upstream's testguard preserves our isolated config for subprocesses.
export ASC_TEST_ENV_ISOLATED=1
export ASC_BYPASS_KEYCHAIN=1 ASC_TELEMETRY_DISABLED=1 ASC_SKILLS_AUTO_CHECK=0
export GOMAXPROCS="$TEST_JOBS"
# Keep verbose reporting. Ignore inherited selectors (e.g. -short) and build
# tags (integration enables live tests). A nonempty value also overrides go env.
case " ${GOFLAGS:-} " in
    *" -v "*) export GOFLAGS="-p=1 -v" ;;
    *) export GOFLAGS="-p=1" ;;
esac
python3 -B "$ROOT_DIR/scripts/test-asc-test-overlay.py"
HELPER_PATH="$(bash "$ROOT_DIR/scripts/build-asc-helper.sh")"
TEST_OVERLAY="$(python3 "$ROOT_DIR/scripts/prepare-asc-test-overlay.py" \
    --stage-dir "$ROOT_DIR/.build/asc-source" --output-dir "$TEST_DIR/overlay")"
(
    cd "$ROOT_DIR/.build/asc-source"
    "$GO_BINARY" test -p 1 -parallel "$TEST_JOBS" -count=1 -timeout=5m \
        -overlay "$TEST_OVERLAY" ./internal/asc ./internal/helper ./internal/cli/validate ./internal/validation ./internal/cli/agerating ./internal/cli/metadata ./cmd/ascd
    "$GO_BINARY" test -p 1 -parallel "$TEST_JOBS" -count=1 -timeout=2m \
        -run '^Test(Blitz(ReleaseTeam|ReleaseCompliance|Session)|ListAppCompliance|SetAppCompliance|WebAppsCompliance)' ./internal/web ./internal/cli/web
    # The upstream CLI owns the new age fields and verifies the selected app for previews.
    age_tests='AgeRating(SetAllNoneUsesSafeDefaultsAndPreservesOverrides|EditLocationAndRelationships|ViewRejectsForeignVersionBeforeDeclarationRead)'
    metadata_tests='MetadataAgeRatingPullPlanApproveApply|SparseAppFieldCommandsSendExactQueries|ValidateAgeRatingFixUsesSelectedAppInfo'
    "$GO_BINARY" test -p 1 -parallel "$TEST_JOBS" -count=1 -timeout=2m \
        -run "^Test($age_tests|$metadata_tests|LocalizationsListSelectedVersionChecksOwnership)$" \
        ./internal/cli/cmdtest
)
python3 "$ROOT_DIR/scripts/verify-asc-helper.py" "$HELPER_PATH"
