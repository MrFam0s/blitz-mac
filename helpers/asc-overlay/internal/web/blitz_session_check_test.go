package web

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/url"
	"reflect"
	"strings"
	"testing"

	"github.com/99designs/keyring"
)

func TestBlitzSessionCheckReadsBothSessionsWithoutRefreshingOrSelecting(t *testing.T) {
	for _, test := range []struct {
		name, state string
		portal      bool
	}{
		{"ASC", "verified", false}, {"Portal", "verified", true}, {"NoCLI", "signInRequired", false},
		{"WrongSelectedAccount", "signInRequired", false}, {"NativeExpired", "signInRequired", false},
		{"NativeWrongProvider", "signInRequired", false}, {"CLIWrongAccount", "signInRequired", false},
		{"CLINetwork", "unavailable", false}, {"CLIIncomplete", "unavailable", false},
		{"PortalExpired", "signInRequired", true}, {"PortalServerError", "unavailable", true},
		{"PortalWrongTeam", "signInRequired", true}, {"ConcurrentSwitch", "unavailable", false},
	} {
		t.Run(test.name, func(t *testing.T) {
			blitzImportCache(t)
			if test.name != "NoCLI" {
				blitzImportPersist(t, "cli", true)
			}
			if test.name == "WrongSelectedAccount" {
				other := blitzImportPersist(t, "other", true)
				other.UserEmail = "other@example.invalid"
				if err := writeSessionToFile(webSessionCacheKey(other.UserEmail), other); err != nil {
					t.Fatal(err)
				}
			}
			before := blitzImportSnapshot(t)
			previousFetcher, previousTransport := sessionInfoFetcher, http.DefaultTransport
			t.Cleanup(func() { sessionInfoFetcher, http.DefaultTransport = previousFetcher, previousTransport })
			var sessionReads []string
			portalReads := 0
			sessionInfoFetcher = func(_ context.Context, c *http.Client) (*sessionInfo, error) {
				origin, _ := url.Parse(olympusSessionURL)
				token := c.Jar.Cookies(origin)[0].Value
				sessionReads = append(sessionReads, token)
				c.Jar.SetCookies(origin, []*http.Cookie{{Name: "myacinfo", Value: "rotated", Path: "/", Secure: true}})
				info := &sessionInfo{Provider: sessionProviderInfo{ProviderID: 123, PublicProviderID: "PUBLIC", Name: "Fixture"}}
				info.User.EmailAddress = blitzImportEmail
				if token == "native" && test.name == "NativeExpired" {
					return nil, &sessionInfoStatusError{Status: 401}
				}
				if token == "native" && test.name == "NativeWrongProvider" {
					info.Provider.ProviderID++
				}
				if token == "cli" {
					switch test.name {
					case "CLIWrongAccount":
						info.User.EmailAddress = "wrong@example.invalid"
					case "CLINetwork":
						return nil, errors.New("unavailable")
					case "CLIIncomplete":
						info.User.EmailAddress = ""
					case "ConcurrentSwitch":
						blitzImportPersist(t, "concurrent", true)
						before = blitzImportSnapshot(t) // A concurrent login must survive the probe.
					}
				}
				return info, nil
			}
			http.DefaultTransport = blitzImportTransport(func(r *http.Request) (*http.Response, error) {
				if r.URL.Host != "developer.apple.com" || r.URL.Path != developerPortalTeamsPath || r.Method != http.MethodPost {
					t.Fatalf("unexpected call: %s %s", r.Method, r.URL)
				}
				portalReads++
				cookie, err := r.Cookie("portal")
				if err != nil || cookie.Value != "cli-portal" {
					t.Fatal("Portal must use the active CLI session")
				}
				status := http.StatusOK
				switch test.name {
				case "PortalExpired":
					status = http.StatusForbidden
				case "PortalServerError":
					status = http.StatusServiceUnavailable
				}
				body := `{"teams":[{"teamId":"DEVTEAM","name":"Fixture"}],"resultCode":0}`
				return &http.Response{StatusCode: status, Body: io.NopCloser(strings.NewReader(body)), Header: http.Header{}, Request: r}, nil
			})
			p := BlitzSessionCheckParams{Bundle: blitzImportBundle("native", false), ExpectedProviderID: "PUBLIC",
				ExpectedNumericProvider: 123, RequireDeveloperPortal: test.portal}
			if test.name == "PortalWrongTeam" {
				p.ExpectedDeveloperTeamID = "OTHER"
			}
			result, err := CheckBlitzSession(context.Background(), p)
			if err != nil || result.State != test.state || !reflect.DeepEqual(before, blitzImportSnapshot(t)) {
				t.Fatalf("state %q / error %v / wanted %q, or cache changed", result.State, err, test.state)
			}
			if (result.Evidence != nil) != (result.State == "verified") {
				t.Fatal("receipt must accompany only verified sessions")
			}
			if result.Evidence != nil {
				if !reflect.DeepEqual(sessionReads, []string{"native", "cli"}) || result.Evidence.Outcome != "existingVerified" ||
					result.Evidence.CanonicalChanged || result.Evidence.SelectionChanged || result.Evidence.AppleID != blitzImportEmail ||
					result.Evidence.ProviderID != "PUBLIC" || (result.Evidence.DeveloperTeamID == "DEVTEAM") != test.portal {
					t.Fatal("receipt does not cover the expected accounts or capability")
				}
			}
			if (test.portal && portalReads != 1) || (!test.portal && portalReads != 0) {
				t.Fatalf("unexpected Portal requests: %d", portalReads)
			}
		})
	}
}

func TestBlitzSessionCheckNeverPromptsForProtectedCLIStore(t *testing.T) {
	blitzImportCache(t)
	t.Setenv("ASC_BYPASS_KEYCHAIN", "0")
	previous := sessionKeyringOpen
	t.Cleanup(func() { sessionKeyringOpen = previous })
	sessionKeyringOpen = func() (keyring.Keyring, error) {
		t.Fatal("automatic checks must not prompt to unlock CLI credentials")
		return nil, nil
	}
	t.Setenv(webSessionBackendEnv, "auto")
	p := BlitzSessionCheckParams{Bundle: blitzImportBundle("native", false), ExpectedProviderID: "PUBLIC"}
	result, err := CheckBlitzSession(context.Background(), p)
	if err != nil || result.State != "unavailable" {
		t.Fatalf("cannot assume an empty cache when fallback requires Keychain: %+v / %v", result, err)
	}
	blitzImportPersist(t, "cli", true)
	if _, _, found, err := readBlitzSelectedSession(resolveBackendSelection()); err != nil || !found {
		t.Fatal("a present primary CLI file in auto mode can be read silently")
	}
	t.Setenv(webSessionBackendEnv, "keychain")
	result, err = CheckBlitzSession(context.Background(), p)
	if err != nil || result.State != "unavailable" {
		t.Fatalf("must not switch the explicit keychain backend to an existing file: %+v / %v", result, err)
	}
}
