'use strict';
const db = require('../db');
const { ValidationError } = require('./auth');

function slugify(s) {
  return String(s).toLowerCase().normalize('NFKD').replace(/[^\w\s-]/g, '').trim()
    .replace(/[\s_]+/g, '-').replace(/-+/g, '-').slice(0, 48);
}

async function list() {
  return db.query(
    `SELECT c.community_id, c.slug, c.name, c.city, c.visibility, c.description,
            COUNT(DISTINCT cm.user_id) AS members,
            (SELECT COUNT(*) FROM Tournaments t WHERE t.community_id = c.community_id
               AND t.status <> 'cancelled') AS tournaments,
            (SELECT MAX(g.played_at) FROM v_player_games g WHERE g.community_id = c.community_id) AS last_game
       FROM Communities c
       LEFT JOIN CommunityMembers cm ON cm.community_id = c.community_id AND cm.status = 'active'
      GROUP BY c.community_id, c.slug, c.name, c.city, c.visibility, c.description
      ORDER BY members DESC, c.name`,
  );
}

async function bySlug(slug) {
  return db.one(
    `SELECT c.*, u.username AS creator FROM Communities c JOIN Users u ON u.user_id = c.created_by
      WHERE c.slug = ?`,
    [slug],
  );
}

async function membership(communityId, userId) {
  if (!userId) return null;
  return db.one('SELECT member_role, status FROM CommunityMembers WHERE community_id = ? AND user_id = ?',
    [communityId, userId]);
}

async function create(user, { name, city, description, visibility }) {
  name = String(name || '').trim();
  if (name.length < 2) throw new ValidationError('Name the community');
  const slug = slugify(name);
  if (slug.length < 2) throw new ValidationError('Use latin letters or digits in the name');
  return db.tx(async (conn) => {
    try {
      const res = await conn.q(
        `INSERT INTO Communities (slug, name, city, description, visibility, created_by)
         VALUES (?, ?, ?, ?, ?, ?)`,
        [slug, name, city ? String(city).trim() : null, description ? String(description).trim() : null,
          visibility === 'invite_only' ? 'invite_only' : 'public', user.user_id],
      );
      await conn.q(`INSERT INTO CommunityMembers (community_id, user_id, member_role) VALUES (?, ?, 'owner')`,
        [res.insertId, user.user_id]);
      return slug;
    } catch (err) {
      if (err.code === 'ER_DUP_ENTRY') throw new ValidationError('A community with that name already exists');
      throw err;
    }
  });
}

async function join(communityId, user) {
  const c = await db.one('SELECT visibility FROM Communities WHERE community_id = ?', [communityId]);
  if (!c) throw new ValidationError('Community not found');
  const m = await membership(communityId, user.user_id);
  if (m && m.status === 'banned') throw new ValidationError('You are banned from this community');
  if (c.visibility !== 'public' && !(m && m.status === 'active')) {
    throw new ValidationError('This community is invite-only: ask an organizer to add you');
  }
  await db.query(
    `INSERT INTO CommunityMembers (community_id, user_id) VALUES (?, ?)
     ON DUPLICATE KEY UPDATE status = 'active', joined_at = IF(status = 'active', joined_at, UTC_TIMESTAMP())`,
    [communityId, user.user_id],
  );
}

async function leave(communityId, user) {
  const m = await membership(communityId, user.user_id);
  if (m && m.member_role === 'owner') throw new ValidationError('The owner cannot leave the community');
  await db.query(`UPDATE CommunityMembers SET status = 'left' WHERE community_id = ? AND user_id = ? AND status = 'active'`,
    [communityId, user.user_id]);
}

/** Owner/organizer adds a player by username, or changes a member's role. */
async function setMember(communityId, actor, username, role) {
  const me = await membership(communityId, actor.user_id);
  const isAdmin = actor.role === 'admin';
  if (!isAdmin && !(me && me.status === 'active' && ['owner', 'organizer'].includes(me.member_role))) {
    throw new ValidationError('Only owners and organizers manage members');
  }
  if (!['member', 'organizer'].includes(role)) throw new ValidationError('Unknown role');
  if (role === 'organizer' && !isAdmin && me.member_role !== 'owner') {
    throw new ValidationError('Only the owner can appoint organizers');
  }
  const u = await db.one('SELECT user_id FROM Users WHERE username = ? AND is_active', [String(username || '').trim()]);
  if (!u) throw new ValidationError('No player with that username');
  const target = await membership(communityId, u.user_id);
  if (target && target.member_role === 'owner') throw new ValidationError('The owner role cannot be changed here');
  await db.query(
    `INSERT INTO CommunityMembers (community_id, user_id, member_role) VALUES (?, ?, ?)
     ON DUPLICATE KEY UPDATE member_role = VALUES(member_role), status = 'active'`,
    [communityId, u.user_id, role],
  );
}

async function forUser(userId) {
  return db.query(
    `SELECT c.community_id, c.slug, c.name, cm.member_role FROM CommunityMembers cm
       JOIN Communities c ON c.community_id = cm.community_id
      WHERE cm.user_id = ? AND cm.status = 'active' ORDER BY c.name`,
    [userId],
  );
}

async function venues(communityId) {
  return db.query('SELECT venue_id, name, city FROM Venues WHERE community_id = ? OR community_id IS NULL ORDER BY name',
    [communityId]);
}

module.exports = { list, bySlug, membership, create, join, leave, setMember, forUser, venues, slugify };
