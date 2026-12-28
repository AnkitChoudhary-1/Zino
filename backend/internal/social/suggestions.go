package social

import "context"

// SuggestUsers prioritizes people followed by accounts the viewer follows.
// New viewers start with recent public posts, then recently joined profiles.
func (s *Service) SuggestUsers(ctx context.Context, viewerID string) (UserPage, error) {
	rows, err := s.DB.Query(ctx, `
WITH connections AS (
  SELECT second.following_id, count(*) AS shared
  FROM follows first
  JOIN follows second ON second.follower_id = first.following_id
  JOIN users peer ON peer.id = first.following_id AND peer.status = 'active'
  WHERE first.follower_id = $1
  GROUP BY second.following_id
)
SELECT p.user_id, p.username, p.display_name, p.bio, p.created_at, p.avatar_key, p.is_verified,
  (SELECT count(*) FROM follows WHERE following_id = p.user_id),
  (SELECT count(*) FROM follows WHERE follower_id = p.user_id),
  (SELECT count(*) FROM posts WHERE user_id = p.user_id AND visibility = 'default' AND published_at <= now())
FROM profiles p
JOIN users u ON u.id = p.user_id AND u.status = 'active' AND u.email_verified_at IS NOT NULL
LEFT JOIN connections c ON c.following_id = p.user_id
WHERE p.user_id <> $1 AND p.onboarded AND NOT p.is_private
  AND NOT EXISTS (SELECT 1 FROM follows WHERE follower_id = $1 AND following_id = p.user_id)
  AND NOT EXISTS (SELECT 1 FROM follow_requests WHERE requester_id = $1 AND recipient_id = p.user_id)
  AND NOT EXISTS (SELECT 1 FROM user_blocks WHERE (blocker_id = $1 AND blocked_id = p.user_id)
                                            OR (blocker_id = p.user_id AND blocked_id = $1))
ORDER BY c.shared DESC NULLS LAST,
  (SELECT max(published_at) FROM posts WHERE user_id = p.user_id AND visibility = 'default' AND published_at <= now()) DESC NULLS LAST,
  p.created_at DESC, p.user_id
LIMIT 12`, viewerID)
	if err != nil {
		return UserPage{}, err
	}
	defer rows.Close()
	page := UserPage{Users: make([]Profile, 0, 12)}
	for rows.Next() {
		p := Profile{CanViewContent: true, Onboarded: true}
		var key string
		if err := rows.Scan(&p.UserID, &p.Username, &p.DisplayName, &p.Bio, &p.CreatedAt, &key,
			&p.IsVerified, &p.FollowerCount, &p.FollowingCount, &p.PostCount); err != nil {
			return UserPage{}, err
		}
		p.AvatarURL, err = s.avatarURL(key)
		if err != nil {
			return UserPage{}, err
		}
		page.Users = append(page.Users, p)
	}
	return page, rows.Err()
}
