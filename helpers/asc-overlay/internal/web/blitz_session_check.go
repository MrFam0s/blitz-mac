package web

import (
	"context"
	"errors"
	"reflect"
	"strings"
	"time"
)

type BlitzSessionCheckParams struct {
	Bundle                  *SessionBundle `json:"bundle"`
	ExpectedProviderID      string         `json:"expectedProviderId"`
	ExpectedNumericProvider int64          `json:"expectedNumericProviderId,omitempty"`
	ExpectedDeveloperTeamID string         `json:"expectedDeveloperTeamId,omitempty"`
	RequireDeveloperPortal  bool           `json:"requireDeveloperPortal"`
}

type BlitzSessionCheckResult struct {
	State    string                    `json:"state"`
	Evidence *BlitzSessionImportResult `json:"evidence,omitempty"`
}

func blitzCheckFailure(status string) BlitzSessionCheckResult {
	if status == "invalid" {
		return BlitzSessionCheckResult{State: "signInRequired"}
	}
	return BlitzSessionCheckResult{State: "unavailable"}
}

// Keyring.Get cannot suppress macOS authorization windows. In auto mode a
// complete primary file is authoritative. If resolving the active session
// would consult Keychain, report unknown without reading it or switching stores.
func readBlitzSelectedSession(selection backendSelection) (persistedSession, string, bool, error) {
	if selection.backend != sessionBackendFile {
		return persistedSession{}, "", false, errors.New("session backend unavailable for silent check")
	}
	session, _, key, found, err := readLastSessionBySelection(backendSelection{backend: sessionBackendFile})
	if !found && selection.fallbackKeychain && err == nil {
		return persistedSession{}, "", false, errors.New("silent check cannot resolve keychain fallback")
	}
	return session, key, found, err
}

// CheckBlitzSession inspects two independent jars. It never imports one into
// the other, changes the CLI account, or invokes upstream refresh/auto-login.
func CheckBlitzSession(ctx context.Context, p BlitzSessionCheckParams) (BlitzSessionCheckResult, error) {
	if p.Bundle == nil || !blitzSessionScopeID.MatchString(p.ExpectedProviderID) || p.ExpectedNumericProvider < 0 ||
		(p.ExpectedDeveloperTeamID != "" && !blitzSessionScopeID.MatchString(p.ExpectedDeveloperTeamID)) {
		return BlitzSessionCheckResult{}, errors.New("invalid web session check target")
	}
	candidate, _, err := p.Bundle.normalize(time.Now().UTC())
	if errors.Is(err, ErrSessionBundleUnusable) {
		return blitzCheckFailure("invalid"), nil
	}
	if err != nil {
		return BlitzSessionCheckResult{}, errors.New("invalid web session bundle")
	}
	candidate.ProviderID = p.ExpectedNumericProvider
	selection := resolveBackendSelection()
	existing, key, found, err := readBlitzSelectedSession(selection)
	if err != nil {
		return blitzCheckFailure("unverified"), nil
	}
	if !found || key != webSessionCacheKey(candidate.UserEmail) || !strings.EqualFold(existing.UserEmail, candidate.UserEmail) {
		return blitzCheckFailure("invalid"), nil
	}

	ctx, cancel := context.WithTimeout(ctx, 40*time.Second)
	defer cancel()
	native := probeBlitzSession(ctx, candidate, p.ExpectedProviderID, "", blitzASCOnly)
	if native.receipt.ASC.Status != "verified" {
		return blitzCheckFailure(native.receipt.ASC.Status), nil
	}
	scope := blitzASCOnly
	if p.RequireDeveloperPortal {
		scope = blitzWithDeveloperPortal
	}
	cli := probeBlitzSession(ctx, existing, p.ExpectedProviderID, p.ExpectedDeveloperTeamID, scope)

	// A CLI login or provider switch while the network reads were in flight
	// invalidates this observation. Do not select or restore either session.
	current, currentKey, found, err := readBlitzSelectedSession(selection)
	if ctx.Err() != nil || err != nil || !found || currentKey != key || !reflect.DeepEqual(current, existing) {
		return blitzCheckFailure("unverified"), nil
	}
	if cli.receipt.ASC.Status != "verified" {
		return blitzCheckFailure(cli.receipt.ASC.Status), nil
	}
	if native.session.ProviderID != cli.session.ProviderID {
		return blitzCheckFailure("invalid"), nil
	}
	if p.RequireDeveloperPortal && cli.receipt.DeveloperPortal.Status != "verified" {
		return blitzCheckFailure(cli.receipt.DeveloperPortal.Status), nil
	}
	cli.receipt.Outcome = "existingVerified"
	cli.receipt.Reason = "native_and_selected_cli_sessions_verified"
	return BlitzSessionCheckResult{State: "verified", Evidence: &cli.receipt}, nil
}
