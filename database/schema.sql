-- =====================================================================
--  HeroBring v3 — Clash Royale friend communities: offline tournaments,
--  Elo ratings, collections, decks and match analytics.
--
--  Target : MySQL 8.0.16+ or MariaDB 10.4+ (XAMPP), InnoDB, enforced CHECKs
--  Run    : mysql -u root < database/schema.sql
--           (or open in MySQL Workbench / phpMyAdmin and execute)
--           npm run db:reset  does the same and loads the seed data.
--  Time   : every DATETIME is UTC (the Clash Royale API battleTime is UTC);
--           the backend sets time_zone = '+00:00' on every connection.
--
--  What changed since v2 (see docs/database.md for the full reasoning)
--    * Ratings are real Elo (expected score, K-factor 40 provisional / 20),
--      stored as an append-only ledger in RatingEvents (before, after,
--      expected score, K). Voiding a confirmed match appends reversal events.
--    * Fixed a circular FK: Matches.winner_id -> MatchPlayers made it
--      impossible to insert any win. The winner is now
--      Matches.winner_position (1 or 2, NULL = draw).
--    * Match deck snapshots are optional (0 or 8 cards per player):
--      friends playing offline often do not enter decks.
--    * Tournament series form a linked bracket (next_series_id / next_slot)
--      so single elimination advances winners automatically.
--    * Login sessions, disputes and voiding with audit columns.
--
--  Game rules (project rules)
--    * valid deck = exactly 8 distinct, owned, active cards, max 1 champion
--    * a match is rated once it is confirmed by the opponent, a community
--      organizer, or an admin (API imports are confirmed automatically)
--    * Elo: start 1000, K = 40 for the first 10 rated games, then K = 20,
--      win = 1, draw = 0.5, loss = 0, rating never below 100
-- =====================================================================

DROP DATABASE IF EXISTS herobring;
CREATE DATABASE herobring CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE herobring;

-- =====================================================================
-- 1. REFERENCE DATA
-- =====================================================================

-- The API reports card levels relative to rarity. The game shows common 1,
-- rare 3, epic 6, legendary 9, champion 11.
--   display_level = api_level + display_start_level - 1
CREATE TABLE Rarities (
    rarity               VARCHAR(16)      NOT NULL,
    api_max_level        TINYINT UNSIGNED NOT NULL,
    display_start_level  TINYINT UNSIGNED NOT NULL,
    sort_order           TINYINT UNSIGNED NOT NULL,
    PRIMARY KEY (rarity),
    UNIQUE KEY uq_rarities_order (sort_order),
    CONSTRAINT ck_rarities_levels CHECK (api_max_level >= 1 AND display_start_level >= 1)
) ENGINE=InnoDB;

INSERT INTO Rarities (rarity, api_max_level, display_start_level, sort_order) VALUES
    ('common',    16,  1, 1),
    ('rare',      14,  3, 2),
    ('epic',      11,  6, 3),
    ('legendary',  8,  9, 4),
    ('champion',   6, 11, 5);

-- Battle modes reported by the battlelog (gameMode.id / gameMode.name)
CREATE TABLE GameModes (
    game_mode_id  INT UNSIGNED NOT NULL,
    name          VARCHAR(64)  NOT NULL,
    PRIMARY KEY (game_mode_id),
    UNIQUE KEY uq_game_modes_name (name)
) ENGINE=InnoDB;

-- =====================================================================
-- 2. USERS & SESSIONS
-- =====================================================================
CREATE TABLE Users (
    user_id          INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    username         VARCHAR(32)   NOT NULL,
    email            VARCHAR(255)  NOT NULL,
    password_hash    VARCHAR(255)  NOT NULL,              -- bcrypt, never plain text
    role             ENUM('player','admin') NOT NULL DEFAULT 'player',
    game_tag         VARCHAR(16)   NULL,                  -- '#2PP8QL', upper-case with '#'
    tag_verified_at  DATETIME      NULL,
    city             VARCHAR(64)   NULL,
    -- Maintained aggregate of the RatingEvents ledger:
    --   current_rating = 1000 + SUM(RatingEvents.delta)
    -- Written only by sp_rate_match / sp_void_match; see v_rating_consistency.
    current_rating   SMALLINT UNSIGNED NOT NULL DEFAULT 1000,
    is_active        BOOLEAN       NOT NULL DEFAULT TRUE, -- deactivate instead of delete
    created_at       DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_login_at    DATETIME      NULL,
    PRIMARY KEY (user_id),
    UNIQUE KEY uq_users_username (username),
    UNIQUE KEY uq_users_email    (email),
    UNIQUE KEY uq_users_game_tag (game_tag),
    KEY ix_users_rating (is_active, current_rating),
    CONSTRAINT ck_users_username CHECK (username REGEXP '^[A-Za-z0-9_.-]{3,32}$'),
    CONSTRAINT ck_users_email    CHECK (email LIKE '%_@_%._%'),
    CONSTRAINT ck_users_tag      CHECK (game_tag IS NULL OR game_tag REGEXP '^#[0289PYLQGRJCUV]{3,14}$'),
    CONSTRAINT ck_users_verified CHECK (tag_verified_at IS NULL OR game_tag IS NOT NULL),
    CONSTRAINT ck_users_rating   CHECK (current_rating BETWEEN 100 AND 4000)
) ENGINE=InnoDB;

-- Server-side login sessions. The cookie holds a random token; only its
-- SHA-256 is stored, so a leaked table cannot be replayed.
CREATE TABLE Sessions (
    token_hash   CHAR(64)     NOT NULL,
    user_id      INT UNSIGNED NOT NULL,
    created_at   DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    expires_at   DATETIME     NOT NULL,
    PRIMARY KEY (token_hash),
    KEY ix_sessions_user (user_id),
    KEY ix_sessions_expiry (expires_at),
    CONSTRAINT fk_sessions_user FOREIGN KEY (user_id) REFERENCES Users(user_id) ON DELETE CASCADE
) ENGINE=InnoDB;

-- =====================================================================
-- 3. API SYNC LOG (audit of every Clash Royale API call)
-- =====================================================================
CREATE TABLE ApiSyncRuns (
    sync_id         INT UNSIGNED NOT NULL AUTO_INCREMENT,
    sync_type       ENUM('cards','player','battlelog') NOT NULL,
    target_user_id  INT UNSIGNED NULL,                 -- NULL for 'cards'
    requested_by    INT UNSIGNED NULL,                 -- NULL = scheduled job
    started_at      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    finished_at     DATETIME NULL,
    status          ENUM('running','success','failed') NOT NULL DEFAULT 'running',
    http_status     SMALLINT UNSIGNED NULL,            -- 200, 403 invalidIp, 404, 429, 503 ...
    items_seen      INT UNSIGNED NOT NULL DEFAULT 0,
    items_imported  INT UNSIGNED NOT NULL DEFAULT 0,
    error_message   VARCHAR(500) NULL,
    PRIMARY KEY (sync_id),
    KEY ix_sync_target (target_user_id, started_at),
    KEY ix_sync_status (status, started_at),
    CONSTRAINT fk_sync_target    FOREIGN KEY (target_user_id) REFERENCES Users(user_id),
    CONSTRAINT fk_sync_requester FOREIGN KEY (requested_by)   REFERENCES Users(user_id),
    CONSTRAINT ck_sync_target    CHECK ((sync_type = 'cards') = (target_user_id IS NULL)),
    CONSTRAINT ck_sync_counts    CHECK (items_imported <= items_seen),
    CONSTRAINT ck_sync_finish    CHECK ((status = 'running') = (finished_at IS NULL)),
    CONSTRAINT ck_sync_error     CHECK (status = 'failed' OR error_message IS NULL)
) ENGINE=InnoDB;

-- =====================================================================
-- 4. CARD CATALOG + VERSIONED BALANCE
-- =====================================================================
CREATE TABLE Cards (
    card_id              INT UNSIGNED NOT NULL AUTO_INCREMENT,
    api_card_id          INT UNSIGNED NULL,           -- 26xxxxxx troop, 27xxxxxx building, 28xxxxxx spell
    name                 VARCHAR(64)  NOT NULL,
    rarity               VARCHAR(16)  NOT NULL,
    card_type            ENUM('troop','building','spell') NOT NULL,
    max_evolution_level  TINYINT UNSIGNED NULL,       -- NULL = card has no evolution
    icon_url             VARCHAR(255) NULL,
    status               ENUM('active','archived') NOT NULL DEFAULT 'active',
    PRIMARY KEY (card_id),
    UNIQUE KEY uq_cards_api  (api_card_id),
    UNIQUE KEY uq_cards_name (name),
    KEY ix_cards_rarity (rarity),
    CONSTRAINT fk_cards_rarity FOREIGN KEY (rarity) REFERENCES Rarities(rarity),
    CONSTRAINT ck_cards_type_from_api CHECK (
        api_card_id IS NULL
        OR (card_type = 'troop'    AND api_card_id BETWEEN 26000000 AND 26999999)
        OR (card_type = 'building' AND api_card_id BETWEEN 27000000 AND 27999999)
        OR (card_type = 'spell'    AND api_card_id BETWEEN 28000000 AND 28999999))
) ENGINE=InnoDB;

CREATE TABLE BalancePatches (
    patch_id      INT UNSIGNED NOT NULL AUTO_INCREMENT,
    name          VARCHAR(64)  NOT NULL,
    published_at  DATETIME     NOT NULL,
    published_by  INT UNSIGNED NOT NULL,
    notes         TEXT         NULL,
    PRIMARY KEY (patch_id),
    UNIQUE KEY uq_patches_name (name),
    KEY ix_patches_published (published_at),
    CONSTRAINT fk_patches_admin FOREIGN KEY (published_by) REFERENCES Users(user_id)
) ENGINE=InnoDB;

-- Immutable: a balance change is a new row (see triggers)
CREATE TABLE CardVersions (
    card_version_id  INT UNSIGNED NOT NULL AUTO_INCREMENT,
    card_id          INT UNSIGNED NOT NULL,
    patch_id         INT UNSIGNED NOT NULL,
    version_no       SMALLINT UNSIGNED NOT NULL,
    resource_cost    TINYINT UNSIGNED NULL,           -- elixir; NULL = variable (Mirror)
    base_hp          INT UNSIGNED NULL,               -- not in the API: entered by admin
    base_damage      INT UNSIGNED NULL,
    PRIMARY KEY (card_version_id),
    UNIQUE KEY uq_cv_card_version (card_id, version_no),
    UNIQUE KEY uq_cv_card_patch   (card_id, patch_id),
    KEY ix_cv_patch (patch_id),
    CONSTRAINT fk_cv_card  FOREIGN KEY (card_id)  REFERENCES Cards(card_id),
    CONSTRAINT fk_cv_patch FOREIGN KEY (patch_id) REFERENCES BalancePatches(patch_id),
    CONSTRAINT ck_cv_cost    CHECK (resource_cost IS NULL OR resource_cost BETWEEN 1 AND 10),
    CONSTRAINT ck_cv_version CHECK (version_no >= 1)
) ENGINE=InnoDB;
-- (v2 had CardVersions.published_at: it duplicated BalancePatches.published_at
--  through patch_id — a transitive dependency — so it was removed.)

-- =====================================================================
-- 5. COLLECTIONS & DECKS
-- =====================================================================
CREATE TABLE PlayerCards (
    user_id          INT UNSIGNED NOT NULL,
    card_id          INT UNSIGNED NOT NULL,
    level            TINYINT UNSIGNED NOT NULL DEFAULT 1,  -- display level
    evolution_level  TINYINT UNSIGNED NOT NULL DEFAULT 0,
    acquired_at      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_sync_id     INT UNSIGNED NULL,                    -- NULL = entered manually
    PRIMARY KEY (user_id, card_id),
    KEY ix_pc_card (card_id),
    KEY ix_pc_sync (last_sync_id),
    CONSTRAINT fk_pc_user FOREIGN KEY (user_id)      REFERENCES Users(user_id),
    CONSTRAINT fk_pc_card FOREIGN KEY (card_id)      REFERENCES Cards(card_id),
    CONSTRAINT fk_pc_sync FOREIGN KEY (last_sync_id) REFERENCES ApiSyncRuns(sync_id),
    CONSTRAINT ck_pc_level CHECK (level BETWEEN 1 AND 16)
) ENGINE=InnoDB;

CREATE TABLE Decks (
    deck_id     INT UNSIGNED NOT NULL AUTO_INCREMENT,
    user_id     INT UNSIGNED NOT NULL,
    name        VARCHAR(64)  NOT NULL,
    status      ENUM('draft','valid') NOT NULL DEFAULT 'draft',
    created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (deck_id),
    UNIQUE KEY uq_decks_user_name (user_id, name),
    CONSTRAINT fk_decks_user FOREIGN KEY (user_id) REFERENCES Users(user_id)
) ENGINE=InnoDB;

CREATE TABLE DeckCards (
    deck_id  INT UNSIGNED NOT NULL,
    card_id  INT UNSIGNED NOT NULL,
    slot     TINYINT UNSIGNED NOT NULL,
    PRIMARY KEY (deck_id, card_id),               -- one copy of a card per deck
    UNIQUE KEY uq_dc_slot (deck_id, slot),        -- with the CHECK below: max 8 cards
    KEY ix_dc_card (card_id),
    CONSTRAINT fk_dc_deck FOREIGN KEY (deck_id) REFERENCES Decks(deck_id) ON DELETE CASCADE,
    CONSTRAINT fk_dc_card FOREIGN KEY (card_id) REFERENCES Cards(card_id),
    CONSTRAINT ck_dc_slot CHECK (slot BETWEEN 1 AND 8)
) ENGINE=InnoDB;

-- =====================================================================
-- 6. COMMUNITIES (friend groups) & OFFLINE VENUES
-- =====================================================================
CREATE TABLE Communities (
    community_id  INT UNSIGNED NOT NULL AUTO_INCREMENT,
    slug          VARCHAR(48)  NOT NULL,              -- used in URLs
    name          VARCHAR(64)  NOT NULL,
    city          VARCHAR(64)  NULL,
    description   TEXT         NULL,
    visibility    ENUM('public','invite_only') NOT NULL DEFAULT 'public',
    created_by    INT UNSIGNED NOT NULL,
    created_at    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (community_id),
    UNIQUE KEY uq_comm_slug (slug),
    UNIQUE KEY uq_comm_name (name),
    CONSTRAINT fk_comm_creator FOREIGN KEY (created_by) REFERENCES Users(user_id),
    CONSTRAINT ck_comm_slug CHECK (slug REGEXP '^[a-z0-9-]{2,48}$')
) ENGINE=InnoDB;

CREATE TABLE CommunityMembers (
    community_id  INT UNSIGNED NOT NULL,
    user_id       INT UNSIGNED NOT NULL,
    member_role   ENUM('owner','organizer','member') NOT NULL DEFAULT 'member',
    status        ENUM('active','left','banned')     NOT NULL DEFAULT 'active',
    joined_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (community_id, user_id),
    KEY ix_cm_user (user_id),
    CONSTRAINT fk_cm_comm FOREIGN KEY (community_id) REFERENCES Communities(community_id),
    CONSTRAINT fk_cm_user FOREIGN KEY (user_id)      REFERENCES Users(user_id)
) ENGINE=InnoDB;

CREATE TABLE Venues (
    venue_id      INT UNSIGNED NOT NULL AUTO_INCREMENT,
    community_id  INT UNSIGNED NULL,               -- NULL = shared/public place
    name          VARCHAR(96)  NOT NULL,
    address       VARCHAR(255) NULL,
    city          VARCHAR(64)  NOT NULL,
    PRIMARY KEY (venue_id),
    UNIQUE KEY uq_venues_name_city (name, city),
    KEY ix_venues_comm (community_id),
    CONSTRAINT fk_venues_comm FOREIGN KEY (community_id) REFERENCES Communities(community_id)
) ENGINE=InnoDB;

-- =====================================================================
-- 7. TOURNAMENTS
-- =====================================================================
CREATE TABLE Tournaments (
    tournament_id          INT UNSIGNED NOT NULL AUTO_INCREMENT,
    community_id           INT UNSIGNED NOT NULL,
    created_by             INT UNSIGNED NOT NULL,
    venue_id               INT UNSIGNED NULL,
    patch_id               INT UNSIGNED NULL,              -- balance patch in force
    name                   VARCHAR(96)  NOT NULL,
    description            TEXT         NULL,
    format                 ENUM('single_elimination','round_robin','swiss') NOT NULL,
    best_of                TINYINT UNSIGNED NOT NULL DEFAULT 3,
    max_players            SMALLINT UNSIGNED NOT NULL,
    swiss_rounds           TINYINT UNSIGNED NULL,          -- only for swiss
    level_cap              TINYINT UNSIGNED NULL,          -- NULL = no cap
    deck_lock              BOOLEAN NOT NULL DEFAULT FALSE, -- must play the registered deck
    status                 ENUM('registration','in_progress','completed','cancelled')
                           NOT NULL DEFAULT 'registration',
    registration_deadline  DATETIME NOT NULL,
    starts_at              DATETIME NOT NULL,
    started_at             DATETIME NULL,                  -- when the bracket was generated
    ended_at               DATETIME NULL,
    created_at             DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tournament_id),
    UNIQUE KEY uq_tourn_name (community_id, name),
    KEY ix_tourn_status_starts (status, starts_at),
    CONSTRAINT fk_tourn_comm    FOREIGN KEY (community_id) REFERENCES Communities(community_id),
    CONSTRAINT fk_tourn_creator FOREIGN KEY (created_by)   REFERENCES Users(user_id),
    CONSTRAINT fk_tourn_venue   FOREIGN KEY (venue_id)     REFERENCES Venues(venue_id),
    CONSTRAINT fk_tourn_patch   FOREIGN KEY (patch_id)     REFERENCES BalancePatches(patch_id),
    CONSTRAINT ck_tourn_bestof  CHECK (best_of IN (1,3,5)),
    CONSTRAINT ck_tourn_size    CHECK (max_players BETWEEN 2 AND 128),
    CONSTRAINT ck_tourn_swiss   CHECK ((format = 'swiss') = (swiss_rounds IS NOT NULL)),
    CONSTRAINT ck_tourn_rounds  CHECK (swiss_rounds IS NULL OR swiss_rounds BETWEEN 1 AND 12),
    CONSTRAINT ck_tourn_cap     CHECK (level_cap IS NULL OR level_cap BETWEEN 1 AND 16),
    CONSTRAINT ck_tourn_dates   CHECK (registration_deadline <= starts_at
                                       AND (ended_at IS NULL OR ended_at >= started_at)),
    CONSTRAINT ck_tourn_started CHECK (status = 'registration' OR status = 'cancelled'
                                       OR started_at IS NOT NULL),
    CONSTRAINT ck_tourn_ended   CHECK ((status = 'completed') = (ended_at IS NOT NULL))
) ENGINE=InnoDB;

CREATE TABLE TournamentParticipants (
    tournament_id  INT UNSIGNED NOT NULL,
    user_id        INT UNSIGNED NOT NULL,
    seed           SMALLINT UNSIGNED NULL,              -- assigned at start, by Elo
    seed_rating    SMALLINT UNSIGNED NULL,              -- rating at the moment of seeding
    status         ENUM('registered','dropped','disqualified') NOT NULL DEFAULT 'registered',
    final_place    SMALLINT UNSIGNED NULL,
    registered_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tournament_id, user_id),
    UNIQUE KEY uq_tp_seed (tournament_id, seed),
    KEY ix_tp_user (user_id),
    CONSTRAINT fk_tp_tourn FOREIGN KEY (tournament_id) REFERENCES Tournaments(tournament_id),
    CONSTRAINT fk_tp_user  FOREIGN KEY (user_id)       REFERENCES Users(user_id),
    CONSTRAINT ck_tp_seed  CHECK (seed IS NULL OR seed >= 1),
    CONSTRAINT ck_tp_seedr CHECK ((seed IS NULL) = (seed_rating IS NULL)),
    CONSTRAINT ck_tp_place CHECK (final_place IS NULL OR final_place >= 1)
) ENGINE=InnoDB;

-- Deck-lock snapshot: the 8 cards a participant registered with
CREATE TABLE TournamentDeckCards (
    tournament_id  INT UNSIGNED NOT NULL,
    user_id        INT UNSIGNED NOT NULL,
    slot           TINYINT UNSIGNED NOT NULL,
    card_id        INT UNSIGNED NOT NULL,
    PRIMARY KEY (tournament_id, user_id, slot),
    UNIQUE KEY uq_tdc_card (tournament_id, user_id, card_id),
    KEY ix_tdc_card (card_id),
    CONSTRAINT fk_tdc_part FOREIGN KEY (tournament_id, user_id)
        REFERENCES TournamentParticipants(tournament_id, user_id) ON DELETE CASCADE,
    CONSTRAINT fk_tdc_card FOREIGN KEY (card_id) REFERENCES Cards(card_id),
    CONSTRAINT ck_tdc_slot CHECK (slot BETWEEN 1 AND 8)
) ENGINE=InnoDB;

CREATE TABLE TournamentRounds (
    tournament_id  INT UNSIGNED NOT NULL,
    round_number   TINYINT UNSIGNED NOT NULL,
    status         ENUM('pending','in_progress','completed') NOT NULL DEFAULT 'pending',
    started_at     DATETIME NULL,
    completed_at   DATETIME NULL,
    PRIMARY KEY (tournament_id, round_number),
    CONSTRAINT fk_tr_tourn FOREIGN KEY (tournament_id) REFERENCES Tournaments(tournament_id),
    CONSTRAINT ck_tr_round CHECK (round_number >= 1),
    CONSTRAINT ck_tr_done  CHECK ((status = 'completed') = (completed_at IS NOT NULL))
) ENGINE=InnoDB;

-- One pairing in a round = a best-of-N series of games (Matches).
-- Single elimination: every series points to the series its winner moves to
-- (next_series_id, next_slot), so the whole bracket exists from round 1.
-- The score (games won) is not stored: it is counted from confirmed Matches
-- (v_series_score), so it can never disagree with the games.
CREATE TABLE TournamentSeries (
    series_id       INT UNSIGNED NOT NULL AUTO_INCREMENT,
    tournament_id   INT UNSIGNED NOT NULL,
    round_number    TINYINT UNSIGNED NOT NULL,
    bracket_pos     SMALLINT UNSIGNED NOT NULL,     -- 1..n inside the round, top to bottom
    player1_id      INT UNSIGNED NULL,              -- NULL = not decided yet
    player2_id      INT UNSIGNED NULL,              -- NULL = not decided yet, or bye
    winner_id       INT UNSIGNED NULL,
    status          ENUM('pending','ready','completed') NOT NULL DEFAULT 'pending',
    next_series_id  INT UNSIGNED NULL,
    next_slot       TINYINT UNSIGNED NULL,          -- 1 = player1, 2 = player2 of next series
    completed_at    DATETIME NULL,
    PRIMARY KEY (series_id),
    UNIQUE KEY uq_ts_pos (tournament_id, round_number, bracket_pos),
    UNIQUE KEY uq_ts_next (next_series_id, next_slot),
    KEY ix_ts_p1 (tournament_id, player1_id),
    KEY ix_ts_p2 (tournament_id, player2_id),
    KEY ix_ts_w  (tournament_id, winner_id),
    CONSTRAINT fk_ts_round FOREIGN KEY (tournament_id, round_number)
        REFERENCES TournamentRounds(tournament_id, round_number),
    -- players and winner must be registered in THIS tournament
    CONSTRAINT fk_ts_p1 FOREIGN KEY (tournament_id, player1_id)
        REFERENCES TournamentParticipants(tournament_id, user_id),
    CONSTRAINT fk_ts_p2 FOREIGN KEY (tournament_id, player2_id)
        REFERENCES TournamentParticipants(tournament_id, user_id),
    CONSTRAINT fk_ts_w  FOREIGN KEY (tournament_id, winner_id)
        REFERENCES TournamentParticipants(tournament_id, user_id),
    CONSTRAINT fk_ts_next FOREIGN KEY (next_series_id) REFERENCES TournamentSeries(series_id),
    CONSTRAINT ck_ts_distinct CHECK (player1_id IS NULL OR player2_id IS NULL OR player1_id <> player2_id),
    CONSTRAINT ck_ts_winner   CHECK (winner_id IS NULL OR winner_id = player1_id OR winner_id = player2_id),
    CONSTRAINT ck_ts_done     CHECK ((status = 'completed') = (winner_id IS NOT NULL)
                                     AND (status = 'completed') = (completed_at IS NOT NULL)),
    CONSTRAINT ck_ts_ready    CHECK (status <> 'ready' OR (player1_id IS NOT NULL AND player2_id IS NOT NULL)),
    CONSTRAINT ck_ts_next     CHECK ((next_series_id IS NULL) = (next_slot IS NULL)
                                     AND (next_slot IS NULL OR next_slot IN (1,2)))
) ENGINE=InnoDB;

-- =====================================================================
-- 8. MATCHES (single games: casual, or one game of a tournament series)
-- =====================================================================
CREATE TABLE Matches (
    match_id             INT UNSIGNED NOT NULL AUTO_INCREMENT,
    submission_key       CHAR(36)     NOT NULL,       -- client UUID: a retried POST is not a duplicate
    source               ENUM('manual','api') NOT NULL DEFAULT 'manual',
    sync_id              INT UNSIGNED NULL,           -- import run that created it
    external_battle_key  CHAR(64)     NULL,           -- SHA-256(battleTime|tagA|tagB), tags sorted
    community_id         INT UNSIGNED NULL,           -- casual games only; tournament games
                                                      -- reach the community via the series
    venue_id             INT UNSIGNED NULL,
    game_mode_id         INT UNSIGNED NULL,
    series_id            INT UNSIGNED NULL,           -- NOT NULL = tournament game
    game_no              TINYINT UNSIGNED NULL,       -- 1, 2, ... within the series (voided games keep theirs)
    played_at            DATETIME NOT NULL,           -- battleTime (UTC)
    recorded_at          DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    winner_position      TINYINT UNSIGNED NULL,       -- 1 or 2 (MatchPlayers.position); NULL = draw
    status               ENUM('pending','confirmed','disputed','voided') NOT NULL DEFAULT 'pending',
    reported_by          INT UNSIGNED NULL,           -- NULL when imported by the system
    confirmed_by         INT UNSIGNED NULL,           -- opponent / organizer / admin; NULL = API
    confirmed_at         DATETIME NULL,
    disputed_by          INT UNSIGNED NULL,
    dispute_reason       VARCHAR(255) NULL,
    voided_by            INT UNSIGNED NULL,
    voided_at            DATETIME NULL,
    void_reason          VARCHAR(255) NULL,
    PRIMARY KEY (match_id),
    UNIQUE KEY uq_matches_submission  (submission_key),
    UNIQUE KEY uq_matches_external    (external_battle_key),   -- same battle imported twice -> rejected
    UNIQUE KEY uq_matches_series_game (series_id, game_no),
    KEY ix_matches_status_played (status, played_at),
    KEY ix_matches_comm   (community_id, played_at),
    KEY ix_matches_sync   (sync_id),
    CONSTRAINT fk_m_sync     FOREIGN KEY (sync_id)      REFERENCES ApiSyncRuns(sync_id),
    CONSTRAINT fk_m_comm     FOREIGN KEY (community_id) REFERENCES Communities(community_id),
    CONSTRAINT fk_m_venue    FOREIGN KEY (venue_id)     REFERENCES Venues(venue_id),
    CONSTRAINT fk_m_mode     FOREIGN KEY (game_mode_id) REFERENCES GameModes(game_mode_id),
    CONSTRAINT fk_m_series   FOREIGN KEY (series_id)    REFERENCES TournamentSeries(series_id),
    CONSTRAINT fk_m_reporter FOREIGN KEY (reported_by)  REFERENCES Users(user_id),
    CONSTRAINT fk_m_confirm  FOREIGN KEY (confirmed_by) REFERENCES Users(user_id),
    CONSTRAINT fk_m_dispute  FOREIGN KEY (disputed_by)  REFERENCES Users(user_id),
    CONSTRAINT fk_m_void     FOREIGN KEY (voided_by)    REFERENCES Users(user_id),
    CONSTRAINT ck_m_source   CHECK ((source = 'api') = (sync_id IS NOT NULL AND external_battle_key IS NOT NULL)),
    CONSTRAINT ck_m_reporter CHECK (source = 'api' OR reported_by IS NOT NULL),
    CONSTRAINT ck_m_series   CHECK ((series_id IS NULL) = (game_no IS NULL)),
    CONSTRAINT ck_m_comm     CHECK (series_id IS NULL OR community_id IS NULL),
    CONSTRAINT ck_m_game_no  CHECK (game_no IS NULL OR game_no BETWEEN 1 AND 20),
    CONSTRAINT ck_m_winner   CHECK (winner_position IS NULL OR winner_position IN (1,2)),
    CONSTRAINT ck_m_confirm  CHECK ((confirmed_at IS NULL) = (status IN ('pending','disputed'))
                                    OR status = 'voided'),
    CONSTRAINT ck_m_dispute  CHECK ((disputed_by IS NULL) = (dispute_reason IS NULL)
                                    AND (status <> 'disputed' OR disputed_by IS NOT NULL)),
    CONSTRAINT ck_m_void     CHECK ((status = 'voided') = (voided_at IS NOT NULL)
                                    AND (voided_at IS NULL) = (void_reason IS NULL)),
    CONSTRAINT ck_m_times    CHECK (recorded_at >= played_at)
) ENGINE=InnoDB;

-- position 1 / 2 = the two sides. Matches.winner_position points here.
CREATE TABLE MatchPlayers (
    match_id  INT UNSIGNED NOT NULL,
    position  TINYINT UNSIGNED NOT NULL,
    user_id   INT UNSIGNED NOT NULL,
    crowns    TINYINT UNSIGNED NOT NULL DEFAULT 0,
    PRIMARY KEY (match_id, position),
    UNIQUE KEY uq_mp_user (match_id, user_id),
    KEY ix_mp_user (user_id, match_id),
    CONSTRAINT fk_mp_match FOREIGN KEY (match_id) REFERENCES Matches(match_id),
    CONSTRAINT fk_mp_user  FOREIGN KEY (user_id)  REFERENCES Users(user_id),
    CONSTRAINT ck_mp_pos    CHECK (position IN (1,2)),
    CONSTRAINT ck_mp_crowns CHECK (crowns <= 3)
) ENGINE=InnoDB;

-- Optional frozen snapshot of what each player played (immutable).
-- Either 0 or 8 rows per player — checked when the match is rated.
CREATE TABLE MatchCards (
    match_id         INT UNSIGNED NOT NULL,
    user_id          INT UNSIGNED NOT NULL,
    slot             TINYINT UNSIGNED NOT NULL,
    card_version_id  INT UNSIGNED NOT NULL,
    level_at_match   TINYINT UNSIGNED NOT NULL,      -- display level after level_cap
    evolution_level  TINYINT UNSIGNED NOT NULL DEFAULT 0,
    PRIMARY KEY (match_id, user_id, slot),
    UNIQUE KEY uq_mc_version (match_id, user_id, card_version_id),
    KEY ix_mc_version (card_version_id),
    CONSTRAINT fk_mc_player  FOREIGN KEY (match_id, user_id) REFERENCES MatchPlayers(match_id, user_id),
    CONSTRAINT fk_mc_version FOREIGN KEY (card_version_id)   REFERENCES CardVersions(card_version_id),
    CONSTRAINT ck_mc_slot  CHECK (slot BETWEEN 1 AND 8),
    CONSTRAINT ck_mc_level CHECK (level_at_match BETWEEN 1 AND 16)
) ENGINE=InnoDB;

-- =====================================================================
-- 9. ELO RATING LEDGER (append-only)
--   kind = 'match'      : rating change from a confirmed match
--   kind = 'reversal'   : undo of a 'match' event when the match is voided
--   kind = 'adjustment' : manual correction by an admin, with a note
-- Every event stores rating_before / rating_after, so the history chart is
-- a plain SELECT and the chain can be audited (v_rating_chain_breaks).
-- =====================================================================
CREATE TABLE RatingEvents (
    rating_event_id    INT UNSIGNED NOT NULL AUTO_INCREMENT,
    user_id            INT UNSIGNED NOT NULL,
    kind               ENUM('match','reversal','adjustment') NOT NULL,
    match_id           INT UNSIGNED NULL,
    opponent_rating    SMALLINT UNSIGNED NULL,       -- opponent's rating before the match
    score              DECIMAL(2,1) NULL,            -- 1 win, 0.5 draw, 0 loss
    expected_score     DECIMAL(5,4) NULL,            -- 1 / (1 + 10^((Rb - Ra) / 400))
    k_factor           TINYINT UNSIGNED NULL,
    rating_before      SMALLINT UNSIGNED NOT NULL,
    rating_after       SMALLINT UNSIGNED NOT NULL,
    delta              SMALLINT AS (CAST(rating_after AS SIGNED) - CAST(rating_before AS SIGNED)) STORED,
    reverses_event_id  INT UNSIGNED NULL,
    created_by         INT UNSIGNED NULL,            -- admin for adjustments
    note               VARCHAR(255) NULL,
    created_at         DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (rating_event_id),
    UNIQUE KEY uq_re_match_user_kind (match_id, user_id, kind),
    UNIQUE KEY uq_re_reverses (reverses_event_id),
    KEY ix_re_user (user_id, rating_event_id),
    CONSTRAINT fk_re_player   FOREIGN KEY (match_id, user_id) REFERENCES MatchPlayers(match_id, user_id),
    CONSTRAINT fk_re_user     FOREIGN KEY (user_id)           REFERENCES Users(user_id),
    CONSTRAINT fk_re_reverses FOREIGN KEY (reverses_event_id) REFERENCES RatingEvents(rating_event_id),
    CONSTRAINT fk_re_creator  FOREIGN KEY (created_by)        REFERENCES Users(user_id),
    CONSTRAINT ck_re_match    CHECK (kind <> 'match' OR (match_id IS NOT NULL AND score IN (0, 0.5, 1)
                                     AND expected_score BETWEEN 0 AND 1 AND k_factor IS NOT NULL
                                     AND opponent_rating IS NOT NULL)),
    CONSTRAINT ck_re_reversal CHECK ((kind = 'reversal') = (reverses_event_id IS NOT NULL)
                                     AND (kind <> 'reversal' OR match_id IS NOT NULL)),
    CONSTRAINT ck_re_adjust   CHECK (kind <> 'adjustment' OR (created_by IS NOT NULL AND note IS NOT NULL
                                     AND match_id IS NULL)),
    CONSTRAINT ck_re_range    CHECK (rating_before BETWEEN 100 AND 4000 AND rating_after BETWEEN 100 AND 4000)
) ENGINE=InnoDB;

-- =====================================================================
-- 10. TRIGGERS — rules that span rows or protect history
-- =====================================================================
DELIMITER $$

-- 10.1 Published card versions are immutable
CREATE TRIGGER trg_cv_no_update BEFORE UPDATE ON CardVersions FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'CardVersions are immutable: publish a new version instead';
END$$

CREATE TRIGGER trg_cv_no_delete BEFORE DELETE ON CardVersions FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'CardVersions cannot be deleted';
END$$

-- 10.2 Match snapshots: only while the match is pending, never changed later
CREATE TRIGGER trg_mc_insert BEFORE INSERT ON MatchCards FOR EACH ROW
BEGIN
    IF (SELECT status FROM Matches WHERE match_id = NEW.match_id) <> 'pending' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Deck snapshots can only be added to pending matches';
    END IF;
END$$

CREATE TRIGGER trg_mc_no_update BEFORE UPDATE ON MatchCards FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Match snapshots are immutable';
END$$

CREATE TRIGGER trg_mc_no_delete BEFORE DELETE ON MatchCards FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Match snapshots cannot be deleted; void the match instead';
END$$

-- 10.3 Match players: fixed once the match leaves 'pending'; a tournament
--      game may only be played by the two players of its series.
CREATE TRIGGER trg_mp_insert BEFORE INSERT ON MatchPlayers FOR EACH ROW
BEGIN
    DECLARE v_status VARCHAR(16);
    DECLARE v_series INT UNSIGNED;
    SELECT status, series_id INTO v_status, v_series FROM Matches WHERE match_id = NEW.match_id;
    IF v_status <> 'pending' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Players can only be added to pending matches';
    END IF;
    IF v_series IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM TournamentSeries ts
            WHERE ts.series_id = v_series AND NEW.user_id IN (ts.player1_id, ts.player2_id)) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Player is not part of this tournament series';
    END IF;
END$$

CREATE TRIGGER trg_mp_no_update BEFORE UPDATE ON MatchPlayers FOR EACH ROW
BEGIN
    IF (SELECT status FROM Matches WHERE match_id = OLD.match_id) <> 'pending' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Match players are fixed after confirmation';
    END IF;
END$$

CREATE TRIGGER trg_mp_no_delete BEFORE DELETE ON MatchPlayers FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Match players cannot be deleted; void the match instead';
END$$

-- 10.4 Matches: a tournament game number must fit the series best_of;
--      the result cannot change after confirmation; nothing is deleted.
CREATE TRIGGER trg_m_insert BEFORE INSERT ON Matches FOR EACH ROW
BEGIN
    IF NEW.series_id IS NOT NULL THEN
        -- voided games keep their game_no, so count only the games that stand
        IF (SELECT COUNT(*) FROM Matches WHERE series_id = NEW.series_id AND status <> 'voided')
           >= (SELECT t.best_of FROM TournamentSeries ts
               JOIN Tournaments t ON t.tournament_id = ts.tournament_id
               WHERE ts.series_id = NEW.series_id) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'All games of this series have been played';
        END IF;
        IF EXISTS (SELECT 1 FROM Matches WHERE series_id = NEW.series_id AND status IN ('pending','disputed')) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Confirm the previous game of this series first';
        END IF;
        IF (SELECT status FROM TournamentSeries WHERE series_id = NEW.series_id) <> 'ready' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This series is not open for games';
        END IF;
    END IF;
    IF NEW.status <> 'pending' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Insert matches as pending, then confirm with sp_confirm_match';
    END IF;
END$$

CREATE TRIGGER trg_m_update BEFORE UPDATE ON Matches FOR EACH ROW
BEGIN
    IF OLD.status IN ('confirmed','voided')
       AND (NOT (NEW.winner_position <=> OLD.winner_position)
            OR NOT (NEW.series_id <=> OLD.series_id)
            OR NEW.played_at <> OLD.played_at) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The result of a confirmed match cannot be edited; void it instead';
    END IF;
    IF OLD.status = 'voided' AND NEW.status <> 'voided' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A voided match is final';
    END IF;
    IF OLD.status = 'confirmed' AND NEW.status NOT IN ('confirmed','voided') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A confirmed match can only be voided';
    END IF;
END$$

CREATE TRIGGER trg_m_no_delete BEFORE DELETE ON Matches FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Matches are never deleted; void them instead';
END$$

-- 10.5 Card levels never go down
CREATE TRIGGER trg_pc_level BEFORE UPDATE ON PlayerCards FOR EACH ROW
BEGIN
    IF NEW.level < OLD.level OR NEW.evolution_level < OLD.evolution_level THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Card level cannot decrease';
    END IF;
END$$

-- 10.6 Decks: status 'valid' only if the deck passes all rules
CREATE TRIGGER trg_decks_insert BEFORE INSERT ON Decks FOR EACH ROW
BEGIN
    IF NEW.status = 'valid' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Create the deck as draft, add 8 cards, then mark it valid';
    END IF;
END$$

CREATE TRIGGER trg_decks_validate BEFORE UPDATE ON Decks FOR EACH ROW
BEGIN
    IF NEW.user_id <> OLD.user_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Deck owner cannot be changed';
    END IF;

    IF NEW.status = 'valid' THEN
        IF (SELECT COUNT(*) FROM DeckCards WHERE deck_id = NEW.deck_id) <> 8 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A valid deck needs exactly 8 cards';
        END IF;

        IF EXISTS (SELECT 1
                   FROM DeckCards dc
                   LEFT JOIN PlayerCards pc ON pc.user_id = NEW.user_id AND pc.card_id = dc.card_id
                   WHERE dc.deck_id = NEW.deck_id AND pc.card_id IS NULL) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Deck contains cards the player does not own';
        END IF;

        IF EXISTS (SELECT 1
                   FROM DeckCards dc JOIN Cards c ON c.card_id = dc.card_id
                   WHERE dc.deck_id = NEW.deck_id AND c.status = 'archived') THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Deck contains archived cards';
        END IF;

        IF (SELECT COUNT(*)
            FROM DeckCards dc JOIN Cards c ON c.card_id = dc.card_id
            WHERE dc.deck_id = NEW.deck_id AND c.rarity = 'champion') > 1 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A deck may contain at most one champion';
        END IF;
    END IF;
END$$

-- 10.7 DeckCards: a valid deck is locked (set it back to draft to edit);
--      at most one champion even in drafts.
CREATE TRIGGER trg_dc_insert BEFORE INSERT ON DeckCards FOR EACH ROW
BEGIN
    IF (SELECT status FROM Decks WHERE deck_id = NEW.deck_id) = 'valid' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Set the deck to draft before editing it';
    END IF;
    IF (SELECT rarity FROM Cards WHERE card_id = NEW.card_id) = 'champion'
       AND EXISTS (SELECT 1 FROM DeckCards dc JOIN Cards c ON c.card_id = dc.card_id
                   WHERE dc.deck_id = NEW.deck_id AND c.rarity = 'champion') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A deck may contain at most one champion';
    END IF;
END$$

CREATE TRIGGER trg_dc_update BEFORE UPDATE ON DeckCards FOR EACH ROW
BEGIN
    IF (SELECT status FROM Decks WHERE deck_id = OLD.deck_id) = 'valid'
       OR (SELECT status FROM Decks WHERE deck_id = NEW.deck_id) = 'valid' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Set the deck to draft before editing it';
    END IF;
    IF NEW.card_id <> OLD.card_id
       AND (SELECT rarity FROM Cards WHERE card_id = NEW.card_id) = 'champion'
       AND EXISTS (SELECT 1 FROM DeckCards dc JOIN Cards c ON c.card_id = dc.card_id
                   WHERE dc.deck_id = NEW.deck_id AND c.rarity = 'champion'
                     AND dc.card_id <> OLD.card_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A deck may contain at most one champion';
    END IF;
END$$

CREATE TRIGGER trg_dc_delete BEFORE DELETE ON DeckCards FOR EACH ROW
BEGIN
    IF (SELECT status FROM Decks WHERE deck_id = OLD.deck_id) = 'valid' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Set the deck to draft before editing it';
    END IF;
END$$

-- 10.8 A player appears at most once per tournament round
CREATE TRIGGER trg_ts_insert BEFORE INSERT ON TournamentSeries FOR EACH ROW
BEGIN
    IF EXISTS (SELECT 1 FROM TournamentSeries ts
               WHERE ts.tournament_id = NEW.tournament_id AND ts.round_number = NEW.round_number
                 AND ((NEW.player1_id IS NOT NULL AND NEW.player1_id IN (ts.player1_id, ts.player2_id))
                   OR (NEW.player2_id IS NOT NULL AND NEW.player2_id IN (ts.player1_id, ts.player2_id)))) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Player already paired in this round';
    END IF;
END$$

CREATE TRIGGER trg_ts_update BEFORE UPDATE ON TournamentSeries FOR EACH ROW
BEGIN
    IF EXISTS (SELECT 1 FROM TournamentSeries ts
               WHERE ts.tournament_id = NEW.tournament_id AND ts.round_number = NEW.round_number
                 AND ts.series_id <> NEW.series_id
                 AND ((NEW.player1_id IS NOT NULL AND NEW.player1_id IN (ts.player1_id, ts.player2_id))
                   OR (NEW.player2_id IS NOT NULL AND NEW.player2_id IN (ts.player1_id, ts.player2_id)))) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Player already paired in this round';
    END IF;
    IF OLD.status = 'completed' AND NOT (NEW.winner_id <=> OLD.winner_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The winner of a completed series cannot change';
    END IF;
END$$

-- 10.9 The rating ledger is append-only
CREATE TRIGGER trg_re_no_update BEFORE UPDATE ON RatingEvents FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Rating events are immutable';
END$$

CREATE TRIGGER trg_re_no_delete BEFORE DELETE ON RatingEvents FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Rating events cannot be deleted; append a reversal';
END$$

-- =====================================================================
-- 11. FUNCTIONS & STORED PROCEDURES
-- =====================================================================

-- Elo expected score of A against B
CREATE FUNCTION fn_elo_expected(p_ra INT, p_rb INT) RETURNS DECIMAL(5,4)
DETERMINISTIC NO SQL
BEGIN
    RETURN 1 / (1 + POW(10, (p_rb - p_ra) / 400));
END$$

-- K-factor: 40 while provisional (fewer than 10 rated games), then 20
CREATE FUNCTION fn_elo_k(p_rated_games INT) RETURNS TINYINT UNSIGNED
DETERMINISTIC NO SQL
BEGIN
    RETURN IF(p_rated_games < 10, 40, 20);
END$$

-- New rating, rounded, never below 100
CREATE FUNCTION fn_elo_next(p_r INT, p_k INT, p_score DECIMAL(2,1), p_expected DECIMAL(5,4))
RETURNS SMALLINT UNSIGNED
DETERMINISTIC NO SQL
BEGIN
    RETURN GREATEST(100, LEAST(4000, ROUND(p_r + p_k * (p_score - p_expected))));
END$$

-- Can p_user act as organizer for this match (community owner/organizer of
-- the casual game's community or of the tournament's community)?
CREATE FUNCTION fn_is_match_organizer(p_match_id INT UNSIGNED, p_user INT UNSIGNED) RETURNS BOOLEAN
READS SQL DATA
BEGIN
    RETURN EXISTS (
        SELECT 1
        FROM Matches m
        LEFT JOIN TournamentSeries ts ON ts.series_id = m.series_id
        LEFT JOIN Tournaments t       ON t.tournament_id = ts.tournament_id
        JOIN CommunityMembers cm      ON cm.community_id = COALESCE(m.community_id, t.community_id)
        WHERE m.match_id = p_match_id AND cm.user_id = p_user
          AND cm.status = 'active' AND cm.member_role IN ('owner','organizer'));
END$$

-- ---------------------------------------------------------------------
-- sp_rate_match: validate, confirm and Elo-rate one match.
-- Does NOT open or commit a transaction: the caller does, so the backend
-- can confirm the game and advance the tournament series atomically.
-- Use sp_confirm_match when calling by hand.
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_rate_match(IN p_match_id INT UNSIGNED, IN p_confirmed_by INT UNSIGNED)
BEGIN
    DECLARE v_status   VARCHAR(16);
    DECLARE v_source   VARCHAR(8);
    DECLARE v_reporter INT UNSIGNED;
    DECLARE v_winpos   TINYINT UNSIGNED;
    DECLARE v_players  INT;
    DECLARE v_u1, v_u2 INT UNSIGNED;            -- user at position 1 / 2
    DECLARE v_c1, v_c2 INT;                     -- crowns
    DECLARE v_lo, v_hi INT UNSIGNED;            -- lock order
    DECLARE v_r1, v_r2, v_g1, v_g2, v_k1, v_k2, v_n1, v_n2 INT;
    DECLARE v_s1, v_s2 DECIMAL(2,1);
    DECLARE v_e1, v_e2 DECIMAL(5,4);
    DECLARE v_dummy INT;

    SELECT status, source, reported_by, winner_position
      INTO v_status, v_source, v_reporter, v_winpos
      FROM Matches WHERE match_id = p_match_id
      FOR UPDATE;

    IF v_status IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Match not found';
    END IF;
    IF v_status NOT IN ('pending','disputed') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only pending or disputed matches can be confirmed';
    END IF;

    SELECT COUNT(*) INTO v_players FROM MatchPlayers WHERE match_id = p_match_id;
    IF v_players <> 2 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A match needs exactly two players';
    END IF;
    SELECT user_id, crowns INTO v_u1, v_c1 FROM MatchPlayers WHERE match_id = p_match_id AND position = 1;
    SELECT user_id, crowns INTO v_u2, v_c2 FROM MatchPlayers WHERE match_id = p_match_id AND position = 2;

    -- who may confirm
    IF p_confirmed_by IS NULL THEN
        IF v_source <> 'api' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Manual matches need a confirming user';
        END IF;
    ELSEIF NOT ( (p_confirmed_by IN (v_u1, v_u2) AND NOT (p_confirmed_by <=> v_reporter) AND v_status = 'pending')
              OR EXISTS (SELECT 1 FROM Users WHERE user_id = p_confirmed_by AND role = 'admin')
              OR (fn_is_match_organizer(p_match_id, p_confirmed_by) AND p_confirmed_by NOT IN (v_u1, v_u2)) ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only the opponent, an organizer or an admin can confirm';
    END IF;

    -- a tournament series needs a winner in every game
    IF v_winpos IS NULL AND (SELECT series_id FROM Matches WHERE match_id = p_match_id) IS NOT NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Tournament games cannot end in a draw; replay the game';
    END IF;

    -- crowns must agree with the result (equal crowns + a winner is possible: tower-HP tiebreak)
    IF (v_winpos = 1 AND v_c1 < v_c2) OR (v_winpos = 2 AND v_c2 < v_c1)
       OR (v_winpos IS NULL AND v_c1 <> v_c2) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Crowns do not match the reported result';
    END IF;

    -- snapshot: 0 or 8 cards per player, at most one champion
    IF EXISTS (SELECT 1 FROM (
                 SELECT mp.user_id, COUNT(mc.slot) AS n
                 FROM MatchPlayers mp
                 LEFT JOIN MatchCards mc ON mc.match_id = mp.match_id AND mc.user_id = mp.user_id
                 WHERE mp.match_id = p_match_id
                 GROUP BY mp.user_id) x
               WHERE x.n NOT IN (0, 8)) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A deck snapshot needs exactly 8 cards (or none)';
    END IF;
    IF EXISTS (SELECT 1
               FROM MatchCards mc
               JOIN CardVersions cv ON cv.card_version_id = mc.card_version_id
               JOIN Cards c         ON c.card_id = cv.card_id
               WHERE mc.match_id = p_match_id AND c.rarity = 'champion'
               GROUP BY mc.user_id HAVING COUNT(*) > 1) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Snapshot has more than one champion';
    END IF;

    -- lock both users in ascending id order (prevents deadlocks)
    SET v_lo = LEAST(v_u1, v_u2), v_hi = GREATEST(v_u1, v_u2);
    SELECT user_id INTO v_dummy FROM Users WHERE user_id = v_lo FOR UPDATE;
    SELECT user_id INTO v_dummy FROM Users WHERE user_id = v_hi FOR UPDATE;
    SELECT current_rating INTO v_r1 FROM Users WHERE user_id = v_u1;
    SELECT current_rating INTO v_r2 FROM Users WHERE user_id = v_u2;

    -- rated games so far (confirmed matches) -> K-factor
    SELECT COUNT(*) INTO v_g1 FROM RatingEvents re JOIN Matches m ON m.match_id = re.match_id
     WHERE re.user_id = v_u1 AND re.kind = 'match' AND m.status = 'confirmed';
    SELECT COUNT(*) INTO v_g2 FROM RatingEvents re JOIN Matches m ON m.match_id = re.match_id
     WHERE re.user_id = v_u2 AND re.kind = 'match' AND m.status = 'confirmed';

    SET v_s1 = CASE WHEN v_winpos IS NULL THEN 0.5 WHEN v_winpos = 1 THEN 1 ELSE 0 END;
    SET v_s2 = 1 - v_s1;
    SET v_e1 = fn_elo_expected(v_r1, v_r2);
    SET v_e2 = 1 - v_e1;
    SET v_k1 = fn_elo_k(v_g1), v_k2 = fn_elo_k(v_g2);
    SET v_n1 = fn_elo_next(v_r1, v_k1, v_s1, v_e1);
    SET v_n2 = fn_elo_next(v_r2, v_k2, v_s2, v_e2);

    INSERT INTO RatingEvents (user_id, kind, match_id, opponent_rating, score, expected_score,
                              k_factor, rating_before, rating_after)
    VALUES (v_u1, 'match', p_match_id, v_r2, v_s1, v_e1, v_k1, v_r1, v_n1),
           (v_u2, 'match', p_match_id, v_r1, v_s2, v_e2, v_k2, v_r2, v_n2);

    UPDATE Users SET current_rating = v_n1 WHERE user_id = v_u1;
    UPDATE Users SET current_rating = v_n2 WHERE user_id = v_u2;

    UPDATE Matches
       SET status = 'confirmed', confirmed_by = p_confirmed_by, confirmed_at = UTC_TIMESTAMP()
     WHERE match_id = p_match_id;
END$$

-- Standalone, transactional wrapper (for Workbench / phpMyAdmin / tests)
CREATE PROCEDURE sp_confirm_match(IN p_match_id INT UNSIGNED, IN p_confirmed_by INT UNSIGNED)
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;
    START TRANSACTION;
    CALL sp_rate_match(p_match_id, p_confirmed_by);
    COMMIT;
END$$

-- ---------------------------------------------------------------------
-- sp_void_reverse: void a match. If it was already rated, append a
-- reversal event per player that undoes exactly its Elo change.
-- (Elo is path-dependent; reversing the delta is the standard, auditable
--  approximation used by rating sites instead of recomputing history.)
-- Caller owns the transaction; sp_void_match is the standalone wrapper.
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_void_reverse(IN p_match_id INT UNSIGNED, IN p_by INT UNSIGNED, IN p_reason VARCHAR(255))
BEGIN
    DECLARE v_status VARCHAR(16);
    DECLARE v_series_status VARCHAR(16);
    DECLARE v_u1, v_u2 INT UNSIGNED;
    DECLARE v_dummy INT;

    SELECT m.status, ts.status INTO v_status, v_series_status
      FROM Matches m LEFT JOIN TournamentSeries ts ON ts.series_id = m.series_id
     WHERE m.match_id = p_match_id
     FOR UPDATE;

    IF v_status IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Match not found';
    END IF;
    IF v_status = 'voided' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Match is already voided';
    END IF;
    IF v_series_status = 'completed' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The series of this game is already decided';
    END IF;
    IF p_reason IS NULL OR CHAR_LENGTH(TRIM(p_reason)) = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A reason is required to void a match';
    END IF;
    IF NOT ( EXISTS (SELECT 1 FROM Users WHERE user_id = p_by AND role = 'admin')
          OR (fn_is_match_organizer(p_match_id, p_by)
              AND NOT EXISTS (SELECT 1 FROM MatchPlayers WHERE match_id = p_match_id AND user_id = p_by))
          OR (v_status IN ('pending','disputed') AND EXISTS (
                SELECT 1 FROM MatchPlayers WHERE match_id = p_match_id AND user_id = p_by)) ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only an organizer or admin can void a confirmed match';
    END IF;

    IF v_status = 'confirmed' THEN
        SELECT MIN(user_id), MAX(user_id) INTO v_u1, v_u2 FROM MatchPlayers WHERE match_id = p_match_id;
        SELECT user_id INTO v_dummy FROM Users WHERE user_id = v_u1 FOR UPDATE;
        SELECT user_id INTO v_dummy FROM Users WHERE user_id = v_u2 FOR UPDATE;

        INSERT INTO RatingEvents (user_id, kind, match_id, rating_before, rating_after,
                                  reverses_event_id, created_by, note)
        SELECT re.user_id, 'reversal', re.match_id,
               u.current_rating,
               GREATEST(100, LEAST(4000, CAST(u.current_rating AS SIGNED) - re.delta)),
               re.rating_event_id, p_by, p_reason
        FROM RatingEvents re
        JOIN Users u ON u.user_id = re.user_id
        WHERE re.match_id = p_match_id AND re.kind = 'match';

        UPDATE Users u
        JOIN RatingEvents re ON re.user_id = u.user_id AND re.match_id = p_match_id AND re.kind = 'reversal'
           SET u.current_rating = re.rating_after;
    END IF;

    UPDATE Matches
       SET status = 'voided', voided_by = p_by, voided_at = UTC_TIMESTAMP(), void_reason = p_reason
     WHERE match_id = p_match_id;
END$$

CREATE PROCEDURE sp_void_match(IN p_match_id INT UNSIGNED, IN p_by INT UNSIGNED, IN p_reason VARCHAR(255))
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;
    START TRANSACTION;
    CALL sp_void_reverse(p_match_id, p_by, p_reason);
    COMMIT;
END$$

-- Manual rating correction by an admin (logged in the ledger)
CREATE PROCEDURE sp_adjust_rating(IN p_user INT UNSIGNED, IN p_new_rating SMALLINT UNSIGNED,
                                  IN p_admin INT UNSIGNED, IN p_note VARCHAR(255))
BEGIN
    DECLARE v_r INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;
    START TRANSACTION;
    IF NOT EXISTS (SELECT 1 FROM Users WHERE user_id = p_admin AND role = 'admin') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only admins can adjust ratings';
    END IF;
    SELECT current_rating INTO v_r FROM Users WHERE user_id = p_user FOR UPDATE;
    INSERT INTO RatingEvents (user_id, kind, rating_before, rating_after, created_by, note)
    VALUES (p_user, 'adjustment', v_r, p_new_rating, p_admin, p_note);
    UPDATE Users SET current_rating = p_new_rating WHERE user_id = p_user;
    COMMIT;
END$$

DELIMITER ;

-- =====================================================================
-- 12. VIEWS
-- =====================================================================

-- Catalog with current (latest) stats
CREATE VIEW v_card_current AS
SELECT c.card_id, c.api_card_id, c.name, c.rarity, c.card_type, c.status, c.icon_url,
       cv.card_version_id, cv.version_no, cv.resource_cost, cv.base_hp, cv.base_damage
FROM Cards c
JOIN CardVersions cv ON cv.card_id = c.card_id
WHERE cv.version_no = (SELECT MAX(v2.version_no) FROM CardVersions v2 WHERE v2.card_id = c.card_id);

-- One row per player per confirmed match, from that player's point of view
CREATE VIEW v_player_games AS
SELECT mp.user_id, m.match_id, m.played_at, m.series_id,
       COALESCE(m.community_id, t.community_id) AS community_id,
       op.user_id AS opponent_id,
       mp.crowns, op.crowns AS opponent_crowns,
       CASE WHEN m.winner_position IS NULL THEN 'draw'
            WHEN m.winner_position = mp.position THEN 'win' ELSE 'loss' END AS outcome,
       re.rating_before, re.rating_after, re.delta
FROM MatchPlayers mp
JOIN Matches m       ON m.match_id = mp.match_id AND m.status = 'confirmed'
JOIN MatchPlayers op ON op.match_id = mp.match_id AND op.position <> mp.position
LEFT JOIN TournamentSeries ts ON ts.series_id = m.series_id
LEFT JOIN Tournaments t       ON t.tournament_id = ts.tournament_id
LEFT JOIN RatingEvents re     ON re.match_id = m.match_id AND re.user_id = mp.user_id AND re.kind = 'match';

-- Player record, peak and provisional flag
CREATE VIEW v_player_stats AS
SELECT u.user_id, u.username, u.game_tag, u.city, u.current_rating, u.is_active,
       COUNT(g.match_id)                         AS games,
       COALESCE(SUM(g.outcome = 'win'),  0)      AS wins,
       COALESCE(SUM(g.outcome = 'loss'), 0)      AS losses,
       COALESCE(SUM(g.outcome = 'draw'), 0)      AS draws,
       ROUND((SUM(g.outcome = 'win') + 0.5 * SUM(g.outcome = 'draw')) / NULLIF(COUNT(g.match_id), 0), 3) AS score_rate,
       GREATEST(1000, COALESCE(MAX(g.rating_after), 1000)) AS peak_rating,
       MAX(g.played_at)                          AS last_played,
       COUNT(g.match_id) < 10                    AS provisional
FROM Users u
LEFT JOIN v_player_games g ON g.user_id = u.user_id
GROUP BY u.user_id, u.username, u.game_tag, u.city, u.current_rating, u.is_active;

-- Global Elo ranking (active players with at least one rated game)
CREATE VIEW v_leaderboard AS
SELECT RANK() OVER (ORDER BY s.current_rating DESC) AS rank_no, s.*
FROM v_player_stats s
WHERE s.is_active AND s.games > 0;

-- Head-to-head record for every pair that has played (a < b)
CREATE VIEW v_head_to_head AS
SELECT LEAST(g.user_id, g.opponent_id)    AS player_a,
       GREATEST(g.user_id, g.opponent_id) AS player_b,
       SUM(g.outcome = 'win'  AND g.user_id < g.opponent_id) AS a_wins,
       SUM(g.outcome = 'loss' AND g.user_id < g.opponent_id) AS b_wins,
       SUM(g.outcome = 'draw' AND g.user_id < g.opponent_id) AS draws,
       MAX(g.played_at) AS last_played
FROM v_player_games g
GROUP BY LEAST(g.user_id, g.opponent_id), GREATEST(g.user_id, g.opponent_id);

-- Community ladder: members by Elo, plus their games inside the community
CREATE VIEW v_community_leaderboard AS
SELECT cm.community_id, u.user_id, u.username, u.current_rating, cm.member_role,
       COUNT(g.match_id)                    AS community_games,
       COALESCE(SUM(g.outcome = 'win'), 0)  AS community_wins,
       COALESCE(SUM(g.delta), 0)            AS rating_gained_here
FROM CommunityMembers cm
JOIN Users u ON u.user_id = cm.user_id AND u.is_active
LEFT JOIN v_player_games g ON g.user_id = cm.user_id AND g.community_id = cm.community_id
WHERE cm.status = 'active'
GROUP BY cm.community_id, u.user_id, u.username, u.current_rating, cm.member_role;

-- Series score counted from confirmed games
CREATE VIEW v_series_score AS
SELECT ts.series_id, ts.tournament_id, ts.round_number, ts.bracket_pos,
       ts.player1_id, ts.player2_id, ts.winner_id, ts.status,
       COALESCE(SUM(m.status = 'confirmed' AND mp.user_id = ts.player1_id), 0) AS p1_games,
       COALESCE(SUM(m.status = 'confirmed' AND mp.user_id = ts.player2_id), 0) AS p2_games,
       COALESCE(SUM(m.status = 'confirmed' AND m.winner_position IS NULL), 0) AS drawn_games,
       COALESCE(SUM(m.status IN ('pending','disputed')), 0)                AS open_games
FROM TournamentSeries ts
LEFT JOIN Matches m       ON m.series_id = ts.series_id
LEFT JOIN MatchPlayers mp ON mp.match_id = m.match_id AND mp.position = m.winner_position
GROUP BY ts.series_id, ts.tournament_id, ts.round_number, ts.bracket_pos,
         ts.player1_id, ts.player2_id, ts.winner_id, ts.status;

-- Tournament standings: series points (win 1, bye 1), game difference, seed
CREATE VIEW v_tournament_standings AS
SELECT tp.tournament_id, tp.user_id, u.username, tp.seed, tp.seed_rating, tp.status, tp.final_place,
       COALESCE(SUM(ss.status = 'completed' AND ss.winner_id = tp.user_id), 0)          AS series_won,
       COALESCE(SUM(ss.status = 'completed' AND ss.winner_id <> tp.user_id), 0)         AS series_lost,
       COALESCE(SUM(ss.status = 'completed' AND (ss.player1_id IS NULL OR ss.player2_id IS NULL)), 0) AS byes,
       COALESCE(SUM(CASE WHEN tp.user_id = ss.player1_id THEN ss.p1_games ELSE ss.p2_games END), 0) AS games_won,
       COALESCE(SUM(CASE WHEN tp.user_id = ss.player1_id THEN ss.p2_games ELSE ss.p1_games END), 0) AS games_lost
FROM TournamentParticipants tp
JOIN Users u ON u.user_id = tp.user_id
LEFT JOIN v_series_score ss
       ON ss.tournament_id = tp.tournament_id
      AND tp.user_id IN (ss.player1_id, ss.player2_id)
GROUP BY tp.tournament_id, tp.user_id, u.username, tp.seed, tp.seed_rating, tp.status, tp.final_place;

-- Matches waiting for the opponent's confirmation
CREATE VIEW v_pending_confirmations AS
SELECT m.match_id, m.played_at, m.reported_by, op.user_id AS must_confirm, m.series_id
FROM Matches m
JOIN MatchPlayers op ON op.match_id = m.match_id AND op.user_id <> m.reported_by
WHERE m.status = 'pending';

-- Card usage & win rate by version, with sample size
CREATE VIEW v_card_version_winrate AS
SELECT c.card_id, c.name, cv.version_no, bp.name AS patch,
       COUNT(*)                                              AS appearances,
       COALESCE(SUM(m.winner_position = mp.position), 0)     AS wins,
       COALESCE(SUM(m.winner_position IS NULL), 0)           AS draws,
       ROUND(SUM(m.winner_position = mp.position) / COUNT(*), 3) AS win_rate
FROM MatchCards mc
JOIN MatchPlayers mp   ON mp.match_id = mc.match_id AND mp.user_id = mc.user_id
JOIN Matches m         ON m.match_id = mc.match_id AND m.status = 'confirmed'
JOIN CardVersions cv   ON cv.card_version_id = mc.card_version_id
JOIN Cards c           ON c.card_id = cv.card_id
JOIN BalancePatches bp ON bp.patch_id = cv.patch_id
GROUP BY c.card_id, c.name, cv.version_no, bp.name;

-- Unordered card pairs played together (a.card_id < b.card_id: no double count)
CREATE VIEW v_card_pairs AS
SELECT ca.card_id AS card_a, ca.name AS card_a_name,
       cb.card_id AS card_b, cb.name AS card_b_name,
       COUNT(*)                                          AS appearances,
       COALESCE(SUM(m.winner_position = mp.position), 0) AS wins
FROM MatchCards a
JOIN MatchCards b      ON b.match_id = a.match_id AND b.user_id = a.user_id
JOIN MatchPlayers mp   ON mp.match_id = a.match_id AND mp.user_id = a.user_id
JOIN CardVersions cva  ON cva.card_version_id = a.card_version_id
JOIN CardVersions cvb  ON cvb.card_version_id = b.card_version_id
JOIN Cards ca          ON ca.card_id = cva.card_id
JOIN Cards cb          ON cb.card_id = cvb.card_id
JOIN Matches m         ON m.match_id = a.match_id AND m.status = 'confirmed'
WHERE ca.card_id < cb.card_id
GROUP BY ca.card_id, ca.name, cb.card_id, cb.name;

-- Integrity check 1: aggregate equals the ledger (must return 0 rows)
CREATE VIEW v_rating_consistency AS
SELECT u.user_id, u.username, u.current_rating,
       1000 + COALESCE(SUM(re.delta), 0) AS expected_rating
FROM Users u
LEFT JOIN RatingEvents re ON re.user_id = u.user_id
GROUP BY u.user_id, u.username, u.current_rating
HAVING u.current_rating <> 1000 + COALESCE(SUM(re.delta), 0);

-- Integrity check 2: every event starts where the previous one ended (0 rows)
CREATE VIEW v_rating_chain_breaks AS
SELECT x.user_id, x.rating_event_id, x.rating_before, x.prev_after
FROM (SELECT re.user_id, re.rating_event_id, re.rating_before,
             COALESCE(LAG(re.rating_after) OVER (PARTITION BY re.user_id ORDER BY re.rating_event_id), 1000) AS prev_after
      FROM RatingEvents re) x
WHERE x.rating_before <> x.prev_after;

-- Failed API calls for the admin page
CREATE VIEW v_sync_failures AS
SELECT s.sync_id, s.sync_type, u.username AS target, s.http_status, s.error_message, s.started_at
FROM ApiSyncRuns s
LEFT JOIN Users u ON u.user_id = s.target_user_id
WHERE s.status = 'failed';
