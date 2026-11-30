package web

import (
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/rudrankriyam/App-Store-Connect-CLI/internal/readonly"
)

func TestBlitzReleaseComplianceRequiresCompleteAppScopedResponse(t *testing.T) {
	cases := []struct {
		body  string
		valid bool
	}{
		{`{}`, true}, {`{"data":[]}`, true}, {`null`, false}, {`{"error":"inaccessible"}`, false},
		{`{"data":[],"links":{"self":"/requirements","next":null}}`, true},
		{`{"data":[],"links":{"next":"/requirements?page=2"}}`, false},
		{`{"data":null}`, false}, {`{"data":[],"next":"other"}`, false},
		{`{"data":[{"id":"req","formName":"AIGENERATEFD1DE","entityId":"app","entityType":"APP","status":"PENDING_COLLECT","isRequired":true,"countries":["CHN"]}]}`, true},
		{`{"data":[{"id":"req","formName":"AIGENERATEFD1DE","status":"PENDING_COLLECT","countries":["CHN"]}]}`, false},
		{`{"data":[{"id":"req","formName":"AIGENERATEFD1DE","entityId":"other","status":"PENDING_COLLECT","isRequired":true,"countries":["CHN"]}]}`, false},
	}
	for _, tc := range cases {
		server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.Method != "GET" || r.URL.Path != "/ppm/compliancerequirements/v1/accounts/provider/requirements" || r.URL.Query().Get("entity_id") != "app" {
				t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			}
			_, _ = w.Write([]byte(tc.body))
		}))
		_, err := testWebClient(server).ListBlitzReleaseComplianceRequirements(t.Context(), "provider", "app")
		server.Close()
		if (err == nil) != tc.valid {
			t.Fatalf("response %s: %v", tc.body, err)
		}
	}
}

// Blitz enters the upstream form writer with a previously verified requirement.
// A dry run, read-only mode, or a changed app must never send any draft answers.
func TestBlitzReleaseComplianceSelectedRequirementGuards(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		t.Errorf("unexpected compliance request %s %s", r.Method, r.URL.Path)
		w.WriteHeader(http.StatusInternalServerError)
	}))
	defer server.Close()
	client := testWebClient(server)
	row := AppComplianceRequirement{
		AppID: "app", RequirementID: "req", RequirementName: "SECURITY_ASSESSMENT",
		FormName: "SECURITYASF395E", Status: "PENDING_COLLECT",
	}
	answer := AppComplianceDeclaration{Requirement: row.RequirementName, DryRun: true}
	receipt, err := client.SetBlitzSelectedComplianceDeclaration(t.Context(), "provider", "app", row, answer)
	if err != nil || receipt == nil || !receipt.DryRun || receipt.RequirementID != row.RequirementID {
		t.Fatalf("dry run for selected requirement = %+v, %v", receipt, err)
	}
	if _, err := client.SetBlitzSelectedComplianceDeclaration(t.Context(), "provider", "other-app", row, answer); err == nil {
		t.Fatal("accepted a selected requirement belonging to a different app")
	}
	t.Setenv(readonly.EnvVar, "1")
	answer.DryRun = false
	if _, err := client.SetBlitzSelectedComplianceDeclaration(t.Context(), "provider", "app", row, answer); !errors.Is(err, readonly.ErrRefused) {
		t.Fatalf("read-only form update returned %v", err)
	}
}
