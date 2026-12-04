package helper

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
)

func TestWebSessionCheckRPCMissingSelectedAccountReturnsSanitizedReceipt(t *testing.T) {
	t.Setenv("ASC_BYPASS_KEYCHAIN", "1")
	t.Setenv("ASC_WEB_SESSION_CACHE_BACKEND", "file")
	t.Setenv("ASC_WEB_SESSION_CACHE_DIR", t.TempDir())
	service := NewService("test")
	input := `{"expectedProviderId":"PROVIDER","bundle":{"kind":"asc-web-session","version":1,"appleId":"fixture@example.invalid","cookies":[{"url":"https://appstoreconnect.apple.com/","name":"myacinfo","value":"cookie-secret","secure":true}]}}`
	for _, params := range []string{input, `{"unknown":"cookie-secret"}`} {
		response := service.Handle(context.Background(), Request{ID: "check", Method: "web.session.check", Params: json.RawMessage(params)})
		raw, err := json.Marshal(response)
		if err != nil || strings.Contains(string(raw), "cookie-secret") {
			t.Fatal("could not produce a sanitized response")
		}
		if params == input {
			if response.Error != nil || !strings.Contains(string(raw), `"state":"signInRequired"`) {
				t.Fatalf("unexpected missing account outcome: %s", raw)
			}
		} else if response.Error == nil {
			t.Fatal("unexpected success for malformed request")
		}
	}
}
