package social

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
)

type ExportProfile struct {
	UserID           string    `json:"user_id"`
	Email            string    `json:"email"`
	Username         string    `json:"username"`
	DisplayName      string    `json:"display_name"`
	Bio              string    `json:"bio"`
	BirthDate        string    `json:"birth_date,omitempty"`
	IsPrivate        bool      `json:"is_private"`
	ShowActiveStatus bool      `json:"show_active_status"`
	IsVerified       bool      `json:"is_verified"`
	Onboarded        bool      `json:"onboarded"`
	CreatedAt        time.Time `json:"created_at"`
}

type ExportPost struct {
	ID               string    `json:"id"`
	Caption          string    `json:"caption"`
	Location         string    `json:"location,omitempty"`
	Visibility       string    `json:"visibility"`
	AspectMode       string    `json:"aspect_mode"`
	MediaCount       int       `json:"media_count"`
	CommentsDisabled bool      `json:"comments_disabled"`
	HideLikeCount    bool      `json:"hide_like_count"`
	SharingDisabled  bool      `json:"sharing_disabled"`
	PublishedAt      time.Time `json:"published_at"`
	CreatedAt        time.Time `json:"created_at"`
}

type ExportComment struct {
	ID        string    `json:"id"`
	PostID    string    `json:"post_id"`
	ParentID  string    `json:"parent_id,omitempty"`
	Body      string    `json:"body"`
	CreatedAt time.Time `json:"created_at"`
}

type ExportMessage struct {
	ID             string     `json:"id"`
	ConversationID string     `json:"conversation_id"`
	PeerUsername   string     `json:"peer_username"`
	FromMe         bool       `json:"from_me"`
	MessageType    string     `json:"message_type"`
	Body           string     `json:"body"`
	CreatedAt      time.Time  `json:"created_at"`
	EditedAt       *time.Time `json:"edited_at,omitempty"`
}

type ExportStory struct {
	ID          string    `json:"id"`
	MediaType   string    `json:"media_type"`
	ContentType string    `json:"content_type"`
	Caption     string    `json:"caption"`
	Width       int       `json:"width"`
	Height      int       `json:"height"`
	CreatedAt   time.Time `json:"created_at"`
	ExpiresAt   time.Time `json:"expires_at"`
}

type ExportBookmark struct {
	PostID         string    `json:"post_id"`
	AuthorUsername string    `json:"author_username"`
	Caption        string    `json:"caption"`
	SavedAt        time.Time `json:"saved_at"`
}

type AccountExport struct {
	ExportedAt time.Time        `json:"exported_at"`
	Profile    ExportProfile    `json:"profile"`
	Posts      []ExportPost     `json:"posts"`
	Comments   []ExportComment  `json:"comments"`
	Messages   []ExportMessage  `json:"messages"`
	Stories    []ExportStory    `json:"stories"`
	Bookmarks  []ExportBookmark `json:"bookmarks"`
	Followers  []string         `json:"followers"`
	Following  []string         `json:"following"`
}

// DeleteAccount removes the user, all owned records, reports targeting their
// content, and all sessions/tokens in one transaction, then performs best-effort
// deletion of every associated media object from storage.
func (s *Service) DeleteAccount(ctx context.Context, userID string) ([]string, error) {
	if !validUUID(userID) {
		return nil, ErrNotFound
	}
	tx, err := s.DB.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback(ctx)

	var email string
	err = tx.QueryRow(ctx, `SELECT email FROM users WHERE id = $1::uuid`, userID).Scan(&email)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}

	keys, err := collectUserMediaKeys(ctx, tx, userID)
	if err != nil {
		return nil, err
	}

	// Remove polymorphic reports filed by or targeting the user or their content.
	if _, err = tx.Exec(ctx, `
DELETE FROM reports
WHERE reporter_id = $1::uuid
   OR (target_type = 'user' AND target_id = $1::uuid)
   OR (target_type = 'post' AND target_id IN (SELECT id FROM posts WHERE user_id = $1::uuid))
   OR (target_type = 'comment' AND target_id IN (
        SELECT id FROM comments
        WHERE user_id = $1::uuid OR post_id IN (SELECT id FROM posts WHERE user_id = $1::uuid)
      ))`, userID); err != nil {
		return nil, err
	}

	// Break self-referencing FK on auth_sessions.replaced_by before deleting sessions/user.
	if _, err = tx.Exec(ctx, `UPDATE auth_sessions SET replaced_by = NULL WHERE user_id = $1::uuid`, userID); err != nil {
		return nil, err
	}

	// Explicit deletes for clarity alongside ON DELETE CASCADE.
	deleteStmts := []string{
		`DELETE FROM post_share_links WHERE created_by = $1::uuid OR post_id IN (SELECT id FROM posts WHERE user_id = $1::uuid)`,
		`DELETE FROM post_shares WHERE user_id = $1::uuid OR recipient_id = $1::uuid OR post_id IN (SELECT id FROM posts WHERE user_id = $1::uuid)`,
		`DELETE FROM story_reactions WHERE user_id = $1::uuid OR story_id IN (SELECT id FROM stories WHERE user_id = $1::uuid)`,
		`DELETE FROM story_views WHERE viewer_id = $1::uuid OR story_id IN (SELECT id FROM stories WHERE user_id = $1::uuid)`,
		`DELETE FROM stories WHERE user_id = $1::uuid`,
		`DELETE FROM message_reactions WHERE user_id = $1::uuid OR message_id IN (SELECT m.id FROM messages m JOIN conversations c ON c.id = m.conversation_id WHERE c.user_low = $1::uuid OR c.user_high = $1::uuid)`,
		`DELETE FROM messages WHERE sender_id = $1::uuid OR conversation_id IN (SELECT id FROM conversations WHERE user_low = $1::uuid OR user_high = $1::uuid)`,
		`DELETE FROM conversations WHERE user_low = $1::uuid OR user_high = $1::uuid`,
		`DELETE FROM notifications WHERE recipient_id = $1::uuid OR actor_id = $1::uuid`,
		`DELETE FROM follow_requests WHERE requester_id = $1::uuid OR recipient_id = $1::uuid`,
		`DELETE FROM follows WHERE follower_id = $1::uuid OR following_id = $1::uuid`,
		`DELETE FROM user_blocks WHERE blocker_id = $1::uuid OR blocked_id = $1::uuid`,
		`DELETE FROM post_bookmarks WHERE user_id = $1::uuid OR post_id IN (SELECT id FROM posts WHERE user_id = $1::uuid)`,
		`DELETE FROM comment_likes WHERE user_id = $1::uuid OR comment_id IN (SELECT id FROM comments WHERE user_id = $1::uuid OR post_id IN (SELECT id FROM posts WHERE user_id = $1::uuid))`,
		`DELETE FROM comments WHERE user_id = $1::uuid OR post_id IN (SELECT id FROM posts WHERE user_id = $1::uuid)`,
		`DELETE FROM post_likes WHERE user_id = $1::uuid OR post_id IN (SELECT id FROM posts WHERE user_id = $1::uuid)`,
		`DELETE FROM post_media WHERE post_id IN (SELECT id FROM posts WHERE user_id = $1::uuid)`,
		`DELETE FROM posts WHERE user_id = $1::uuid`,
		`DELETE FROM device_tokens WHERE user_id = $1::uuid`,
		`DELETE FROM auth_access_tokens WHERE user_id = $1::uuid`,
		`DELETE FROM auth_sessions WHERE user_id = $1::uuid`,
	}
	for _, stmt := range deleteStmts {
		if _, err = tx.Exec(ctx, stmt, userID); err != nil {
			return nil, err
		}
	}
	if _, err = tx.Exec(ctx, `DELETE FROM auth_challenges WHERE user_id = $1::uuid OR email = $2`, userID, email); err != nil {
		return nil, err
	}
	if _, err = tx.Exec(ctx, `DELETE FROM profiles WHERE user_id = $1::uuid`, userID); err != nil {
		return nil, err
	}
	tag, err := tx.Exec(ctx, `DELETE FROM users WHERE id = $1::uuid`, userID)
	if err != nil {
		return nil, err
	}
	if tag.RowsAffected() == 0 {
		return nil, ErrNotFound
	}
	if err = tx.Commit(ctx); err != nil {
		return nil, err
	}

	// Best-effort object deletion after DB commit; never fail on missing objects.
	if s.Media != nil {
		for _, key := range keys {
			cleanupCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
			if delErr := s.Media.Delete(cleanupCtx, key); delErr != nil && s.Log != nil {
				s.Log.Error("account media cleanup failed")
			}
			cancel()
		}
	}
	return keys, nil
}

func collectUserMediaKeys(ctx context.Context, tx pgx.Tx, userID string) ([]string, error) {
	rows, err := tx.Query(ctx, `
SELECT avatar_key FROM profiles WHERE user_id = $1::uuid AND avatar_key <> ''
UNION
SELECT image_key FROM posts WHERE user_id = $1::uuid AND image_key <> ''
UNION
SELECT pm.image_key
  FROM post_media pm
  JOIN posts p ON p.id = pm.post_id
 WHERE p.user_id = $1::uuid AND pm.image_key <> ''
UNION
SELECT m.media_key
  FROM messages m
  JOIN conversations c ON c.id = m.conversation_id
 WHERE (c.user_low = $1::uuid OR c.user_high = $1::uuid) AND m.media_key <> ''
UNION
SELECT media_key FROM stories WHERE user_id = $1::uuid AND media_key <> ''`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	seen := make(map[string]struct{})
	keys := make([]string, 0)
	for rows.Next() {
		var key string
		if err := rows.Scan(&key); err != nil {
			return nil, err
		}
		if key == "" {
			continue
		}
		if _, ok := seen[key]; ok {
			continue
		}
		seen[key] = struct{}{}
		keys = append(keys, key)
	}
	return keys, rows.Err()
}

// ExportAccount returns a portable JSON snapshot of the user's data without
// password hashes, session tokens, raw media keys, or binary media bytes.
func (s *Service) ExportAccount(ctx context.Context, userID string) (AccountExport, error) {
	if !validUUID(userID) {
		return AccountExport{}, ErrNotFound
	}
	out := AccountExport{
		ExportedAt: time.Now().UTC(),
		Posts:      make([]ExportPost, 0),
		Comments:   make([]ExportComment, 0),
		Messages:   make([]ExportMessage, 0),
		Stories:    make([]ExportStory, 0),
		Bookmarks:  make([]ExportBookmark, 0),
		Followers:  make([]string, 0),
		Following:  make([]string, 0),
	}

	var birthDate *time.Time
	err := s.DB.QueryRow(ctx, `
SELECT u.id, u.email, p.username, p.display_name, p.bio, p.birth_date,
       p.is_private, p.show_active_status, p.is_verified, p.onboarded, p.created_at
FROM users u
JOIN profiles p ON p.user_id = u.id
WHERE u.id = $1::uuid AND u.status = 'active'`, userID).Scan(
		&out.Profile.UserID, &out.Profile.Email, &out.Profile.Username, &out.Profile.DisplayName,
		&out.Profile.Bio, &birthDate, &out.Profile.IsPrivate, &out.Profile.ShowActiveStatus,
		&out.Profile.IsVerified, &out.Profile.Onboarded, &out.Profile.CreatedAt,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return AccountExport{}, ErrNotFound
	}
	if err != nil {
		return AccountExport{}, fmt.Errorf("export profile: %w", err)
	}
	if birthDate != nil {
		out.Profile.BirthDate = birthDate.Format("2006-01-02")
	}

	// Posts with media count.
	postRows, err := s.DB.Query(ctx, `
SELECT p.id, p.caption, p.location, p.visibility, p.aspect_mode,
       GREATEST((SELECT count(*) FROM post_media pm WHERE pm.post_id = p.id), CASE WHEN p.image_key <> '' THEN 1 ELSE 0 END)::int,
       p.comments_disabled, p.hide_like_count, p.sharing_disabled, p.published_at, p.created_at
FROM posts p
WHERE p.user_id = $1::uuid
ORDER BY p.created_at DESC`, userID)
	if err != nil {
		return AccountExport{}, err
	}
	defer postRows.Close()
	for postRows.Next() {
		var p ExportPost
		if err := postRows.Scan(
			&p.ID, &p.Caption, &p.Location, &p.Visibility, &p.AspectMode, &p.MediaCount,
			&p.CommentsDisabled, &p.HideLikeCount, &p.SharingDisabled, &p.PublishedAt, &p.CreatedAt,
		); err != nil {
			return AccountExport{}, err
		}
		out.Posts = append(out.Posts, p)
	}
	if err := postRows.Err(); err != nil {
		return AccountExport{}, err
	}

	// Comments authored by user.
	commentRows, err := s.DB.Query(ctx, `
SELECT id, post_id, COALESCE(parent_id::text, ''), body, created_at
FROM comments
WHERE user_id = $1::uuid
ORDER BY created_at DESC`, userID)
	if err != nil {
		return AccountExport{}, err
	}
	defer commentRows.Close()
	for commentRows.Next() {
		var c ExportComment
		if err := commentRows.Scan(&c.ID, &c.PostID, &c.ParentID, &c.Body, &c.CreatedAt); err != nil {
			return AccountExport{}, err
		}
		out.Comments = append(out.Comments, c)
	}
	if err := commentRows.Err(); err != nil {
		return AccountExport{}, err
	}

	// Direct messages in conversations involving the user.
	msgRows, err := s.DB.Query(ctx, `
SELECT m.id, m.conversation_id, pr.username, (m.sender_id = $1::uuid), m.message_type, m.body, m.created_at, m.edited_at
FROM messages m
JOIN conversations c ON c.id = m.conversation_id
JOIN profiles pr ON pr.user_id = CASE WHEN c.user_low = $1::uuid THEN c.user_high ELSE c.user_low END
WHERE (c.user_low = $1::uuid OR c.user_high = $1::uuid)
  AND m.deleted_at IS NULL
ORDER BY m.created_at DESC`, userID)
	if err != nil {
		return AccountExport{}, err
	}
	defer msgRows.Close()
	for msgRows.Next() {
		var m ExportMessage
		if err := msgRows.Scan(
			&m.ID, &m.ConversationID, &m.PeerUsername, &m.FromMe,
			&m.MessageType, &m.Body, &m.CreatedAt, &m.EditedAt,
		); err != nil {
			return AccountExport{}, err
		}
		out.Messages = append(out.Messages, m)
	}
	if err := msgRows.Err(); err != nil {
		return AccountExport{}, err
	}

	// Stories metadata (no raw media keys or bytes).
	storyRows, err := s.DB.Query(ctx, `
SELECT id, media_type, content_type, caption, width, height, created_at, expires_at
FROM stories
WHERE user_id = $1::uuid AND deleted_at IS NULL
ORDER BY created_at DESC`, userID)
	if err != nil {
		return AccountExport{}, err
	}
	defer storyRows.Close()
	for storyRows.Next() {
		var st ExportStory
		if err := storyRows.Scan(
			&st.ID, &st.MediaType, &st.ContentType, &st.Caption,
			&st.Width, &st.Height, &st.CreatedAt, &st.ExpiresAt,
		); err != nil {
			return AccountExport{}, err
		}
		out.Stories = append(out.Stories, st)
	}
	if err := storyRows.Err(); err != nil {
		return AccountExport{}, err
	}

	// Bookmarks.
	bmRows, err := s.DB.Query(ctx, `
SELECT b.post_id, pr.username, p.caption, b.created_at
FROM post_bookmarks b
JOIN posts p ON p.id = b.post_id
JOIN profiles pr ON pr.user_id = p.user_id
WHERE b.user_id = $1::uuid
ORDER BY b.created_at DESC`, userID)
	if err != nil {
		return AccountExport{}, err
	}
	defer bmRows.Close()
	for bmRows.Next() {
		var bm ExportBookmark
		if err := bmRows.Scan(&bm.PostID, &bm.AuthorUsername, &bm.Caption, &bm.SavedAt); err != nil {
			return AccountExport{}, err
		}
		out.Bookmarks = append(out.Bookmarks, bm)
	}
	if err := bmRows.Err(); err != nil {
		return AccountExport{}, err
	}

	// Followers usernames.
	fRows, err := s.DB.Query(ctx, `
SELECT pr.username
FROM follows f
JOIN profiles pr ON pr.user_id = f.follower_id
WHERE f.following_id = $1::uuid
ORDER BY pr.username ASC`, userID)
	if err != nil {
		return AccountExport{}, err
	}
	defer fRows.Close()
	for fRows.Next() {
		var u string
		if err := fRows.Scan(&u); err != nil {
			return AccountExport{}, err
		}
		out.Followers = append(out.Followers, u)
	}
	if err := fRows.Err(); err != nil {
		return AccountExport{}, err
	}

	// Following usernames.
	fgRows, err := s.DB.Query(ctx, `
SELECT pr.username
FROM follows f
JOIN profiles pr ON pr.user_id = f.following_id
WHERE f.follower_id = $1::uuid
ORDER BY pr.username ASC`, userID)
	if err != nil {
		return AccountExport{}, err
	}
	defer fgRows.Close()
	for fgRows.Next() {
		var u string
		if err := fgRows.Scan(&u); err != nil {
			return AccountExport{}, err
		}
		out.Following = append(out.Following, u)
	}
	if err := fgRows.Err(); err != nil {
		return AccountExport{}, err
	}

	return out, nil
}
