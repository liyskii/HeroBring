-- =====================================================================
-- HeroBring: Card Collection, Deck Building and Match Analytics
-- ISE3235 Database Design, Inha University (Team Merry DristMass)
-- DBMS: MariaDB 10.4+ / MySQL 8 (XAMPP), engine InnoDB, schema in 3NF
-- =====================================================================

DROP DATABASE IF EXISTS herobring_db;
CREATE DATABASE herobring_db CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE herobring_db;

-- ---------------------------------------------------------------------
-- 1. Players (both regular players and administrators)
-- ---------------------------------------------------------------------
CREATE TABLE players (
    player_id     INT AUTO_INCREMENT PRIMARY KEY,
    username      VARCHAR(50)  NOT NULL UNIQUE,
    email         VARCHAR(100) NOT NULL UNIQUE,
    password_hash VARCHAR(255) NOT NULL,
    role          ENUM('player','admin') NOT NULL DEFAULT 'player',
    rating        INT NOT NULL DEFAULT 1000 CHECK (rating >= 0),
    created_at    TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 2. Heroes (deck commanders). Each deck has exactly one hero.
-- ---------------------------------------------------------------------
CREATE TABLE heroes (
    hero_id         INT AUTO_INCREMENT PRIMARY KEY,
    name            VARCHAR(50)  NOT NULL UNIQUE,
    faction         ENUM('Fire','Water','Earth','Shadow') NOT NULL,
    passive_ability VARCHAR(255) NOT NULL
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 3. Balance versions (game patches published by administrators)
-- ---------------------------------------------------------------------
CREATE TABLE balance_versions (
    version_id   INT AUTO_INCREMENT PRIMARY KEY,
    version_name VARCHAR(20)  NOT NULL UNIQUE,
    notes        VARCHAR(255) NULL,
    published_by INT NOT NULL,
    published_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (published_by) REFERENCES players(player_id) ON DELETE RESTRICT
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 4. Cards catalog: properties that never change between versions
--    Archived cards (is_active = 0) stay in history but cannot be
--    added to new decks.
-- ---------------------------------------------------------------------
CREATE TABLE cards (
    card_id   INT AUTO_INCREMENT PRIMARY KEY,
    name      VARCHAR(50) NOT NULL UNIQUE,
    card_type ENUM('Troop','Spell','Artifact') NOT NULL,
    rarity    ENUM('Common','Rare','Epic','Legendary') NOT NULL,
    faction   ENUM('Fire','Water','Earth','Shadow','Neutral') NOT NULL,
    is_active TINYINT(1) NOT NULL DEFAULT 1
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 5. Card versions: balance stats per card per version.
--    A row exists only when a card is introduced or changed; the stats
--    valid in version V are the row with the largest version_id <= V.
--    Editing a card never rewrites old matches.
-- ---------------------------------------------------------------------
CREATE TABLE card_versions (
    card_id      INT NOT NULL,
    version_id   INT NOT NULL,
    mana_cost    INT NOT NULL CHECK (mana_cost BETWEEN 1 AND 10),
    attack_power INT NOT NULL DEFAULT 0 CHECK (attack_power >= 0),
    health       INT NOT NULL DEFAULT 0 CHECK (health >= 0),
    PRIMARY KEY (card_id, version_id),
    FOREIGN KEY (card_id)    REFERENCES cards(card_id)               ON DELETE RESTRICT,
    FOREIGN KEY (version_id) REFERENCES balance_versions(version_id) ON DELETE RESTRICT
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 6. Player cards inventory (M:N players <-> cards)
-- ---------------------------------------------------------------------
CREATE TABLE player_cards (
    player_id   INT NOT NULL,
    card_id     INT NOT NULL,
    card_level  INT NOT NULL DEFAULT 1 CHECK (card_level BETWEEN 1 AND 15),
    unlocked_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (player_id, card_id),
    FOREIGN KEY (player_id) REFERENCES players(player_id) ON DELETE CASCADE,
    FOREIGN KEY (card_id)   REFERENCES cards(card_id)     ON DELETE RESTRICT
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 7. Decks. Rules (checked in a transaction before a deck is used):
--    exactly 8 different cards, all owned by the deck owner, all active,
--    every card Neutral or of the hero's faction.
-- ---------------------------------------------------------------------
CREATE TABLE decks (
    deck_id    INT AUTO_INCREMENT PRIMARY KEY,
    player_id  INT NOT NULL,
    hero_id    INT NOT NULL,
    deck_name  VARCHAR(50) NOT NULL,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (player_id, deck_name),
    FOREIGN KEY (player_id) REFERENCES players(player_id) ON DELETE CASCADE,
    FOREIGN KEY (hero_id)   REFERENCES heroes(hero_id)    ON DELETE RESTRICT
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 8. Deck composition (M:N decks <-> cards). PK forbids duplicate cards,
--    UNIQUE slot + CHECK limit a deck to 8 slots.
-- ---------------------------------------------------------------------
CREATE TABLE deck_cards (
    deck_id     INT NOT NULL,
    card_id     INT NOT NULL,
    slot_number INT NOT NULL CHECK (slot_number BETWEEN 1 AND 8),
    PRIMARY KEY (deck_id, card_id),
    UNIQUE (deck_id, slot_number),
    FOREIGN KEY (deck_id) REFERENCES decks(deck_id) ON DELETE CASCADE,
    FOREIGN KEY (card_id) REFERENCES cards(card_id) ON DELETE RESTRICT
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 9. Tournaments (ranked play). Admin creates, system generates pairings.
-- ---------------------------------------------------------------------
CREATE TABLE tournaments (
    tournament_id INT AUTO_INCREMENT PRIMARY KEY,
    name          VARCHAR(100) NOT NULL UNIQUE,
    status        ENUM('registration','running','finished') NOT NULL DEFAULT 'registration',
    total_rounds  INT NOT NULL DEFAULT 3 CHECK (total_rounds BETWEEN 1 AND 10),
    current_round INT NOT NULL DEFAULT 0 CHECK (current_round >= 0),
    created_by    INT NOT NULL,
    created_at    TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (created_by) REFERENCES players(player_id) ON DELETE RESTRICT,
    CHECK (current_round <= total_rounds)
) ENGINE=InnoDB;

CREATE TABLE tournament_players (
    tournament_id INT NOT NULL,
    player_id     INT NOT NULL,
    deck_id       INT NOT NULL,
    registered_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tournament_id, player_id),
    FOREIGN KEY (tournament_id) REFERENCES tournaments(tournament_id) ON DELETE CASCADE,
    FOREIGN KEY (player_id)     REFERENCES players(player_id)         ON DELETE RESTRICT,
    FOREIGN KEY (deck_id)       REFERENCES decks(deck_id)             ON DELETE RESTRICT
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 10. Matches
--   ranked : created by the system as a tournament pairing (scheduled)
--   casual : created by a player as a challenge (challenged -> accepted)
--   then   : one player reports (pending) -> opponent confirms (confirmed)
--            or disputes (disputed, resolved by admin). Pending results
--            are auto-confirmed after 24 hours. Only confirmed ranked
--            matches change ratings.
-- ---------------------------------------------------------------------
CREATE TABLE matches (
    match_id      INT AUTO_INCREMENT PRIMARY KEY,
    match_type    ENUM('ranked','casual') NOT NULL,
    tournament_id INT NULL,
    round_no      INT NULL,
    version_id    INT NOT NULL,
    status        ENUM('challenged','declined','scheduled','accepted',
                       'pending','confirmed','disputed','cancelled') NOT NULL,
    winner_id     INT NULL,
    reported_by   INT NULL,
    created_at    TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    reported_at   DATETIME NULL,
    confirmed_at  DATETIME NULL,
    FOREIGN KEY (tournament_id) REFERENCES tournaments(tournament_id) ON DELETE RESTRICT,
    FOREIGN KEY (version_id)    REFERENCES balance_versions(version_id) ON DELETE RESTRICT,
    -- ranked matches belong to a tournament round, casual matches never do
    CHECK ( (match_type = 'ranked' AND tournament_id IS NOT NULL AND round_no IS NOT NULL)
         OR (match_type = 'casual' AND tournament_id IS NULL AND round_no IS NULL) ),
    -- a result exists exactly when the match was reported
    CHECK ( (status IN ('pending','confirmed','disputed')) = (winner_id IS NOT NULL) ),
    INDEX idx_matches_status (status),
    INDEX idx_matches_round (tournament_id, round_no)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 11. Match participants: exactly two per match (slot 1 and 2).
--     deck/hero are kept so the match stays readable if a deck is deleted.
-- ---------------------------------------------------------------------
CREATE TABLE match_participants (
    match_id      INT NOT NULL,
    player_id     INT NOT NULL,
    slot          TINYINT NOT NULL CHECK (slot IN (1,2)),
    deck_id       INT NULL,
    hero_id       INT NULL,
    rating_before INT NULL,
    rating_change INT NULL,
    PRIMARY KEY (match_id, player_id),
    UNIQUE (match_id, slot),
    INDEX idx_mp_player (player_id),
    FOREIGN KEY (match_id)  REFERENCES matches(match_id)  ON DELETE CASCADE,
    FOREIGN KEY (player_id) REFERENCES players(player_id) ON DELETE RESTRICT,
    FOREIGN KEY (deck_id)   REFERENCES decks(deck_id)     ON DELETE SET NULL,
    FOREIGN KEY (hero_id)   REFERENCES heroes(hero_id)    ON DELETE RESTRICT
) ENGINE=InnoDB;

-- Winner and reporter must be participants of the same match
ALTER TABLE matches
    ADD CONSTRAINT fk_match_winner   FOREIGN KEY (match_id, winner_id)
        REFERENCES match_participants(match_id, player_id),
    ADD CONSTRAINT fk_match_reporter FOREIGN KEY (match_id, reported_by)
        REFERENCES match_participants(match_id, player_id);

-- ---------------------------------------------------------------------
-- 12. Match-time deck snapshot: which cards and levels were really
--     played, so later deck edits or upgrades do not rewrite history.
-- ---------------------------------------------------------------------
CREATE TABLE match_deck_cards (
    match_id   INT NOT NULL,
    player_id  INT NOT NULL,
    card_id    INT NOT NULL,
    card_level INT NOT NULL CHECK (card_level BETWEEN 1 AND 15),
    PRIMARY KEY (match_id, player_id, card_id),
    FOREIGN KEY (match_id, player_id) REFERENCES match_participants(match_id, player_id) ON DELETE CASCADE,
    FOREIGN KEY (card_id) REFERENCES cards(card_id) ON DELETE RESTRICT
) ENGINE=InnoDB;

-- =====================================================================
-- VIEWS
-- =====================================================================

-- Latest balance version
CREATE VIEW v_current_version AS
SELECT MAX(version_id) AS version_id FROM balance_versions;

-- Card catalog with stats of the current version
CREATE VIEW v_card_current AS
SELECT c.card_id, c.name, c.card_type, c.rarity, c.faction, c.is_active,
       cv.version_id, cv.mana_cost, cv.attack_power, cv.health
FROM cards c
JOIN card_versions cv ON cv.card_id = c.card_id
WHERE cv.version_id = (SELECT MAX(cv2.version_id)
                       FROM card_versions cv2
                       WHERE cv2.card_id = c.card_id);

-- Deck validation summary (size, ownership, active cards, faction rule)
CREATE VIEW v_deck_validity AS
SELECT d.deck_id, d.player_id, d.deck_name, h.name AS hero_name, h.faction AS hero_faction,
       COUNT(dc.card_id)                                                     AS card_count,
       COALESCE(SUM(pc.card_id IS NULL), 0)                                  AS not_owned,
       COALESCE(SUM(c.is_active = 0), 0)                                     AS archived_cards,
       COALESCE(SUM(c.faction <> 'Neutral' AND c.faction <> h.faction), 0)   AS wrong_faction,
       ROUND(AVG(vc.mana_cost), 2)                                           AS avg_mana_cost,
       (COUNT(dc.card_id) = 8
        AND COALESCE(SUM(pc.card_id IS NULL), 0) = 0
        AND COALESCE(SUM(c.is_active = 0), 0) = 0
        AND COALESCE(SUM(c.faction <> 'Neutral' AND c.faction <> h.faction), 0) = 0) AS is_valid
FROM decks d
JOIN heroes h            ON h.hero_id = d.hero_id
LEFT JOIN deck_cards dc  ON dc.deck_id = d.deck_id
LEFT JOIN cards c        ON c.card_id = dc.card_id
LEFT JOIN v_card_current vc ON vc.card_id = dc.card_id
LEFT JOIN player_cards pc ON pc.player_id = d.player_id AND pc.card_id = dc.card_id
GROUP BY d.deck_id, d.player_id, d.deck_name, h.name, h.faction;

-- Leaderboard: rating plus ranked record
CREATE VIEW v_leaderboard AS
SELECT p.player_id, p.username, p.rating,
       COUNT(m.match_id)                                   AS ranked_matches,
       COALESCE(SUM(m.winner_id = p.player_id), 0)          AS wins,
       COALESCE(SUM(m.winner_id <> p.player_id), 0)         AS losses,
       ROUND(100 * SUM(m.winner_id = p.player_id) / NULLIF(COUNT(m.match_id), 0), 1) AS win_rate
FROM players p
LEFT JOIN match_participants mp ON mp.player_id = p.player_id
LEFT JOIN matches m ON m.match_id = mp.match_id
                   AND m.status = 'confirmed' AND m.match_type = 'ranked'
WHERE p.role = 'player'
GROUP BY p.player_id, p.username, p.rating;

-- Per-player record over all confirmed matches (ranked + casual)
CREATE VIEW v_player_record AS
SELECT p.player_id, p.username, m.match_type,
       COUNT(*)                          AS matches,
       SUM(m.winner_id = p.player_id)    AS wins,
       ROUND(100 * SUM(m.winner_id = p.player_id) / COUNT(*), 1) AS win_rate
FROM players p
JOIN match_participants mp ON mp.player_id = p.player_id
JOIN matches m ON m.match_id = mp.match_id AND m.status = 'confirmed'
GROUP BY p.player_id, p.username, m.match_type;

-- Card usage and win rate from match-time snapshots
CREATE VIEW v_card_usage AS
SELECT c.card_id, c.name, c.rarity, c.faction,
       COUNT(*)                            AS times_played,
       SUM(m.winner_id = mdc.player_id)    AS wins,
       ROUND(100 * SUM(m.winner_id = mdc.player_id) / COUNT(*), 1) AS win_rate,
       ROUND(AVG(mdc.card_level), 1)       AS avg_level
FROM match_deck_cards mdc
JOIN matches m ON m.match_id = mdc.match_id AND m.status = 'confirmed'
JOIN cards c   ON c.card_id = mdc.card_id
GROUP BY c.card_id, c.name, c.rarity, c.faction;

-- Hero usage and win rate
CREATE VIEW v_hero_usage AS
SELECT h.hero_id, h.name, h.faction,
       COUNT(*)                          AS times_played,
       SUM(m.winner_id = mp.player_id)   AS wins,
       ROUND(100 * SUM(m.winner_id = mp.player_id) / COUNT(*), 1) AS win_rate
FROM match_participants mp
JOIN matches m ON m.match_id = mp.match_id AND m.status = 'confirmed'
JOIN heroes h  ON h.hero_id = mp.hero_id
GROUP BY h.hero_id, h.name, h.faction;

-- Tournament standings: 1 point per confirmed win, 1 point per bye.
-- A bye is not stored: every registered player is paired in every round
-- except the one who sits out, so byes = rounds generated - rounds in
-- which the player has a match (any status).
CREATE VIEW v_tournament_standings AS
SELECT tp.tournament_id, p.player_id, p.username, p.rating,
       COALESCE(SUM(m.status = 'confirmed' AND m.winner_id = p.player_id), 0)
         + (t.current_round - COUNT(DISTINCT m.round_no))                     AS points,
       COALESCE(SUM(m.status = 'confirmed'), 0)                               AS played,
       t.current_round - COUNT(DISTINCT m.round_no)                           AS byes
FROM tournament_players tp
JOIN tournaments t ON t.tournament_id = tp.tournament_id
JOIN players p ON p.player_id = tp.player_id
LEFT JOIN match_participants mp ON mp.player_id = tp.player_id
LEFT JOIN matches m ON m.match_id = mp.match_id AND m.tournament_id = tp.tournament_id
GROUP BY tp.tournament_id, p.player_id, p.username, p.rating, t.current_round;

-- Moderation: disputed matches waiting for an admin
CREATE VIEW v_disputed_matches AS
SELECT m.match_id, m.match_type, t.name AS tournament, m.round_no,
       p1.username AS player1, p2.username AS player2,
       w.username AS claimed_winner, r.username AS reported_by, m.reported_at
FROM matches m
JOIN match_participants a ON a.match_id = m.match_id AND a.slot = 1
JOIN match_participants b ON b.match_id = m.match_id AND b.slot = 2
JOIN players p1 ON p1.player_id = a.player_id
JOIN players p2 ON p2.player_id = b.player_id
LEFT JOIN players w ON w.player_id = m.winner_id
LEFT JOIN players r ON r.player_id = m.reported_by
LEFT JOIN tournaments t ON t.tournament_id = m.tournament_id
WHERE m.status = 'disputed';

-- Moderation: players whose reports are often disputed
CREATE VIEW v_suspicious_players AS
SELECT p.player_id, p.username,
       COUNT(*)                         AS reports_made,
       SUM(m.status = 'disputed')       AS currently_disputed,
       SUM(m.status = 'cancelled')      AS rejected_by_admin
FROM matches m
JOIN players p ON p.player_id = m.reported_by
GROUP BY p.player_id, p.username
HAVING SUM(m.status IN ('disputed','cancelled')) >= 2;
