package social

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"
)

const MaxStoryCaptionRunes = 280

var allowedStoryEmojis = map[string]bool{
	"❤️": true,
	"🔥":  true,
	"😂":  true,
	"👏":  true,
	"😮":  true,
}

type StoryItem struct {
	ID            string    `json:"id"`
	UserID        string    `json:"user_id"`
	MediaType     string    `json:"media_type"`
	ContentType   string    `json:"content_type"`
	MediaURL      string    `json:"media_url"`
	Width         int       `json:"width"`
	Height        int       `json:"height"`
	Caption       string    `json:"caption"`
	CreatedAt     time.Time `json:"created_at"`
	ExpiresAt     time.Time `json:"expires_at"`
	Viewed        bool      `json:"viewed"`
	ViewerCount   int       `json:"viewer_count"`
	ReactionCount int       `json:"reaction_count"`
	MyReaction    string    `json:"my_reaction,omitempty"`
	IsOwner       bool      `json:"is_owner"`
}

type StoryGroup struct {
	UserID      string      `json:"user_id"`
	Username    string      `json:"username"`
	DisplayName string      `json:"display_name"`
	AvatarURL   string      `json:"avatar_url,omitempty"`
	IsVerified  bool        `json:"is_verified"`
	IsSelf      bool        `json:"is_self"`
	HasUnseen   bool        `json:"has_unseen"`
	LatestAt    time.Time   `json:"latest_at"`
	Stories     []StoryItem `json:"stories"`
}

type StoryViewer struct {
	UserID      string    `json:"user_id"`
	Username    string    `json:"username"`
	DisplayName string    `json:"display_name"`
	AvatarURL   string    `json:"avatar_url,omitempty"`
	IsVerified  bool      `json:"is_verified"`
	ViewedAt    time.Time `json:"viewed_at"`
	Emoji       string    `json:"emoji,omitempty"`
}

func storyMediaPath(storyID string) string {
	return fmt.Sprintf("/v1/stories/%s/media", storyID)
}

func (s *Service) CreateStory(ctx context.Context, userID, rawCaption string, data []byte) (StoryItem, error) {
	if s.Media == nil {
		return StoryItem{}, ErrMediaNotConfigured
	}
	caption := strings.TrimSpace(rawCaption)
	if utf8.RuneCountInString(caption) > MaxStoryCaptionRunes {
		return StoryItem{}, ErrInvalidCaption
	}
	if len(data) == 0 {
		return StoryItem{}, ErrInvalidImage
	}

	var sanitized SanitizedImage
	mediaType := "image"
	if ext, ct, verr := ValidateVideo(data); verr == nil {
		mediaType = "video"
		sanitized = SanitizedImage{
			Extension:   ext,
			ContentType: ct,
			Data:        data,
		}
	} else {
		img, err := ValidateAndSanitizeImageWithSize(data)
		if err != nil {
			return StoryItem{}, err
		}
		sanitized = img
	}

	key, err := newObjectKey(sanitized.Extension)
	if err != nil {
		return StoryItem{}, err
	}
	if err = s.Media.Put(ctx, key, sanitized.ContentType, sanitized.Data); err != nil {
		return StoryItem{}, err
	}
	cleanup := func() {
		cleanupCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if deleteErr := s.Media.Delete(cleanupCtx, key); deleteErr != nil && s.Log != nil {
			s.Log.Error("story media cleanup failed")
		}
	}

	tx, err := s.DB.Begin(ctx)
	if err != nil {
		cleanup()
		return StoryItem{}, err
	}
	defer tx.Rollback(ctx)
	var item StoryItem
	err = tx.QueryRow(ctx, `
INSERT INTO stories(user_id, media_key, media_type, content_type, width, height, caption)
VALUES($1::uuid, $2, $3, $4, $5, $6, $7)
RETURNING id, user_id, media_type, content_type, width, height, caption, created_at, expires_at`,
		userID, key, mediaType, sanitized.ContentType, sanitized.Width, sanitized.Height, caption,
	).Scan(
		&item.ID, &item.UserID, &item.MediaType, &item.ContentType,
		&item.Width, &item.Height, &item.Caption, &item.CreatedAt, &item.ExpiresAt,
	)
	if err != nil {
		cleanup()
		return StoryItem{}, err
	}
	if err = recordDelivery(ctx, tx, userID, item.ID); err != nil {
		cleanup()
		return StoryItem{}, err
	}
	if err = tx.Commit(ctx); err != nil {
		if errors.Is(err, pgx.ErrTxCommitRollback) {
			cleanup()
		}
		return StoryItem{}, err
	}
	item.MediaURL = storyMediaPath(item.ID)
	item.IsOwner = true
	return item, nil
}

// StoryTray returns active stories for the viewer + accounts they follow (Option A).
func (s *Service) StoryTray(ctx context.Context, viewerID string) ([]StoryGroup, error) {
	if !validUUID(viewerID) {
		return nil, ErrNotFound
	}
	rows, err := s.DB.Query(ctx, `
SELECT st.id, st.user_id, st.media_type, st.content_type, st.width, st.height, st.caption,
       st.created_at, st.expires_at,
       pr.username, pr.display_name, pr.avatar_key, pr.is_verified,
       (st.user_id = $1::uuid) AS is_owner,
       EXISTS (SELECT 1 FROM story_views sv WHERE sv.story_id = st.id AND sv.viewer_id = $1::uuid) AS viewed,
       (SELECT count(*) FROM story_views sv WHERE sv.story_id = st.id) AS viewer_count,
       (SELECT count(*) FROM story_reactions sr WHERE sr.story_id = st.id) AS reaction_count,
       COALESCE((SELECT sr.emoji FROM story_reactions sr WHERE sr.story_id = st.id AND sr.user_id = $1::uuid), '') AS my_reaction
FROM stories st
JOIN profiles pr ON pr.user_id = st.user_id
JOIN users u ON u.id = st.user_id AND u.status = 'active'
WHERE st.deleted_at IS NULL
  AND st.expires_at > now()
  AND (
    st.user_id = $1::uuid
    OR EXISTS (SELECT 1 FROM follows f WHERE f.follower_id = $1::uuid AND f.following_id = st.user_id)
  )
  AND NOT EXISTS (
    SELECT 1 FROM user_blocks b
    WHERE (b.blocker_id = $1::uuid AND b.blocked_id = st.user_id)
       OR (b.blocker_id = st.user_id AND b.blocked_id = $1::uuid)
  )
ORDER BY st.created_at ASC`, viewerID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	groupMap := make(map[string]*StoryGroup)
	order := make([]string, 0)
	for rows.Next() {
		var item StoryItem
		var username, displayName, avatarKey string
		var isVerified bool
		if err := rows.Scan(
			&item.ID, &item.UserID, &item.MediaType, &item.ContentType,
			&item.Width, &item.Height, &item.Caption, &item.CreatedAt, &item.ExpiresAt,
			&username, &displayName, &avatarKey, &isVerified,
			&item.IsOwner, &item.Viewed, &item.ViewerCount, &item.ReactionCount, &item.MyReaction,
		); err != nil {
			return nil, err
		}
		item.MediaURL = storyMediaPath(item.ID)
		g, ok := groupMap[item.UserID]
		if !ok {
			avURL, _ := s.avatarURL(avatarKey)
			g = &StoryGroup{
				UserID:      item.UserID,
				Username:    username,
				DisplayName: displayName,
				AvatarURL:   avURL,
				IsVerified:  isVerified,
				IsSelf:      item.IsOwner,
				LatestAt:    item.CreatedAt,
				Stories:     make([]StoryItem, 0, 2),
			}
			groupMap[item.UserID] = g
			order = append(order, item.UserID)
		}
		if item.CreatedAt.After(g.LatestAt) {
			g.LatestAt = item.CreatedAt
		}
		if !item.Viewed && !item.IsOwner {
			g.HasUnseen = true
		}
		g.Stories = append(g.Stories, item)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}

	groups := make([]StoryGroup, 0, len(order))
	for _, uid := range order {
		groups = append(groups, *groupMap[uid])
	}
	sort.SliceStable(groups, func(i, j int) bool {
		if groups[i].IsSelf != groups[j].IsSelf {
			return groups[i].IsSelf
		}
		if groups[i].HasUnseen != groups[j].HasUnseen {
			return groups[i].HasUnseen
		}
		return groups[i].LatestAt.After(groups[j].LatestAt)
	})
	return groups, nil
}

func (s *Service) UserStories(ctx context.Context, viewerID, targetUserID string) ([]StoryItem, error) {
	if !validUUID(viewerID) || !validUUID(targetUserID) {
		return nil, ErrNotFound
	}
	rows, err := s.DB.Query(ctx, `
SELECT st.id, st.user_id, st.media_type, st.content_type, st.width, st.height, st.caption,
       st.created_at, st.expires_at,
       (st.user_id = $1::uuid) AS is_owner,
       EXISTS (SELECT 1 FROM story_views sv WHERE sv.story_id = st.id AND sv.viewer_id = $1::uuid) AS viewed,
       (SELECT count(*) FROM story_views sv WHERE sv.story_id = st.id) AS viewer_count,
       (SELECT count(*) FROM story_reactions sr WHERE sr.story_id = st.id) AS reaction_count,
       COALESCE((SELECT sr.emoji FROM story_reactions sr WHERE sr.story_id = st.id AND sr.user_id = $1::uuid), '') AS my_reaction
FROM stories st
JOIN users u ON u.id = st.user_id AND u.status = 'active'
WHERE st.user_id = $2::uuid
  AND st.deleted_at IS NULL
  AND st.expires_at > now()
  AND can_view_content($1::uuid, st.user_id)
  AND NOT EXISTS (
    SELECT 1 FROM user_blocks b
    WHERE (b.blocker_id = $1::uuid AND b.blocked_id = st.user_id)
       OR (b.blocker_id = st.user_id AND b.blocked_id = $1::uuid)
  )
ORDER BY st.created_at ASC`, viewerID, targetUserID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	items := make([]StoryItem, 0)
	for rows.Next() {
		var item StoryItem
		if err := rows.Scan(
			&item.ID, &item.UserID, &item.MediaType, &item.ContentType,
			&item.Width, &item.Height, &item.Caption, &item.CreatedAt, &item.ExpiresAt,
			&item.IsOwner, &item.Viewed, &item.ViewerCount, &item.ReactionCount, &item.MyReaction,
		); err != nil {
			return nil, err
		}
		item.MediaURL = storyMediaPath(item.ID)
		items = append(items, item)
	}
	return items, rows.Err()
}

func (s *Service) StoryMediaKey(ctx context.Context, viewerID, storyID string) (string, string, error) {
	if !validUUID(viewerID) || !validUUID(storyID) {
		return "", "", ErrNotFound
	}
	var key, contentType string
	err := s.DB.QueryRow(ctx, `
SELECT st.media_key, st.content_type
FROM stories st
JOIN users u ON u.id = st.user_id AND u.status = 'active'
WHERE st.id = $2::uuid
  AND st.deleted_at IS NULL
  AND st.expires_at > now()
  AND can_view_content($1::uuid, st.user_id)
  AND NOT EXISTS (
    SELECT 1 FROM user_blocks b
    WHERE (b.blocker_id = $1::uuid AND b.blocked_id = st.user_id)
       OR (b.blocker_id = st.user_id AND b.blocked_id = $1::uuid)
  )`, viewerID, storyID).Scan(&key, &contentType)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", "", ErrNotFound
	}
	return key, contentType, err
}

func (s *Service) MarkStoryViewed(ctx context.Context, viewerID, storyID string) error {
	if !validUUID(viewerID) || !validUUID(storyID) {
		return ErrNotFound
	}
	var ownerID string
	err := s.DB.QueryRow(ctx, `
SELECT st.user_id
FROM stories st
WHERE st.id = $2::uuid
  AND st.deleted_at IS NULL
  AND st.expires_at > now()
  AND can_view_content($1::uuid, st.user_id)
  AND NOT EXISTS (
    SELECT 1 FROM user_blocks b
    WHERE (b.blocker_id = $1::uuid AND b.blocked_id = st.user_id)
       OR (b.blocker_id = st.user_id AND b.blocked_id = $1::uuid)
  )`, viewerID, storyID).Scan(&ownerID)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	if ownerID == viewerID {
		return nil
	}
	_, err = s.DB.Exec(ctx, `
INSERT INTO story_views(story_id, viewer_id)
VALUES($1::uuid, $2::uuid)
ON CONFLICT (story_id, viewer_id) DO NOTHING`, storyID, viewerID)
	return err
}

func (s *Service) ReactToStory(ctx context.Context, viewerID, storyID, emoji string) error {
	if !validUUID(viewerID) || !validUUID(storyID) {
		return ErrNotFound
	}
	if !allowedStoryEmojis[emoji] {
		return ErrInvalidMessage
	}
	var ownerID string
	err := s.DB.QueryRow(ctx, `
SELECT st.user_id
FROM stories st
WHERE st.id = $2::uuid
  AND st.deleted_at IS NULL
  AND st.expires_at > now()
  AND can_view_content($1::uuid, st.user_id)
  AND NOT EXISTS (
    SELECT 1 FROM user_blocks b
    WHERE (b.blocker_id = $1::uuid AND b.blocked_id = st.user_id)
       OR (b.blocker_id = st.user_id AND b.blocked_id = $1::uuid)
  )`, viewerID, storyID).Scan(&ownerID)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	if ownerID == viewerID {
		return nil
	}
	_, err = s.DB.Exec(ctx, `
INSERT INTO story_reactions(story_id, user_id, emoji)
VALUES($1::uuid, $2::uuid, $3)
ON CONFLICT (story_id, user_id) DO UPDATE SET emoji = EXCLUDED.emoji, created_at = now()`,
		storyID, viewerID, emoji)
	return err
}

func (s *Service) RemoveStoryReaction(ctx context.Context, viewerID, storyID string) error {
	if !validUUID(viewerID) || !validUUID(storyID) {
		return ErrNotFound
	}
	_, err := s.DB.Exec(ctx, `
DELETE FROM story_reactions WHERE story_id = $1::uuid AND user_id = $2::uuid`, storyID, viewerID)
	return err
}

func (s *Service) StoryViewers(ctx context.Context, ownerID, storyID string) ([]StoryViewer, error) {
	if !validUUID(ownerID) || !validUUID(storyID) {
		return nil, ErrNotFound
	}
	var exists bool
	err := s.DB.QueryRow(ctx, `
SELECT EXISTS (SELECT 1 FROM stories WHERE id = $1::uuid AND user_id = $2::uuid AND deleted_at IS NULL)`,
		storyID, ownerID).Scan(&exists)
	if err != nil {
		return nil, err
	}
	if !exists {
		return nil, ErrNotFound
	}
	rows, err := s.DB.Query(ctx, `
SELECT pr.user_id, pr.username, pr.display_name, pr.avatar_key, pr.is_verified,
       sv.viewed_at, COALESCE(sr.emoji, '')
FROM story_views sv
JOIN profiles pr ON pr.user_id = sv.viewer_id
LEFT JOIN story_reactions sr ON sr.story_id = sv.story_id AND sr.user_id = sv.viewer_id
WHERE sv.story_id = $1::uuid
ORDER BY sv.viewed_at DESC
LIMIT 200`, storyID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	viewers := make([]StoryViewer, 0)
	for rows.Next() {
		var v StoryViewer
		var avKey string
		if err := rows.Scan(&v.UserID, &v.Username, &v.DisplayName, &avKey, &v.IsVerified, &v.ViewedAt, &v.Emoji); err != nil {
			return nil, err
		}
		v.AvatarURL, _ = s.avatarURL(avKey)
		viewers = append(viewers, v)
	}
	return viewers, rows.Err()
}

func (s *Service) DeleteStory(ctx context.Context, ownerID, storyID string) error {
	if !validUUID(ownerID) || !validUUID(storyID) {
		return ErrNotFound
	}
	var key string
	err := s.DB.QueryRow(ctx, `
UPDATE stories
SET deleted_at = now()
WHERE id = $1::uuid AND user_id = $2::uuid AND deleted_at IS NULL
RETURNING media_key`, storyID, ownerID).Scan(&key)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	if s.Media != nil && key != "" {
		go func(k string) {
			cleanupCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
			defer cancel()
			if delErr := s.Media.Delete(cleanupCtx, k); delErr != nil && s.Log != nil {
				s.Log.Error("story media delete failed")
			}
		}(key)
	}
	return nil
}

func (s *Service) CleanupExpiredStories(ctx context.Context) (int, error) {
	rows, err := s.DB.Query(ctx, `
DELETE FROM stories
WHERE expires_at < now() - interval '1 hour'
   OR (deleted_at IS NOT NULL AND deleted_at < now() - interval '1 hour')
RETURNING media_key`)
	if err != nil {
		return 0, err
	}
	defer rows.Close()
	keys := make([]string, 0)
	for rows.Next() {
		var k string
		if err := rows.Scan(&k); err == nil && k != "" {
			keys = append(keys, k)
		}
	}
	if err := rows.Err(); err != nil {
		return 0, err
	}
	if s.Media != nil {
		for _, k := range keys {
			_ = s.Media.Delete(ctx, k)
		}
	}
	return len(keys), nil
}
