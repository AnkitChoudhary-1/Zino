package social

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
)

const MaxPostImages = 10

func postMediaPath(postID string, position int) string {
	return fmt.Sprintf("/v1/posts/%s/media/%d", postID, position)
}

func (s *Service) CreatePostWithImages(ctx context.Context, userID, caption string, images [][]byte, opts ...PostControls) (Post, error) {
	if s.Media == nil {
		return Post{}, ErrMediaNotConfigured
	}
	caption, err := ValidateCaption(caption)
	if err != nil {
		return Post{}, err
	}
	if len(images) == 0 || len(images) > MaxPostImages {
		return Post{}, ErrInvalidImage
	}
	controls := PostControls{Visibility: "default", AspectMode: "original"}
	if len(opts) > 0 {
		controls = opts[0]
		switch controls.Visibility {
		case "default", "followers", "only_me":
		default:
			controls.Visibility = "default"
		}
		switch controls.AspectMode {
		case "original", "1:1", "4:5", "16:9":
		default:
			controls.AspectMode = "original"
		}
		if len(controls.Location) > 120 {
			controls.Location = controls.Location[:120]
		}
	}
	publishedAt := time.Now().UTC()
	if controls.PublishedAt != nil && controls.PublishedAt.After(publishedAt) {
		publishedAt = controls.PublishedAt.UTC()
	}

	sanitized := make([]SanitizedImage, 0, len(images))
	for _, raw := range images {
		if ext, ct, verr := ValidateVideo(raw); verr == nil {
			sanitized = append(sanitized, SanitizedImage{
				Extension:   ext,
				ContentType: ct,
				Data:        raw,
			})
			continue
		}
		img, err := ValidateAndSanitizeImageWithSize(raw)
		if err != nil {
			return Post{}, err
		}
		sanitized = append(sanitized, img)
	}

	keys := make([]string, 0, len(sanitized))
	cleanup := func() {
		cleanupCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		for _, k := range keys {
			if deleteErr := s.Media.Delete(cleanupCtx, k); deleteErr != nil && s.Log != nil {
				s.Log.Error("post media cleanup failed")
			}
		}
	}
	for _, img := range sanitized {
		key, err := newObjectKey(img.Extension)
		if err != nil {
			cleanup()
			return Post{}, err
		}
		if err = s.Media.Put(ctx, key, img.ContentType, img.Data); err != nil {
			cleanup()
			return Post{}, err
		}
		keys = append(keys, key)
	}

	first := sanitized[0]
	var post Post
	var imageKey string
	tx, err := s.DB.Begin(ctx)
	if err != nil {
		cleanup()
		return Post{}, err
	}
	defer tx.Rollback(ctx)
	err = tx.QueryRow(ctx, `
WITH inserted AS (
  INSERT INTO posts(user_id, caption, image_key, image_width, image_height, comments_disabled, hide_like_count, sharing_disabled, visibility, location, aspect_mode, published_at)
  VALUES($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12)
  RETURNING id, user_id, caption, image_key, image_width, image_height, comments_disabled, hide_like_count, sharing_disabled, visibility, location, aspect_mode, published_at, created_at
)
SELECT i.id, i.caption, i.image_key, i.image_width, i.image_height,
       i.comments_disabled, i.hide_like_count, i.sharing_disabled, i.visibility, i.location,
       i.aspect_mode, i.published_at,
       i.created_at, p.user_id, p.username, p.display_name, p.is_verified
FROM inserted i
JOIN profiles p ON p.user_id = i.user_id`,
		userID, caption, keys[0], first.Width, first.Height,
		controls.CommentsDisabled, controls.HideLikeCount, controls.SharingDisabled, controls.Visibility, controls.Location,
		controls.AspectMode, publishedAt,
	).Scan(
		&post.ID, &post.Caption, &imageKey, &post.ImageWidth, &post.ImageHeight,
		&post.CommentsDisabled, &post.HideLikeCount, &post.SharingDisabled, &post.Visibility, &post.Location,
		&post.AspectMode, &post.PublishedAt,
		&post.CreatedAt, &post.Author.UserID, &post.Author.Username, &post.Author.DisplayName, &post.Author.IsVerified,
	)
	if err != nil {
		cleanup()
		return Post{}, fmt.Errorf("insert post: %w", err)
	}

	media := make([]PostMedia, 0, len(sanitized))
	for idx, img := range sanitized {
		alt := ""
		if idx < len(controls.AltTexts) {
			alt = controls.AltTexts[idx]
			if len(alt) > 300 {
				alt = alt[:300]
			}
		}
		if _, err := tx.Exec(ctx, `
INSERT INTO post_media(post_id, position, image_key, image_width, image_height, content_type, alt_text)
VALUES ($1::uuid, $2, $3, $4, $5, $6, $7)`,
			post.ID, idx, keys[idx], img.Width, img.Height, img.ContentType, alt); err != nil {
			cleanup()
			return Post{}, fmt.Errorf("insert post media: %w", err)
		}
		media = append(media, PostMedia{
			URL:         postMediaPath(post.ID, idx),
			Width:       img.Width,
			Height:      img.Height,
			ContentType: img.ContentType,
			AltText:     alt,
		})
	}

	if err := recordDelivery(ctx, tx, userID, post.ID); err != nil {
		cleanup()
		return Post{}, err
	}
	if err := tx.Commit(ctx); err != nil {
		if errors.Is(err, pgx.ErrTxCommitRollback) {
			cleanup()
		}
		return Post{}, fmt.Errorf("commit post: %w", err)
	}

	post.Author.IsMe = true
	post.ImageURL = postImagePath(post.ID)
	post.Media = media
	return post, nil
}

// attachPostMedia hydrates post.Media in one batch query for a slice of posts.
func (s *Service) attachPostMedia(ctx context.Context, posts []Post) {
	if len(posts) == 0 {
		return
	}
	ids := make([]string, len(posts))
	index := make(map[string]int, len(posts))
	for i := range posts {
		ids[i] = posts[i].ID
		index[posts[i].ID] = i
	}
	rows, err := s.DB.Query(ctx, `
SELECT post_id::text, position, image_width, image_height, content_type, alt_text
FROM post_media
WHERE post_id = ANY($1::uuid[])
ORDER BY position ASC`, ids)
	if err != nil {
		return
	}
	defer rows.Close()
	for rows.Next() {
		var postID, contentType, altText string
		var pos, w, h int
		if err := rows.Scan(&postID, &pos, &w, &h, &contentType, &altText); err != nil {
			return
		}
		if i, ok := index[postID]; ok {
			posts[i].Media = append(posts[i].Media, PostMedia{
				URL:         postMediaPath(postID, pos),
				Width:       w,
				Height:      h,
				ContentType: contentType,
				AltText:     altText,
			})
		}
	}
}

// PostMediaKey returns the object key and content type for a post's media item at position.
func (s *Service) PostMediaKey(ctx context.Context, viewerID, postID string, position int) (string, string, error) {
	if !validUUID(postID) || position < 0 || position >= MaxPostImages {
		return "", "", ErrNotFound
	}
	var key, contentType string
	err := s.DB.QueryRow(ctx, `
SELECT pm.image_key, pm.content_type
FROM post_media pm
JOIN posts p ON p.id = pm.post_id
JOIN users u ON u.id = p.user_id AND u.status = 'active'
WHERE pm.post_id = $1::uuid AND pm.position = $2
  AND can_view_content($3::uuid, p.user_id)`, postID, position, viewerID).Scan(&key, &contentType)
	if err != nil {
		if position == 0 {
			fallbackKey, ferr := s.ImageKey(ctx, viewerID, postID)
			if ferr != nil {
				return "", "", ferr
			}
			return fallbackKey, "", nil
		}
		return "", "", ErrNotFound
	}
	return key, contentType, nil
}
