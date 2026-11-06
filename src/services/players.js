'use strict';
const db = require('../db');

async function leaderboard({ communityId, city, limit = 100 } = {}) {
  if (communityId) {
    return db.query(
      `SELECT RANK() OVER (ORDER BY s.current_rating DESC) AS rank_no, s.*,
              cl.community_games, cl.member_role, cl.rating_gained_here,
              COALESCE(m.delta30, 0) AS delta30
         FROM v_community_leaderboard cl
         JOIN v_player_stats s ON s.user_id = cl.user_id
         LEFT JOIN (SELECT re.user_id, SUM(re.delta) AS delta30 FROM RatingEvents re
                      LEFT JOIN Matches mm ON mm.match_id = re.match_id
                     WHERE COALESCE(mm.played_at, re.created_at) >= UTC_TIMESTAMP() - INTERVAL 30 DAY
                     GROUP BY re.user_id) m
                ON m.user_id = s.user_id
        WHERE cl.community_id = ?
        ORDER BY s.current_rating DESC, s.username
        LIMIT ?`,
      [communityId, limit],
    );
  }
  const params = [];
  let where = '';
  if (city) { where = 'WHERE l.city = ?'; params.push(city); }
  params.push(limit);
  return db.query(
    `SELECT l.*, COALESCE(m.delta30, 0) AS delta30
       FROM v_leaderboard l
       LEFT JOIN (SELECT re.user_id, SUM(re.delta) AS delta30 FROM RatingEvents re
                    LEFT JOIN Matches mm ON mm.match_id = re.match_id
                   WHERE COALESCE(mm.played_at, re.created_at) >= UTC_TIMESTAMP() - INTERVAL 30 DAY
                   GROUP BY re.user_id) m
              ON m.user_id = l.user_id
       ${where}
      ORDER BY l.rank_no, l.username
      LIMIT ?`,
    params,
  );
}

async function profile(username) {
  const p = await db.one('SELECT * FROM v_player_stats WHERE username = ?', [username]);
  if (!p) return null;
  const rank = await db.one('SELECT rank_no FROM v_leaderboard WHERE user_id = ?', [p.user_id]);
  p.rank_no = rank ? rank.rank_no : null;
  p.history = await db.query(
    `SELECT re.rating_event_id, re.kind, re.rating_before, re.rating_after, re.delta, re.created_at,
            m.played_at
       FROM RatingEvents re LEFT JOIN Matches m ON m.match_id = re.match_id
      WHERE re.user_id = ? ORDER BY re.rating_event_id`,
    [p.user_id],
  );
  p.opponents = await db.query(
    `SELECT u.username, u.current_rating,
            CASE WHEN h.player_a = ? THEN h.a_wins ELSE h.b_wins END AS wins,
            CASE WHEN h.player_a = ? THEN h.b_wins ELSE h.a_wins END AS losses,
            h.draws, h.last_played
       FROM v_head_to_head h
       JOIN Users u ON u.user_id = IF(h.player_a = ?, h.player_b, h.player_a)
      WHERE ? IN (h.player_a, h.player_b)
      ORDER BY (h.a_wins + h.b_wins + h.draws) DESC, u.username`,
    [p.user_id, p.user_id, p.user_id, p.user_id],
  );
  p.tournaments = await db.query(
    `SELECT t.tournament_id, t.name, t.format, t.status, t.starts_at, tp.final_place, tp.seed,
            (SELECT COUNT(*) FROM TournamentParticipants x
              WHERE x.tournament_id = t.tournament_id AND x.status <> 'dropped') AS players
       FROM TournamentParticipants tp JOIN Tournaments t ON t.tournament_id = tp.tournament_id
      WHERE tp.user_id = ? AND tp.status <> 'dropped'
      ORDER BY t.starts_at DESC`,
    [p.user_id],
  );
  p.communities = await db.query(
    `SELECT c.slug, c.name, cm.member_role FROM CommunityMembers cm
       JOIN Communities c ON c.community_id = cm.community_id
      WHERE cm.user_id = ? AND cm.status = 'active' ORDER BY c.name`,
    [p.user_id],
  );
  return p;
}

async function headToHead(a, b) {
  const [ua, ub] = await Promise.all([
    db.one('SELECT user_id, username, current_rating FROM Users WHERE username = ?', [a]),
    db.one('SELECT user_id, username, current_rating FROM Users WHERE username = ?', [b]),
  ]);
  if (!ua || !ub) return null;
  const h = await db.one(
    'SELECT * FROM v_head_to_head WHERE player_a = ? AND player_b = ?',
    [Math.min(ua.user_id, ub.user_id), Math.max(ua.user_id, ub.user_id)],
  );
  const aFirst = ua.user_id < ub.user_id;
  return {
    a: ua,
    b: ub,
    aWins: h ? (aFirst ? h.a_wins : h.b_wins) : 0,
    bWins: h ? (aFirst ? h.b_wins : h.a_wins) : 0,
    draws: h ? h.draws : 0,
  };
}

async function options(excludeId) {
  return db.query(
    'SELECT user_id, username, current_rating FROM Users WHERE is_active AND user_id <> ? ORDER BY username',
    [excludeId || 0],
  );
}

async function ratedGames(userId) {
  const r = await db.one(
    `SELECT COUNT(*) AS n FROM RatingEvents re JOIN Matches m ON m.match_id = re.match_id
      WHERE re.user_id = ? AND re.kind = 'match' AND m.status = 'confirmed'`,
    [userId],
  );
  return r.n;
}

module.exports = { leaderboard, profile, headToHead, options, ratedGames };
