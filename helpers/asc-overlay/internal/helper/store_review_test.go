package helper

import (
	"context"
	"errors"
	"strings"
	"testing"

	web "github.com/rudrankriyam/App-Store-Connect-CLI/internal/web"
)

type fakeReviewContact struct {
	threads       []web.ResolutionCenterThread
	messages      []web.ResolutionCenterMessage
	draft         *web.ResolutionCenterDraftMessage
	created, sent int
	mode          string
}

func (c *fakeReviewContact) GetApp(context.Context, string) (*web.AppResponse, error) {
	_, client := chinaFixture()
	return client.app, nil
}
func (c *fakeReviewContact) ListResolutionCenterThreadsByApp(context.Context, string) ([]web.ResolutionCenterThread, error) {
	return c.threads, nil
}
func (c *fakeReviewContact) ListResolutionCenterThreadsBySubmission(_ context.Context, id string) ([]web.ResolutionCenterThread, error) {
	if id != "sub" {
		return nil, nil
	}
	return []web.ResolutionCenterThread{{ID: "conversation", ReviewSubmissionID: "sub"}}, nil
}
func (c *fakeReviewContact) ListResolutionCenterMessages(_ context.Context, id string, _ bool) ([]web.ResolutionCenterMessage, error) {
	if id != "conversation" || (c.mode == "noReadback" && c.sent > 0) {
		return nil, errors.New("private")
	}
	return c.messages, nil
}
func (c *fakeReviewContact) GetResolutionCenterDraftMessage(context.Context, string, bool) (*web.ResolutionCenterDraftMessage, error) {
	return c.draft, nil
}
func (c *fakeReviewContact) CreateResolutionCenterDraftMessage(_ context.Context, id, body string) (*web.ResolutionCenterDraftMessage, error) {
	c.created++
	if c.mode == "edit" {
		body = "some other edit"
	}
	c.draft = &web.ResolutionCenterDraftMessage{ID: "draft", ThreadID: id, MessageBody: body}
	return c.draft, nil
}
func (c *fakeReviewContact) SendResolutionCenterDraftMessage(_ context.Context, id string) (*web.ResolutionCenterMessage, error) {
	c.sent++
	if id != "draft" || c.mode == "lost" {
		return nil, errors.New("private")
	}
	m := web.ResolutionCenterMessage{ID: "receipt", FromActor: &web.ReviewActor{ID: "USER:1"}, MessageBody: c.draft.MessageBody}
	if c.mode == "wrongSender" {
		m.FromActor = &web.ReviewActor{ID: "APPLE"}
	}
	if c.mode == "wrongBody" {
		m.MessageBody = "other"
	}
	c.messages = append(c.messages, m)
	c.draft = nil
	return &m, nil
}

func reviewFixture(t *testing.T) (reviewContactParams, *fakeReviewContact) {
	t.Helper()
	c := &fakeReviewContact{threads: []web.ResolutionCenterThread{
		{ID: "old", ReviewSubmissionID: "other"},
		{ID: "otherPlatform", AppStoreVersionIDs: []string{"other"}},
		{ID: "conversation", AppStoreVersionIDs: []string{"version"}, CanDeveloperAddNote: true},
	}, messages: []web.ResolutionCenterMessage{{ID: "msg", FromActor: &web.ReviewActor{ID: "APPLE"}, MessageBodyPlain: "Details?"}}}
	p := reviewContactParams{AppID: "123", BundleID: "example.ui", SubmissionID: "sub", VersionID: "version", Binding: "bound"}
	r, err := performReviewContact(t.Context(), p, false, "team", "user", c)
	if err != nil || len(r.Threads) != 1 || !r.Threads[0].CanReply || c.created != 0 || c.sent != 0 {
		t.Fatal(r, err)
	}
	p.ProviderID, p.ThreadID, p.Revision, p.ResponseBody, p.Confirm = r.ProviderID, r.Threads[0].ID, r.Threads[0].Revision, "Exact text", true
	return p, c
}
func TestAppReviewReceipts(t *testing.T) {
	for mode, want := range map[string]string{"": "confirmed", "noReadback": "sent", "wrongSender": "sent", "wrongBody": "sent", "lost": "unknown", "edit": "notSent"} {
		t.Run("send-"+mode, func(t *testing.T) {
			p, c := reviewFixture(t)
			c.mode = mode
			r, err := performReviewContact(t.Context(), p, true, "team", "user", c)
			wantSent := 1
			if mode == "edit" {
				wantSent = 0
			}
			if err != nil || r.Outcome != want || c.created != 1 || c.sent != wantSent || len(r.Threads) != 0 {
				t.Fatal(r, err)
			}
			// Simulate a later read with connectivity restored. The previous revision is stale.
			c.mode = ""
			r, err = performReviewContact(t.Context(), p, true, "team", "user", c)
			if err != nil || r.Outcome != "blocked" || c.created != 1 || c.sent != wantSent {
				t.Fatal("replayed", r, err)
			}
		})
	}
}
func TestAppReviewRejectsStaleAndForeignReplies(t *testing.T) {
	for _, mode := range []string{"team", "user", "app", "version", "build", "sub", "bundle", "thread", "confirm", "draft", "updated", "closed", "long", "noApple", "wrongVersion"} {
		t.Run(mode, func(t *testing.T) {
			p, c := reviewFixture(t)
			user := "user"
			switch mode {
			case "team":
				p.ProviderID = "other"
			case "user":
				user = "new"
			case "app":
				p.AppID = "999"
			case "version":
				p.VersionID = "other"
			case "build":
				p.Binding = "other"
			case "sub":
				p.SubmissionID = "wrong"
			case "bundle":
				p.BundleID = "foreign"
			case "thread":
				p.ThreadID = "../x"
			case "confirm":
				p.Confirm = false
			case "draft":
				c.draft = &web.ResolutionCenterDraftMessage{ID: "existing"}
			case "updated":
				c.messages[0].ID = "newer"
			case "closed":
				c.threads[2].CanDeveloperAddNote = false
			case "long":
				p.ResponseBody = strings.Repeat("x", 4001)
			case "noApple":
				c.messages[0].FromActor = nil
			case "wrongVersion":
				c.threads[2].AppStoreVersionIDs = []string{"other"}
			}
			r, err := performReviewContact(t.Context(), p, true, "team", user, c)
			if c.sent != 0 || c.created != 0 || (err == nil && r.Outcome != "blocked") {
				t.Fatal(r, err)
			}
		})
	}
}
