package social

import (
	"context"
	"strings"
	"time"
)

type AdminOverview struct {
	Users         int64 `json:"users"`
	VerifiedUsers int64 `json:"verified_users"`
	Posts         int64 `json:"posts"`
	Comments      int64 `json:"comments"`
	Likes         int64 `json:"likes"`
	Messages      int64 `json:"messages"`
}

type AdminUser struct {
	UserID       string     `json:"user_id"`
	Username     string     `json:"username"`
	DisplayName  string     `json:"display_name"`
	Email        string     `json:"email"`
	Status       string     `json:"status"`
	IsVerified   bool       `json:"is_verified"`
	IsPrivate    bool       `json:"is_private"`
	Onboarded    bool       `json:"onboarded"`
	BirthDate    string     `json:"birth_date,omitempty"`
	PostCount    int64      `json:"post_count"`
	LikeCount    int64      `json:"like_count"`
	CommentCount int64      `json:"comment_count"`
	Followers    int64      `json:"followers"`
	Following    int64      `json:"following"`
	MessagesSent int64      `json:"messages_sent"`
	LastActiveAt *time.Time `json:"last_active_at,omitempty"`
	CreatedAt    time.Time  `json:"created_at"`
}

type AdminActivity struct {
	Kind      string    `json:"kind"`
	Actor     string    `json:"actor"`
	Target    string    `json:"target"`
	Detail    string    `json:"detail"`
	CreatedAt time.Time `json:"created_at"`
}

func (s *Service) AdminOverview(ctx context.Context) (AdminOverview, error) {
	var o AdminOverview
	err := s.DB.QueryRow(ctx, `
SELECT
  (SELECT count(*) FROM users),
  (SELECT count(*) FROM profiles WHERE is_verified = true),
  (SELECT count(*) FROM posts),
  (SELECT count(*) FROM comments),
  (SELECT count(*) FROM post_likes),
  (SELECT count(*) FROM messages WHERE deleted_at IS NULL)`).Scan(
		&o.Users, &o.VerifiedUsers, &o.Posts, &o.Comments, &o.Likes, &o.Messages,
	)
	return o, err
}

func (s *Service) AdminUsers(ctx context.Context, query string, limit int) ([]AdminUser, error) {
	if limit < 1 || limit > 200 {
		limit = 100
	}
	q := strings.TrimSpace(query)
	pattern := "%" + strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(q) + "%"
	rows, err := s.DB.Query(ctx, `
SELECT p.user_id::text, p.username, p.display_name, u.email, u.status,
  p.is_verified, p.is_private, p.onboarded, COALESCE(p.birth_date::text, ''),
  (SELECT count(*) FROM posts po WHERE po.user_id = p.user_id),
  (SELECT count(*) FROM post_likes pl WHERE pl.user_id = p.user_id),
  (SELECT count(*) FROM comments c WHERE c.user_id = p.user_id),
  (SELECT count(*) FROM follows f WHERE f.following_id = p.user_id),
  (SELECT count(*) FROM follows f WHERE f.follower_id = p.user_id),
  (SELECT count(*) FROM messages m WHERE m.sender_id = p.user_id AND m.deleted_at IS NULL),
  p.last_active_at,
  u.created_at
FROM profiles p
JOIN users u ON u.id = p.user_id
WHERE ($1 = '' OR p.username ILIKE $2 ESCAPE '\' OR p.display_name ILIKE $2 ESCAPE '\' OR u.email ILIKE $2 ESCAPE '\')
ORDER BY u.created_at DESC
LIMIT $3`, q, pattern, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]AdminUser, 0)
	for rows.Next() {
		var u AdminUser
		if err := rows.Scan(
			&u.UserID, &u.Username, &u.DisplayName, &u.Email, &u.Status,
			&u.IsVerified, &u.IsPrivate, &u.Onboarded, &u.BirthDate,
			&u.PostCount, &u.LikeCount, &u.CommentCount, &u.Followers, &u.Following,
			&u.MessagesSent, &u.LastActiveAt, &u.CreatedAt,
		); err != nil {
			return nil, err
		}
		out = append(out, u)
	}
	return out, rows.Err()
}

func (s *Service) SetUserVerified(ctx context.Context, userID string, verified bool) error {
	if !validUUID(userID) {
		return ErrNotFound
	}
	tag, err := s.DB.Exec(ctx, `UPDATE profiles SET is_verified = $2, updated_at = now() WHERE user_id = $1::uuid`, userID, verified)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return ErrNotFound
	}
	return nil
}

func (s *Service) AdminRecentActivity(ctx context.Context, limit int) ([]AdminActivity, error) {
	if limit < 1 || limit > 100 {
		limit = 40
	}
	rows, err := s.DB.Query(ctx, `
SELECT kind, actor, target, detail, created_at FROM (
  SELECT 'post' AS kind, pr.username AS actor, '' AS target, left(p.caption, 100) AS detail, p.created_at
  FROM posts p JOIN profiles pr ON pr.user_id = p.user_id
  UNION ALL
  SELECT 'comment' AS kind, pr.username AS actor, '' AS target, left(c.body, 100) AS detail, c.created_at
  FROM comments c JOIN profiles pr ON pr.user_id = c.user_id
  UNION ALL
  SELECT 'follow' AS kind, a.username AS actor, b.username AS target, 'followed @' || b.username AS detail, f.created_at
  FROM follows f
  JOIN profiles a ON a.user_id = f.follower_id
  JOIN profiles b ON b.user_id = f.following_id
  UNION ALL
  SELECT 'like' AS kind, pr.username AS actor, '' AS target, 'liked a post' AS detail, pl.created_at
  FROM post_likes pl JOIN profiles pr ON pr.user_id = pl.user_id
) act
ORDER BY created_at DESC
LIMIT $1`, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]AdminActivity, 0)
	for rows.Next() {
		var a AdminActivity
		if err := rows.Scan(&a.Kind, &a.Actor, &a.Target, &a.Detail, &a.CreatedAt); err != nil {
			return nil, err
		}
		out = append(out, a)
	}
	return out, rows.Err()
}
