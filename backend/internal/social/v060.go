package social

import (
	"context"
	"errors"
	"regexp"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"
)

type NotificationPrefs struct {
	Likes    bool `json:"likes"`
	Comments bool `json:"comments"`
	Follows  bool `json:"follows"`
	DMs      bool `json:"dms"`
}

func (s *Service) GetNotificationPrefs(ctx context.Context, userID string) (NotificationPrefs, error) {
	if !validUUID(userID) {
		return NotificationPrefs{}, ErrNotFound
	}
	var p NotificationPrefs
	err := s.DB.QueryRow(ctx, `
SELECT notify_likes, notify_comments, notify_follows, notify_dms
FROM profiles WHERE user_id = $1::uuid`, userID).Scan(&p.Likes, &p.Comments, &p.Follows, &p.DMs)
	if errors.Is(err, pgx.ErrNoRows) {
		return NotificationPrefs{Likes: true, Comments: true, Follows: true, DMs: true}, nil
	}
	return p, err
}

func (s *Service) UpdateNotificationPrefs(ctx context.Context, userID string, likes, comments, follows, dms *bool) (NotificationPrefs, error) {
	if !validUUID(userID) {
		return NotificationPrefs{}, ErrNotFound
	}
	var p NotificationPrefs
	err := s.DB.QueryRow(ctx, `
UPDATE profiles
SET notify_likes = COALESCE($2, notify_likes),
    notify_comments = COALESCE($3, notify_comments),
    notify_follows = COALESCE($4, notify_follows),
    notify_dms = COALESCE($5, notify_dms),
    updated_at = now()
WHERE user_id = $1::uuid
RETURNING notify_likes, notify_comments, notify_follows, notify_dms`,
		userID, likes, comments, follows, dms).Scan(&p.Likes, &p.Comments, &p.Follows, &p.DMs)
	return p, err
}

// AllowsNotification returns true if userID allows notifications of kind (like|comment|follow|dm).
func (s *Service) AllowsNotification(ctx context.Context, userID, kind string) bool {
	p, err := s.GetNotificationPrefs(ctx, userID)
	if err != nil {
		return true
	}
	switch kind {
	case "like":
		return p.Likes
	case "comment":
		return p.Comments
	case "follow":
		return p.Follows
	case "dm", "message":
		return p.DMs
	default:
		return true
	}
}

var hashtagTokenRe = regexp.MustCompile(`^[A-Za-z0-9_]{1,50}$`)

// ExploreByTag returns recent visible posts containing #tag (case-insensitive whole token).
func (s *Service) ExploreByTag(ctx context.Context, viewerID, rawTag, rawCursor string, limit int) (PostPage, error) {
	tag := strings.TrimPrefix(strings.TrimSpace(rawTag), "#")
	if !hashtagTokenRe.MatchString(tag) {
		return PostPage{}, ErrInvalidQuery
	}
	if limit < 1 || limit > MaxPageSize {
		return PostPage{}, ErrInvalidLimit
	}
	cursor, err := decodeCursor(rawCursor)
	if err != nil {
		return PostPage{}, err
	}
	var cursorTime, cursorID any
	if cursor != nil {
		cursorTime, cursorID = cursor.CreatedAt, cursor.ID
	}
	pattern := `(^|[^A-Za-z0-9_])#` + tag + `($|[^A-Za-z0-9_])`
	rows, err := s.DB.Query(ctx, `
SELECT p.id, p.caption, p.image_key, p.image_width, p.image_height, p.created_at,
  pr.user_id, pr.username, pr.display_name, pr.avatar_key, pr.is_verified,
  p.comments_disabled, p.hide_like_count, p.sharing_disabled, p.visibility, p.location, p.aspect_mode, p.published_at,
  EXISTS (SELECT 1 FROM follows f WHERE f.follower_id = $1 AND f.following_id = p.user_id),
  EXISTS (SELECT 1 FROM follow_requests fr WHERE fr.requester_id = $1 AND fr.recipient_id = p.user_id),
  p.user_id = $1,
  (SELECT count(*) FROM post_likes pl WHERE pl.post_id = p.id),
  (SELECT count(*) FROM comments c WHERE c.post_id = p.id),
  (SELECT count(*) FROM post_shares ps WHERE ps.post_id = p.id),
  EXISTS (SELECT 1 FROM post_likes pl WHERE pl.post_id = p.id AND pl.user_id = $1),
  EXISTS (SELECT 1 FROM post_bookmarks bm WHERE bm.post_id = p.id AND bm.user_id = $1)
FROM posts p
JOIN profiles pr ON pr.user_id = p.user_id
JOIN users u ON u.id = p.user_id AND u.status = 'active'
WHERE p.caption ~* $5
  AND NOT EXISTS (SELECT 1 FROM user_blocks b WHERE (b.blocker_id = $1 AND b.blocked_id = p.user_id) OR (b.blocker_id = p.user_id AND b.blocked_id = $1))
  AND ($2::timestamptz IS NULL OR (p.created_at, p.id) < ($2::timestamptz, $3::uuid))
  AND can_view_content($1, p.user_id)
  AND (p.user_id = $1 OR p.published_at <= now())
  AND (p.user_id = $1 OR p.visibility = 'default' OR (p.visibility = 'followers' AND EXISTS (SELECT 1 FROM follows f WHERE f.follower_id = $1 AND f.following_id = p.user_id)))
ORDER BY p.created_at DESC, p.id DESC
LIMIT $4`, viewerID, cursorTime, cursorID, limit+1, pattern)
	if err != nil {
		return PostPage{}, err
	}
	defer rows.Close()
	posts := make([]Post, 0, limit)
	var lastCreated time.Time
	var lastID string
	hasMore := false
	for rows.Next() {
		if len(posts) == limit {
			hasMore = true
			break
		}
		post, _, avatarKey, err := scanPost(rows)
		if err != nil {
			return PostPage{}, err
		}
		post.ImageURL = postImagePath(post.ID)
		post.Author.AvatarURL, err = s.avatarURL(avatarKey)
		if err != nil {
			return PostPage{}, err
		}
		posts = append(posts, post)
		lastCreated, lastID = post.CreatedAt, post.ID
	}
	if err := rows.Err(); err != nil {
		return PostPage{}, err
	}
	s.attachPostMedia(ctx, posts)
	page := PostPage{Posts: posts}
	if hasMore {
		page.NextCursor = encodeCursor(lastCreated, lastID)
	}
	return page, nil
}

// SearchMessages searches non-deleted messages within a conversation the viewer belongs to.
func (s *Service) SearchMessages(ctx context.Context, viewerID, conversationID, rawQuery string, limit int) ([]Message, error) {
	if !validUUID(conversationID) {
		return nil, ErrNotFound
	}
	q := strings.TrimSpace(rawQuery)
	if q == "" || utf8.RuneCountInString(q) > 100 {
		return nil, ErrInvalidQuery
	}
	if limit < 1 || limit > MaxPageSize {
		limit = 25
	}
	escaped := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(q)
	pattern := "%" + escaped + "%"
	rows, err := s.DB.Query(ctx, `
SELECT `+messageSelect+`
FROM messages m
`+messageJoins+`
JOIN conversations c ON c.id = m.conversation_id
WHERE m.conversation_id = $2::uuid
  AND (c.user_low = $1::uuid OR c.user_high = $1::uuid)
  AND m.deleted_at IS NULL
  AND m.body ILIKE $3 ESCAPE '\'
  AND `+conversationUnblocked+`
ORDER BY m.created_at DESC, m.id DESC
LIMIT $4`, viewerID, conversationID, pattern, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]Message, 0, limit)
	for rows.Next() {
		m, err := scanMessageRow(rows, viewerID)
		if err != nil {
			return nil, err
		}
		out = append(out, m)
	}
	return out, rows.Err()
}

// CreateCommentReply creates a comment optionally replying to parentID (flattened to 1 level).
func (s *Service) CreateCommentReply(ctx context.Context, userID, postID, rawBody, parentID string) (Comment, error) {
	parentID = strings.TrimSpace(parentID)
	if parentID == "" {
		return s.CreateComment(ctx, userID, postID, rawBody)
	}
	if !validUUID(postID) || !validUUID(parentID) {
		return Comment{}, ErrNotFound
	}
	body, err := ValidateComment(rawBody)
	if err != nil {
		return Comment{}, err
	}
	var resolvedParent string
	err = s.DB.QueryRow(ctx, `
SELECT COALESCE(c.parent_id, c.id)::text
FROM comments c
WHERE c.id = $1::uuid AND c.post_id = $2::uuid`, parentID, postID).Scan(&resolvedParent)
	if errors.Is(err, pgx.ErrNoRows) {
		return Comment{}, ErrNotFound
	}
	if err != nil {
		return Comment{}, err
	}
	var comment Comment
	err = s.DB.QueryRow(ctx, `
WITH inserted AS (
  INSERT INTO comments(post_id, user_id, body, parent_id)
  SELECT p.id, $2, $3, $4::uuid FROM posts p
  JOIN users u ON u.id = p.user_id AND u.status = 'active'
  WHERE p.id = $1 AND can_view_content($2, p.user_id)
    AND (NOT p.comments_disabled OR p.user_id = $2)
  RETURNING id, post_id, user_id, body, created_at, parent_id
), notified AS (
  INSERT INTO notifications(recipient_id, actor_id, type, post_id, comment_id)
  SELECT p.user_id, inserted.user_id, 'comment', inserted.post_id, inserted.id
  FROM inserted
  JOIN posts p ON p.id = inserted.post_id
  WHERE p.user_id <> inserted.user_id
  ON CONFLICT DO NOTHING
)
SELECT i.id, i.post_id, i.body, i.created_at, COALESCE(i.parent_id::text, ''), pr.user_id, pr.username, pr.display_name
FROM inserted i
JOIN profiles pr ON pr.user_id = i.user_id`, postID, userID, body, resolvedParent).Scan(
		&comment.ID, &comment.PostID, &comment.Body, &comment.CreatedAt, &comment.ParentID,
		&comment.Author.UserID, &comment.Author.Username, &comment.Author.DisplayName,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return Comment{}, ErrNotFound
	}
	if err != nil {
		return Comment{}, err
	}
	comment.IsMine = true
	return comment, nil
}
