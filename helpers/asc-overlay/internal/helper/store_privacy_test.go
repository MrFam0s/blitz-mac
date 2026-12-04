package helper

import (
	"context"
	"testing"

	webcore "github.com/rudrankriyam/App-Store-Connect-CLI/internal/web"
)

type privacyPublicationFixture struct {
	app   *webcore.AppResponse
	state *webcore.AppDataUsagesPublishState
	calls int
}

func (f *privacyPublicationFixture) GetApp(context.Context, string) (*webcore.AppResponse, error) {
	return f.app, nil
}
func (f *privacyPublicationFixture) GetAppDataUsagesPublishState(context.Context, string) (*webcore.AppDataUsagesPublishState, error) {
	f.calls++
	return f.state, nil
}

func TestPrivacyPublicationRequiresKnownStateForExactApp(t *testing.T) {
	app := &webcore.AppResponse{}
	app.Data.ID = "123"
	app.Data.Attributes = map[string]any{"bundleId": "org.example.app"}
	f := &privacyPublicationFixture{app: app, state: &webcore.AppDataUsagesPublishState{ID: "publish-id", PublishedKnown: true}}
	for _, published := range []bool{false, true} {
		f.state.Published = published
		got := readPrivacyPublication(t.Context(), f, "123", "org.example.app")
		if got.Published == nil || *got.Published != published {
			t.Fatalf("published=%v was not preserved", published)
		}
	}
	f.state.PublishedKnown = false
	if readPrivacyPublication(t.Context(), f, "123", "org.example.app").Published != nil {
		t.Fatal("absent publication state was treated as verified")
	}
	if readPrivacyPublication(t.Context(), f, "123", "other.bundle").Published != nil || f.calls != 3 {
		t.Fatal("requested privacy status for an unrelated app")
	}
}
