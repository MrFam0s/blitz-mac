package helper

import (
	"context"
	"time"

	"github.com/rudrankriyam/App-Store-Connect-CLI/internal/cli/shared"
	webcore "github.com/rudrankriyam/App-Store-Connect-CLI/internal/web"
)

type privacyPublication struct {
	Published *bool  `json:"published"`
	Reason    string `json:"reason,omitempty"`
}

type privacyPublicationReader interface {
	GetApp(context.Context, string) (*webcore.AppResponse, error)
	GetAppDataUsagesPublishState(context.Context, string) (*webcore.AppDataUsagesPublishState, error)
}

// Opening Overview must never start a login or change the selected provider.
func storePrivacyPublication(ctx context.Context, appID, bundleID string) privacyPublication {
	ctx, cancel := context.WithTimeout(ctx, 18*time.Second)
	defer cancel()
	session, ok, err := webcore.ResumeLastCachedSessionWithoutPersist(ctx, shared.DefaultDeps().HTTPTransport())
	if err != nil || !ok || session == nil || session.Client == nil || session.PublicProviderID == "" {
		return privacyPublication{Reason: "web_session_unavailable"}
	}
	return readPrivacyPublication(ctx, webcore.NewClient(session), appID, bundleID)
}

func readPrivacyPublication(ctx context.Context, client privacyPublicationReader, appID, bundleID string) privacyPublication {
	app, err := client.GetApp(ctx, appID)
	if err != nil || app == nil || app.Data.ID != appID || app.Data.Attributes["bundleId"] != bundleID {
		return privacyPublication{Reason: "app_identity_unverified"}
	}
	state, err := client.GetAppDataUsagesPublishState(ctx, appID)
	if err != nil || state == nil || !state.PublishedKnown || state.ID == "" {
		return privacyPublication{Reason: "publication_state_unverified"}
	}
	return privacyPublication{Published: &state.Published}
}
