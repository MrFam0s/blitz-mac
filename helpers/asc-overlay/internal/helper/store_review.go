package helper

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/rudrankriyam/App-Store-Connect-CLI/internal/cli/shared"
	webcore "github.com/rudrankriyam/App-Store-Connect-CLI/internal/web"
)

// Use the same scoped web client as ASC. Never pass review text in argv, a file,
// protocol logs or an upstream error. There is deliberately no create-thread API.
type reviewContactParams struct {
	AppID, BundleID, VersionID, SubmissionID, Binding string
	ThreadID, ProviderID, Revision, ResponseBody      string
	Confirm                                           bool
}

type reviewContactClient interface {
	GetApp(context.Context, string) (*webcore.AppResponse, error)
	ListResolutionCenterThreadsByApp(context.Context, string) ([]webcore.ResolutionCenterThread, error)
	ListResolutionCenterThreadsBySubmission(context.Context, string) ([]webcore.ResolutionCenterThread, error)
	ListResolutionCenterMessages(context.Context, string, bool) ([]webcore.ResolutionCenterMessage, error)
	GetResolutionCenterDraftMessage(context.Context, string, bool) (*webcore.ResolutionCenterDraftMessage, error)
	CreateResolutionCenterDraftMessage(context.Context, string, string) (*webcore.ResolutionCenterDraftMessage, error)
	SendResolutionCenterDraftMessage(context.Context, string) (*webcore.ResolutionCenterMessage, error)
}

type reviewContactMessage struct {
	ID       string `json:"id"`
	Sender   string `json:"sender"`
	Date     string `json:"date"`
	Text     string `json:"text"`
	BodyHash string `json:"bodyHash"`
}
type reviewContactThread struct {
	ID       string                 `json:"id"`
	Revision string                 `json:"revision"`
	CanReply bool                   `json:"canReply"`
	HasDraft bool                   `json:"hasDraft"`
	Messages []reviewContactMessage `json:"messages"`
}
type reviewContactResult struct {
	ProviderID string                `json:"providerId"`
	Threads    []reviewContactThread `json:"threads"`
	Outcome    string                `json:"outcome"`
	MessageID  string                `json:"messageId,omitempty"`
}

func storeReviewContact(ctx context.Context, p reviewContactParams, write bool) (reviewContactResult, error) {
	ctx, cancel := context.WithTimeout(ctx, 2*time.Minute)
	defer cancel()
	session, ok, err := webcore.ResumeLastCachedSessionWithoutPersist(ctx, shared.DefaultDeps().HTTPTransport())
	if err != nil || !ok || session == nil || session.Client == nil || session.UserEmail == "" || session.PublicProviderID == "" {
		return reviewContactResult{}, errors.New("Sign in to App Store Connect with asc_web_auth and read the conversation again")
	}
	return performReviewContact(ctx, p, write, session.PublicProviderID, session.UserEmail, webcore.NewClient(session))
}

func performReviewContact(ctx context.Context, p reviewContactParams, write bool, provider, user string, c reviewContactClient) (reviewContactResult, error) {
	result := reviewContactResult{ProviderID: provider, Threads: []reviewContactThread{}, Outcome: "read"}
	invalid := errors.New("App Review target or confirmation is invalid")
	if !releaseResourceID.MatchString(p.AppID) || !releaseResourceID.MatchString(p.VersionID) || !releaseResourceID.MatchString(p.SubmissionID) || p.BundleID == "" || p.Binding == "" || provider == "" || user == "" || write != p.Confirm {
		return result, invalid
	}
	if write && (provider != p.ProviderID || !releaseResourceID.MatchString(p.ThreadID) || len(p.Revision) != 64 ||
		strings.TrimSpace(p.ResponseBody) == "" || utf8.RuneCountInString(p.ResponseBody) > 4000 || strings.ContainsRune(p.ResponseBody, 0)) {
		return result, invalid
	}
	app, err := c.GetApp(ctx, p.AppID)
	if err != nil || app == nil || app.Data.ID != p.AppID || app.Data.Attributes["bundleId"] != p.BundleID {
		return result, errors.New("Apple web session does not confirm this app and bundle")
	}
	threads, err := c.ListResolutionCenterThreadsByApp(ctx, p.AppID)
	if err != nil {
		return result, errors.New("Could not verify the app conversations")
	}
	linked, err := c.ListResolutionCenterThreadsBySubmission(ctx, p.SubmissionID)
	if err != nil {
		return result, errors.New("Could not verify the review conversations")
	}
	ids := map[string]bool{}
	for _, t := range linked {
		if t.ReviewSubmissionID != "" && t.ReviewSubmissionID != p.SubmissionID {
			return result, invalid
		}
		if _, exists := ids[t.ID]; exists || !releaseResourceID.MatchString(t.ID) {
			return result, invalid
		}
		ids[t.ID] = len(t.AppStoreVersionIDs) == 0 || slices.Contains(t.AppStoreVersionIDs, p.VersionID)
	}
	seen := map[string]bool{}
	var selected *reviewContactThread
	for _, t := range threads {
		if write && p.ThreadID != t.ID {
			continue
		}
		// Never substitute a similar version string, a TestFlight thread or
		// an older conversation for a different submission of the same version.
		if eligible, linked := ids[t.ID]; (linked && !eligible) || (!linked && t.ReviewSubmissionID != p.SubmissionID) {
			continue
		}
		if t.ReviewSubmissionID != "" && t.ReviewSubmissionID != p.SubmissionID {
			continue
		}
		if len(t.AppStoreVersionIDs) > 0 && !slices.Contains(t.AppStoreVersionIDs, p.VersionID) {
			continue
		}
		if seen[t.ID] || !releaseResourceID.MatchString(t.ID) {
			return result, invalid
		}
		seen[t.ID] = true
		row, err := reviewConversation(ctx, c, t, []string{provider, user, p.AppID, p.BundleID, p.SubmissionID, p.VersionID, p.Binding})
		if err != nil {
			return result, err
		}
		if write {
			selected = &row
		} else {
			result.Threads = append(result.Threads, row)
		}
	}
	if !write {
		return result, nil
	}
	if selected == nil || !selected.CanReply || selected.Revision != p.Revision {
		result.Outcome = "blocked"
		return result, nil
	}
	// From this point on always return a structured receipt even if Apple
	// drops the connection. Never retry a create or send, or mutate an old draft.
	result.Outcome = "notSent"
	draft, err := c.CreateResolutionCenterDraftMessage(ctx, p.ThreadID, p.ResponseBody)
	if err != nil || draft == nil || !releaseResourceID.MatchString(draft.ID) || draft.ThreadID != p.ThreadID {
		return result, nil
	}
	current, err := c.GetResolutionCenterDraftMessage(ctx, p.ThreadID, false)
	if err != nil || current == nil || current.ThreadID != p.ThreadID || current.ID != draft.ID || current.MessageBody != p.ResponseBody || len(current.Attachments) > 0 {
		return result, nil
	}
	result.Outcome = "unknown"
	sent, err := c.SendResolutionCenterDraftMessage(ctx, draft.ID)
	if err != nil || sent == nil || sent.ID == "" {
		return result, nil
	}
	for _, old := range selected.Messages {
		if old.ID == sent.ID {
			return result, nil
		}
	}
	result.Outcome, result.MessageID = "sent", sent.ID
	fresh, err := c.ListResolutionCenterMessages(ctx, p.ThreadID, false)
	if err == nil {
		for _, m := range fresh {
			if m.ID == sent.ID && reviewSender(m.FromActor) == "developer" && m.MessageBody == p.ResponseBody {
				result.Outcome = "confirmed"
				break
			}
		}
	}
	return result, nil
}

func reviewSender(actor *webcore.ReviewActor) string {
	if actor != nil {
		switch {
		case actor.ID == "APPLE" || actor.ActorType == "APPLE":
			return "apple"
		case strings.HasPrefix(actor.ID, "USER:") || actor.ActorType == "DEVELOPER":
			return "developer"
		}
	}
	return "unknown"
}

func reviewConversation(ctx context.Context, c reviewContactClient, t webcore.ResolutionCenterThread, binding []string) (reviewContactThread, error) {
	out := reviewContactThread{ID: t.ID, Messages: []reviewContactMessage{}}
	messages, err := c.ListResolutionCenterMessages(ctx, t.ID, true)
	if err != nil {
		return out, errors.New("Could not verify messages in the review conversation")
	}
	draft, err := c.GetResolutionCenterDraftMessage(ctx, t.ID, false)
	if err != nil {
		return out, errors.New("Could not verify whether an Apple reply draft exists")
	}
	out.HasDraft = draft != nil
	hasApple := false
	for _, m := range messages {
		if m.ID == "" {
			return out, errors.New("Missing App Review message ID")
		}
		sender := reviewSender(m.FromActor)
		hasApple = hasApple || sender == "apple"
		digest := sha256.Sum256([]byte(m.MessageBody))
		out.Messages = append(out.Messages, reviewContactMessage{m.ID, sender, m.CreatedDate, m.MessageBodyPlain, hex.EncodeToString(digest[:])})
	}
	out.CanReply = hasApple && t.CanDeveloperAddNote && !out.HasDraft
	// Ignore pagination order when computing the optimistic concurrency token.
	slices.SortFunc(out.Messages, func(a, b reviewContactMessage) int {
		if a.Date != b.Date {
			return strings.Compare(a.Date, b.Date)
		}
		return strings.Compare(a.ID, b.ID)
	})
	payload, _ := json.Marshal([]any{binding, t.State, t.LastMessageResponseDate, out})
	digest := sha256.Sum256(payload)
	out.Revision = hex.EncodeToString(digest[:])
	return out, nil
}
