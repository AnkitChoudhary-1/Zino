package main

import (
	"crypto/subtle"
	"net/http"
	"os"
	"strings"
)

func (s *server) requireAdmin(w http.ResponseWriter, r *http.Request) bool {
	expected := strings.TrimSpace(os.Getenv("ADMIN_TOKEN"))
	if expected == "" {
		writeError(w, http.StatusServiceUnavailable, "admin_not_configured")
		return false
	}
	got := strings.TrimSpace(r.Header.Get("X-Admin-Token"))
	if got == "" {
		got = bearer(r)
	}
	if len(got) != len(expected) || subtle.ConstantTimeCompare([]byte(got), []byte(expected)) != 1 {
		writeError(w, http.StatusUnauthorized, "unauthorized")
		return false
	}
	return true
}

func (s *server) adminOverview(w http.ResponseWriter, r *http.Request) {
	if !s.requireAdmin(w, r) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	ov, err := s.social.AdminOverview(ctx)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, ov)
}

func (s *server) adminUsers(w http.ResponseWriter, r *http.Request) {
	if !s.requireAdmin(w, r) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	users, err := s.social.AdminUsers(ctx, r.URL.Query().Get("q"), 200)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"users": users})
}

func (s *server) adminVerifyUser(w http.ResponseWriter, r *http.Request) {
	if !s.requireAdmin(w, r) {
		return
	}
	var input struct {
		Verified bool `json:"verified"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.SetUserVerified(ctx, r.PathValue("id"), input.Verified); err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"verified": input.Verified})
}

func (s *server) adminActivity(w http.ResponseWriter, r *http.Request) {
	if !s.requireAdmin(w, r) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	items, err := s.social.AdminRecentActivity(ctx, 50)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"activity": items})
}

func (s *server) adminDashboardPage(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Security-Policy", "default-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src 'self' data:")
	_, _ = w.Write([]byte(adminDashboardHTML))
}

const adminDashboardHTML = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>Zino Admin Dashboard</title>
<style>
  :root {
    --coral: #DC3054;
    --bg: #0E0E10;
    --surface: #18181B;
    --subtle: #232328;
    --border: #2C2C32;
    --text: #FFFFFF;
    --muted: #A1A1AA;
  }
  * { box-sizing: border-box; }
  body { margin: 0; font-family: system-ui, -apple-system, sans-serif; background: var(--bg); color: var(--text); }
  header { display: flex; align-items: center; justify-content: space-between; padding: 16px 24px; background: var(--surface); border-bottom: 1px solid var(--border); position: sticky; top: 0; z-index: 10; }
  .brand { display: flex; align-items: center; gap: 10px; font-weight: 800; font-size: 18px; }
  .dot { width: 12px; height: 12px; border-radius: 50%; background: var(--coral); display: inline-block; }
  main { max-width: 1180px; margin: 0 auto; padding: 20px; }
  .login { max-width: 400px; margin: 12vh auto; background: var(--surface); border: 1px solid var(--border); border-radius: 18px; padding: 28px; }
  input, select, button { font: inherit; }
  input[type=password], input[type=search] { width: 100%; padding: 11px 13px; border-radius: 10px; border: 1px solid var(--border); background: var(--subtle); color: var(--text); outline: none; }
  input:focus { border-color: var(--coral); }
  .btn { border: 0; border-radius: 10px; padding: 10px 16px; background: var(--coral); color: #fff; font-weight: 700; cursor: pointer; }
  .btn.secondary { background: var(--subtle); border: 1px solid var(--border); color: var(--text); }
  .btn.verify { padding: 6px 12px; border-radius: 999px; font-size: 12px; }
  .btn.verified { background: rgba(220,48,84,.16); color: var(--coral); border: 1px solid var(--coral); }
  .kpis { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 12px; margin-bottom: 20px; }
  .kpi { background: var(--surface); border: 1px solid var(--border); border-radius: 14px; padding: 16px; }
  .kpi .num { font-size: 26px; font-weight: 800; margin-top: 4px; }
  .kpi .lbl { color: var(--muted); font-size: 12px; font-weight: 600; text-transform: uppercase; letter-spacing: .04em; }
  .tabs { display: flex; gap: 8px; margin-bottom: 14px; flex-wrap: wrap; align-items: center; }
  .card { background: var(--surface); border: 1px solid var(--border); border-radius: 16px; overflow: hidden; }
  table { width: 100%; border-collapse: collapse; font-size: 13.5px; }
  th, td { text-align: left; padding: 12px 14px; border-bottom: 1px solid var(--border); }
  th { color: var(--muted); font-size: 11.5px; text-transform: uppercase; letter-spacing: .04em; background: var(--subtle); }
  tr:last-child td { border-bottom: 0; }
  .badge { display: inline-flex; align-items: center; justify-content: center; width: 17px; height: 17px; border-radius: 50%; background: var(--coral); color: #fff; font-size: 10px; font-weight: 900; margin-left: 5px; vertical-align: middle; }
  .muted { color: var(--muted); font-size: 12px; }
  .act-row { padding: 12px 16px; border-bottom: 1px solid var(--border); display: flex; justify-content: space-between; gap: 12px; }
  .act-row:last-child { border-bottom: 0; }
  .pill { font-size: 11px; font-weight: 700; padding: 2px 8px; border-radius: 999px; background: var(--subtle); color: var(--coral); text-transform: uppercase; }
  .err { color: var(--coral); font-size: 13px; margin-top: 10px; }
  .scroll { overflow-x: auto; }
  .hidden { display: none; }
</style>
</head>
<body>
<header>
  <div class="brand"><span class="dot"></span>Zino Admin</div>
  <div style="display:flex;gap:8px;align-items:center;">
    <button class="btn secondary hidden" id="refreshBtn">Refresh</button>
    <button class="btn secondary hidden" id="logoutBtn">Sign out</button>
  </div>
</header>

<section class="login" id="loginView">
  <h2 style="margin:0 0 6px;">Admin Access</h2>
  <p class="muted" style="margin:0 0 16px;">Enter your Zino <code>ADMIN_TOKEN</code> to view user activity and manage verified badges.</p>
  <input type="password" id="tokenInput" placeholder="ADMIN_TOKEN" />
  <div style="margin-top:12px;display:flex;justify-content:flex-end;">
    <button class="btn" id="loginBtn">Open Dashboard</button>
  </div>
  <div class="err" id="loginErr"></div>
</section>

<main class="hidden" id="appView">
  <div class="kpis" id="kpis"></div>
  <div class="tabs">
    <button class="btn" id="tabUsers">Users</button>
    <button class="btn secondary" id="tabActivity">Recent Activity</button>
    <div style="flex:1"></div>
    <input type="search" id="searchInput" placeholder="Search username, name, email…" style="max-width:280px;" />
  </div>
  <div class="card scroll" id="usersCard">
    <table>
      <thead>
        <tr>
          <th>User</th>
          <th>Email</th>
          <th>Activity</th>
          <th>Social</th>
          <th>Joined</th>
          <th>Verified</th>
        </tr>
      </thead>
      <tbody id="usersBody"></tbody>
    </table>
  </div>
  <div class="card hidden" id="activityCard"></div>
</main>

<script>
(() => {
  const key = 'zino_admin_token';
  const $ = id => document.getElementById(id);
  let token = sessionStorage.getItem(key) || '';
  let users = [];

  async function api(path, opts = {}) {
    const res = await fetch(path, {
      ...opts,
      headers: {
        'Content-Type': 'application/json',
        'X-Admin-Token': token,
        ...(opts.headers || {})
      }
    });
    if (!res.ok) throw new Error(res.status === 401 ? 'Invalid admin token' : 'Request failed (' + res.status + ')');
    return res.json();
  }

  function esc(s) {
    return String(s || '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  }

  function fmt(d) {
    if (!d) return '—';
    return new Date(d).toLocaleString();
  }

  async function loadAll() {
    const q = encodeURIComponent($('searchInput').value.trim());
    const [ov, ul, act] = await Promise.all([
      api('/v1/admin/overview'),
      api('/v1/admin/users?q=' + q),
      api('/v1/admin/activity')
    ]);
    users = ul.users || [];
    $('kpis').innerHTML = [
      ['Users', ov.users],
      ['Verified', ov.verified_users],
      ['Posts', ov.posts],
      ['Comments', ov.comments],
      ['Likes', ov.likes],
      ['DMs', ov.messages],
    ].map(([l, n]) => '<div class="kpi"><div class="lbl">' + l + '</div><div class="num">' + n + '</div></div>').join('');

    $('usersBody').innerHTML = users.map(u => {
      const badge = u.is_verified ? '<span class="badge" title="Verified">✓</span>' : '';
      return '<tr>' +
        '<td><strong>' + esc(u.display_name || '@' + u.username) + '</strong>' + badge +
        '<div class="muted">@' + esc(u.username) + (u.birth_date ? ' · DOB ' + esc(u.birth_date) : '') + '</div></td>' +
        '<td>' + esc(u.email) + '</td>' +
        '<td>' + u.post_count + ' posts · ' + u.comment_count + ' comments<div class="muted">' + u.like_count + ' likes · ' + u.messages_sent + ' DMs</div></td>' +
        '<td>' + u.followers + ' followers · ' + u.following + ' following</td>' +
        '<td class="muted">' + fmt(u.created_at) + (u.last_active_at ? '<div>Seen ' + fmt(u.last_active_at) + '</div>' : '') + '</td>' +
        '<td><button class="btn verify ' + (u.is_verified ? 'verified' : '') + '" data-id="' + esc(u.user_id) + '" data-next="' + (!u.is_verified) + '">' + (u.is_verified ? 'Verified ✓' : 'Verify') + '</button></td>' +
        '</tr>';
    }).join('');

    $('usersBody').querySelectorAll('button[data-id]').forEach(btn => {
      btn.onclick = async () => {
        const id = btn.dataset.id;
        const verified = btn.dataset.next === 'true';
        btn.disabled = true;
        try {
          await api('/v1/admin/users/' + encodeURIComponent(id) + '/verify', {
            method: 'POST',
            body: JSON.stringify({ verified })
          });
          await loadAll();
        } catch (e) {
          alert(e.message);
          btn.disabled = false;
        }
      };
    });

    $('activityCard').innerHTML = (act.activity || []).map(a =>
      '<div class="act-row"><div><span class="pill">' + esc(a.kind) + '</span> <strong>@' + esc(a.actor) + '</strong> ' + esc(a.detail) + '</div><div class="muted">' + fmt(a.created_at) + '</div></div>'
    ).join('') || '<div class="act-row muted">No activity yet.</div>';
  }

  async function enter() {
    $('loginErr').textContent = '';
    try {
      await loadAll();
      sessionStorage.setItem(key, token);
      $('loginView').classList.add('hidden');
      $('appView').classList.remove('hidden');
      $('refreshBtn').classList.remove('hidden');
      $('logoutBtn').classList.remove('hidden');
    } catch (e) {
      $('loginErr').textContent = e.message;
    }
  }

  $('loginBtn').onclick = () => { token = $('tokenInput').value.trim(); if (token) enter(); };
  $('tokenInput').addEventListener('keydown', e => { if (e.key === 'Enter') $('loginBtn').click(); });
  $('refreshBtn').onclick = () => loadAll();
  $('logoutBtn').onclick = () => { sessionStorage.removeItem(key); location.reload(); };
  $('searchInput').addEventListener('input', () => { clearTimeout(window._t); window._t = setTimeout(loadAll, 220); });
  $('tabUsers').onclick = () => {
    $('tabUsers').className = 'btn';
    $('tabActivity').className = 'btn secondary';
    $('usersCard').classList.remove('hidden');
    $('activityCard').classList.add('hidden');
  };
  $('tabActivity').onclick = () => {
    $('tabActivity').className = 'btn';
    $('tabUsers').className = 'btn secondary';
    $('activityCard').classList.remove('hidden');
    $('usersCard').classList.add('hidden');
  };
  if (token) enter();
})();
</script>
</body>
</html>
`
