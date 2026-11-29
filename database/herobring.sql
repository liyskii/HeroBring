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
-- HeroBring sample data (generated by tools/generate_seed.php)
USE herobring_db;
SET FOREIGN_KEY_CHECKS = 0;
INSERT INTO `players` (`player_id`, `username`, `email`, `password_hash`, `role`, `rating`, `created_at`) VALUES (1,'admin','admin@herobring.gg','$2y$10$QMt0JlpmECnZP7L.C7X5lORqE2iumnT2BqV/Jde2y7VJm3tsrBPtG','admin',1000,'2026-09-30 18:31:45');
INSERT INTO `players` (`player_id`, `username`, `email`, `password_hash`, `role`, `rating`, `created_at`) VALUES (2,'alice','alice@inha.edu','$2y$10$7ZJ4drDu1Ptn2PspVd/XjeQ4ku5TrrxKD8emkAz4ghk2jIvlPz10O','player',1116,'2026-10-02 18:12:54');
INSERT INTO `players` (`player_id`, `username`, `email`, `password_hash`, `role`, `rating`, `created_at`) VALUES (3,'bob','bob@inha.edu','$2y$10$bLBAclNapy6zwXrMLtpFcu0xQ.szvxk9M2XudfYNskN0sQJJb4HlS','player',923,'2026-10-03 18:11:38');
INSERT INTO `players` (`player_id`, `username`, `email`, `password_hash`, `role`, `rating`, `created_at`) VALUES (4,'chen','chen@inha.edu','$2y$10$Jki3GYWaBVTd4LE8ZcmkJ.74o2sozmar2aFalFNTXx9TqZRYahF1.','player',1016,'2026-10-04 18:35:36');
INSERT INTO `players` (`player_id`, `username`, `email`, `password_hash`, `role`, `rating`, `created_at`) VALUES (5,'dana','dana@inha.edu','$2y$10$cRc4.lLXeKoVZrcP1PI7K.t1bdNaC6lcPlkS.TB4FW163Ydmk7K6O','player',1009,'2026-10-05 18:30:21');
INSERT INTO `players` (`player_id`, `username`, `email`, `password_hash`, `role`, `rating`, `created_at`) VALUES (6,'erik','erik@inha.edu','$2y$10$jex.SOFnGfCg455RRtmxCuLkH0R93D4tPmINhTF3xYUxTMCBxBWHS','player',985,'2026-10-06 18:45:17');
INSERT INTO `players` (`player_id`, `username`, `email`, `password_hash`, `role`, `rating`, `created_at`) VALUES (7,'fatima','fatima@inha.edu','$2y$10$ioSkfai6CMiOZaK1GdCrdOTAXGVuLzLu8UpOnd.eg6LjnNQN31Soa','player',1019,'2026-10-07 18:39:57');
INSERT INTO `players` (`player_id`, `username`, `email`, `password_hash`, `role`, `rating`, `created_at`) VALUES (8,'goro','goro@inha.edu','$2y$10$LO.Jw3TfTso3dr5n/Q00AOmtiCvMOuRrspMerbCfgseagwEsDo9SG','player',999,'2026-10-08 18:17:40');
INSERT INTO `players` (`player_id`, `username`, `email`, `password_hash`, `role`, `rating`, `created_at`) VALUES (9,'hana','hana@inha.edu','$2y$10$2crJI35LFB4VHxfTaMF.MO.cjkzOuZP9Ab3X17XnqT6Ypp3qFdZWS','player',967,'2026-10-09 18:05:00');
INSERT INTO `players` (`player_id`, `username`, `email`, `password_hash`, `role`, `rating`, `created_at`) VALUES (10,'ivan','ivan@inha.edu','$2y$10$3yDWuw3gOcO1ecsyMCPF4ONtrWsXaYkhQGp6gbauYDNJKWKbHW2cK','player',1001,'2026-10-10 18:16:19');
INSERT INTO `players` (`player_id`, `username`, `email`, `password_hash`, `role`, `rating`, `created_at`) VALUES (11,'jisoo','jisoo@inha.edu','$2y$10$cTsSX.vPukHvYuwEODSDXupTZa6NY.8ORHuXg6gIOy7.JiyTHZ0HG','player',965,'2026-10-11 18:38:07');
INSERT INTO `heroes` (`hero_id`, `name`, `faction`, `passive_ability`) VALUES (1,'Ignis the Pyrelord','Fire','Fire troops gain +1 attack on the first turn.');
INSERT INTO `heroes` (`hero_id`, `name`, `faction`, `passive_ability`) VALUES (2,'Ember Queen Sola','Fire','Spells cost 1 less mana when your health is below half.');
INSERT INTO `heroes` (`hero_id`, `name`, `faction`, `passive_ability`) VALUES (3,'Tidecaller Maren','Water','Draw an extra card every third turn.');
INSERT INTO `heroes` (`hero_id`, `name`, `faction`, `passive_ability`) VALUES (4,'Frost Admiral Kael','Water','Enemy troops that attack are slowed for one turn.');
INSERT INTO `heroes` (`hero_id`, `name`, `faction`, `passive_ability`) VALUES (5,'Grovewarden Thorn','Earth','Earth troops enter with +2 health.');
INSERT INTO `heroes` (`hero_id`, `name`, `faction`, `passive_ability`) VALUES (6,'Stoneheart Brak','Earth','Artifacts cannot be destroyed by enemy spells.');
INSERT INTO `heroes` (`hero_id`, `name`, `faction`, `passive_ability`) VALUES (7,'Nyx the Veiled','Shadow','The first troop played each game is hidden for one turn.');
INSERT INTO `heroes` (`hero_id`, `name`, `faction`, `passive_ability`) VALUES (8,'Lord Malgrave','Shadow','When a troop dies, gain 1 mana next turn.');
INSERT INTO `balance_versions` (`version_id`, `version_name`, `notes`, `published_by`, `published_at`) VALUES (1,'1.0','Launch version',1,'2026-10-05 10:28:53');
INSERT INTO `balance_versions` (`version_id`, `version_name`, `notes`, `published_by`, `published_at`) VALUES (2,'1.1','Inferno Drake nerf, Ice Mage and Oak Sentinel buff',1,'2026-10-26 10:38:30');
INSERT INTO `balance_versions` (`version_id`, `version_name`, `notes`, `published_by`, `published_at`) VALUES (3,'1.2','Earth decks too strong: Titan, Ancient Grove and Rockslide nerfed; Shade Assassin buff',1,'2026-11-14 10:40:49');
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (1,'Flame Imp','Troop','Common','Fire',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (2,'Lava Hound','Troop','Common','Fire',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (3,'Fireball','Spell','Common','Fire',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (4,'Phoenix Rider','Troop','Rare','Fire',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (5,'Ember Totem','Artifact','Epic','Fire',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (6,'Inferno Drake','Troop','Legendary','Fire',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (7,'Reef Guard','Troop','Common','Water',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (8,'Tidal Wave','Spell','Common','Water',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (9,'Coral Archer','Troop','Common','Water',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (10,'Ice Mage','Troop','Rare','Water',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (11,'Frozen Shrine','Artifact','Epic','Water',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (12,'Leviathan','Troop','Legendary','Water',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (13,'Oak Sentinel','Troop','Common','Earth',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (14,'Rockslide','Spell','Common','Earth',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (15,'Thorn Sprite','Troop','Common','Earth',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (16,'Stone Golem','Troop','Rare','Earth',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (17,'Ancient Grove','Artifact','Epic','Earth',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (18,'Titan of the Peaks','Troop','Legendary','Earth',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (19,'Night Stalker','Troop','Common','Shadow',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (20,'Soul Drain','Spell','Common','Shadow',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (21,'Grave Rat','Troop','Common','Shadow',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (22,'Shade Assassin','Troop','Rare','Shadow',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (23,'Cursed Idol','Artifact','Epic','Shadow',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (24,'Void Reaper','Troop','Legendary','Shadow',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (25,'Militia Recruit','Troop','Common','Neutral',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (26,'Wandering Bard','Troop','Common','Neutral',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (27,'Healing Potion','Spell','Common','Neutral',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (28,'Iron Shield','Artifact','Common','Neutral',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (29,'Mercenary Captain','Troop','Common','Neutral',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (30,'Siege Catapult','Artifact','Rare','Neutral',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (31,'Dragon Egg','Artifact','Epic','Neutral',1);
INSERT INTO `cards` (`card_id`, `name`, `card_type`, `rarity`, `faction`, `is_active`) VALUES (32,'Old Golem Prototype','Troop','Rare','Neutral',1);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (1,1,1,2,1);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (2,1,3,3,3);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (3,1,4,5,0);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (4,1,5,4,5);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (5,1,3,0,6);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (6,1,5,12,10);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (6,2,7,7,7);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (7,1,2,1,4);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (8,1,5,4,0);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (9,1,3,3,2);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (10,1,4,3,5);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (10,2,4,4,5);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (11,1,4,0,7);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (12,1,8,8,10);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (13,1,3,2,5);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (13,2,3,3,5);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (14,1,3,3,0);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (14,3,4,3,0);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (15,1,1,1,2);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (16,1,5,4,7);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (17,1,5,0,9);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (17,3,6,0,7);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (18,1,9,9,12);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (18,3,9,7,10);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (19,1,2,3,1);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (20,1,2,2,0);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (21,1,1,1,1);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (22,1,4,6,2);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (22,3,4,6,3);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (23,1,3,0,5);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (24,1,7,8,6);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (25,1,1,1,2);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (26,1,2,2,2);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (27,1,2,0,0);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (28,1,2,0,4);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (29,1,4,4,4);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (30,1,6,5,4);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (31,1,5,0,3);
INSERT INTO `card_versions` (`card_id`, `version_id`, `mana_cost`, `attack_power`, `health`) VALUES (32,1,6,5,6);
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,1,1,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,2,6,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,3,4,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,4,6,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,5,6,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,6,6,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,7,3,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,8,3,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,9,2,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,10,2,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,11,2,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,12,3,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,13,2,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,14,3,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,15,2,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,16,3,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,17,1,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,19,1,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,20,6,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,21,2,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,22,3,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,23,3,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,24,1,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,25,1,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,26,2,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,27,1,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,28,3,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,29,1,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (2,30,2,'2026-10-02 18:12:54');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,1,1,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,2,3,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,3,2,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,4,1,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,6,1,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,7,1,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,8,1,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,9,2,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,13,1,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,14,1,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,15,2,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,19,3,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,20,2,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,21,2,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,23,2,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,25,1,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,26,2,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,27,1,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,28,1,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,29,1,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (3,31,1,'2026-10-03 18:11:38');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,1,2,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,2,1,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,3,3,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,5,1,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,7,1,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,8,1,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,9,2,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,10,2,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,11,1,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,12,1,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,13,3,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,14,2,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,15,2,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,16,1,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,17,3,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,18,1,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,19,1,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,20,2,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,21,1,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,22,2,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,24,1,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,25,2,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,26,2,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,27,1,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,28,1,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,29,2,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (4,31,2,'2026-10-04 18:35:36');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,1,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,2,3,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,3,2,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,4,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,7,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,8,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,9,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,13,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,14,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,15,2,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,17,3,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,19,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,20,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,21,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,22,2,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,24,2,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,25,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,26,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,27,2,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,28,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,29,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,31,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (5,32,1,'2026-10-05 18:30:21');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,1,1,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,2,2,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,3,1,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,5,1,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,6,1,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,7,2,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,8,2,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,9,1,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,11,1,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,13,1,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,14,1,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,15,2,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,17,1,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,19,1,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,20,1,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,21,1,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,23,2,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,24,1,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,25,2,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,26,2,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,27,3,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,28,1,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (6,29,1,'2026-10-06 18:45:17');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,1,1,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,2,2,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,3,2,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,6,1,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,7,1,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,8,2,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,9,3,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,11,1,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,12,1,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,13,2,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,14,2,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,15,3,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,19,2,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,20,1,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,21,1,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,22,1,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,23,2,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,25,2,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,26,3,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,27,2,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,28,2,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,29,2,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,31,1,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (7,32,1,'2026-10-07 18:39:57');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,1,1,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,2,2,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,3,3,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,5,1,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,6,1,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,7,2,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,8,1,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,9,2,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,11,3,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,12,1,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,13,5,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,14,3,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,15,1,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,16,2,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,18,1,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,19,2,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,20,2,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,21,4,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,23,1,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,25,1,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,26,1,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,27,1,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,28,1,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,29,1,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,31,2,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (8,32,2,'2026-10-08 18:17:40');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,1,1,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,2,3,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,3,1,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,7,2,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,8,2,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,9,2,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,10,1,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,11,3,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,13,2,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,14,1,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,15,1,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,19,3,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,20,1,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,21,1,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,24,1,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,25,2,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,26,2,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,27,1,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,28,1,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (9,29,1,'2026-10-09 18:05:00');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,1,3,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,2,4,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,3,2,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,7,1,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,8,2,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,9,1,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,11,2,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,13,2,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,14,3,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,15,3,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,16,1,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,19,1,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,20,4,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,21,2,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,22,2,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,23,1,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,24,1,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,25,1,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,26,1,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,27,4,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,28,1,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,29,1,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,30,1,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,31,1,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (10,32,2,'2026-10-10 18:16:19');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,1,1,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,2,2,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,3,1,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,5,2,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,7,3,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,8,1,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,9,1,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,13,3,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,14,2,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,15,2,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,17,1,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,19,1,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,20,4,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,21,3,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,24,2,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,25,2,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,26,2,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,27,4,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,28,1,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,29,1,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,30,1,'2026-10-11 18:38:07');
INSERT INTO `player_cards` (`player_id`, `card_id`, `card_level`, `unlocked_at`) VALUES (11,32,1,'2026-10-11 18:38:07');
INSERT INTO `decks` (`deck_id`, `player_id`, `hero_id`, `deck_name`, `created_at`) VALUES (1,2,1,'Burn Rush','2026-10-03 18:12:54');
INSERT INTO `decks` (`deck_id`, `player_id`, `hero_id`, `deck_name`, `created_at`) VALUES (2,2,7,'Night Ambush','2026-10-03 18:12:54');
INSERT INTO `decks` (`deck_id`, `player_id`, `hero_id`, `deck_name`, `created_at`) VALUES (3,3,3,'Tidal Control','2026-10-04 18:11:38');
INSERT INTO `decks` (`deck_id`, `player_id`, `hero_id`, `deck_name`, `created_at`) VALUES (4,4,5,'Stone Fortress','2026-10-05 18:35:36');
INSERT INTO `decks` (`deck_id`, `player_id`, `hero_id`, `deck_name`, `created_at`) VALUES (5,4,3,'Tidal Control','2026-10-05 18:35:36');
INSERT INTO `decks` (`deck_id`, `player_id`, `hero_id`, `deck_name`, `created_at`) VALUES (6,5,7,'Night Ambush','2026-10-06 18:30:21');
INSERT INTO `decks` (`deck_id`, `player_id`, `hero_id`, `deck_name`, `created_at`) VALUES (7,6,1,'Burn Rush','2026-10-07 18:45:17');
INSERT INTO `decks` (`deck_id`, `player_id`, `hero_id`, `deck_name`, `created_at`) VALUES (8,7,3,'Tidal Control','2026-10-08 18:39:57');
INSERT INTO `decks` (`deck_id`, `player_id`, `hero_id`, `deck_name`, `created_at`) VALUES (9,8,7,'Night Ambush','2026-10-09 18:17:40');
INSERT INTO `decks` (`deck_id`, `player_id`, `hero_id`, `deck_name`, `created_at`) VALUES (10,8,1,'Burn Rush','2026-10-09 18:17:40');
INSERT INTO `decks` (`deck_id`, `player_id`, `hero_id`, `deck_name`, `created_at`) VALUES (11,9,5,'Stone Fortress','2026-10-10 18:05:00');
INSERT INTO `decks` (`deck_id`, `player_id`, `hero_id`, `deck_name`, `created_at`) VALUES (12,9,6,'Grove Ramp','2026-10-10 18:05:00');
INSERT INTO `decks` (`deck_id`, `player_id`, `hero_id`, `deck_name`, `created_at`) VALUES (13,10,1,'Burn Rush','2026-10-11 18:16:19');
INSERT INTO `decks` (`deck_id`, `player_id`, `hero_id`, `deck_name`, `created_at`) VALUES (14,11,3,'Tidal Control','2026-10-12 18:38:07');
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (1,6,1);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (1,4,2);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (1,5,3);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (1,2,4);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (1,30,5);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (1,29,6);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (1,3,7);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (1,28,8);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (2,24,1);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (2,22,2);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (2,30,3);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (2,29,4);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (2,23,5);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (2,28,6);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (2,26,7);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (2,19,8);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (3,29,1);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (3,9,2);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (3,7,3);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (3,26,4);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (3,28,5);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (3,8,6);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (3,31,7);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (3,25,8);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (4,18,1);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (4,17,2);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (4,16,3);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (4,29,4);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (4,13,5);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (4,26,6);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (4,28,7);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (4,25,8);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (5,12,1);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (5,29,2);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (5,10,3);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (5,11,4);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (5,9,5);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (5,7,6);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (5,26,7);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (5,28,8);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (6,24,1);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (6,32,2);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (6,22,3);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (6,29,4);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (6,26,5);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (6,28,6);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (6,19,7);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (6,25,8);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (7,6,1);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (7,29,2);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (7,2,3);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (7,5,4);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (7,3,5);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (7,26,6);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (7,28,7);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (7,25,8);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (8,12,1);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (8,32,2);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (8,29,3);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (8,11,4);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (8,9,5);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (8,26,6);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (8,7,7);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (8,28,8);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (9,32,1);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (9,29,2);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (9,23,3);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (9,19,4);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (9,26,5);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (9,28,6);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (9,31,7);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (9,25,8);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (10,6,1);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (10,32,2);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (10,29,3);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (10,2,4);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (10,3,5);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (10,5,6);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (10,26,7);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (10,28,8);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (11,13,1);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (11,29,2);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (11,26,3);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (11,28,4);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (11,25,5);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (11,14,6);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (11,15,7);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (11,27,8);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (12,13,1);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (12,29,2);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (12,26,3);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (12,28,4);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (12,25,5);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (12,14,6);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (12,15,7);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (12,27,8);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (13,32,1);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (13,30,2);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (13,2,3);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (13,29,4);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (13,3,5);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (13,26,6);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (13,28,7);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (13,1,8);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (14,32,1);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (14,30,2);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (14,29,3);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (14,7,4);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (14,9,5);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (14,26,6);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (14,28,7);
INSERT INTO `deck_cards` (`deck_id`, `card_id`, `slot_number`) VALUES (14,8,8);
INSERT INTO `tournaments` (`tournament_id`, `name`, `status`, `total_rounds`, `current_round`, `created_by`, `created_at`) VALUES (1,'Autumn Cup','finished',3,3,1,'2026-10-10 09:02:56');
INSERT INTO `tournaments` (`tournament_id`, `name`, `status`, `total_rounds`, `current_round`, `created_by`, `created_at`) VALUES (2,'Halloween Clash','finished',3,3,1,'2026-10-30 09:42:57');
INSERT INTO `tournaments` (`tournament_id`, `name`, `status`, `total_rounds`, `current_round`, `created_by`, `created_at`) VALUES (3,'Winter League','running',3,2,1,'2026-11-17 09:58:23');
INSERT INTO `tournaments` (`tournament_id`, `name`, `status`, `total_rounds`, `current_round`, `created_by`, `created_at`) VALUES (4,'December Open','registration',4,0,1,'2026-11-28 09:11:23');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (1,2,1,'2026-10-11 12:32:39');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (1,3,3,'2026-10-11 12:39:11');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (1,4,4,'2026-10-11 12:45:40');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (1,5,6,'2026-10-11 12:32:33');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (1,6,7,'2026-10-11 12:04:48');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (1,7,8,'2026-10-11 12:59:18');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (1,8,9,'2026-10-11 12:08:09');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (1,9,11,'2026-10-11 12:32:20');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (2,2,1,'2026-10-31 12:35:49');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (2,3,3,'2026-10-31 12:09:39');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (2,4,4,'2026-10-31 12:16:03');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (2,5,6,'2026-10-31 12:27:04');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (2,6,7,'2026-10-31 12:33:55');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (2,7,8,'2026-10-31 12:38:41');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (2,10,13,'2026-10-31 12:26:38');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (2,11,14,'2026-10-31 12:16:47');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (3,2,1,'2026-11-18 12:17:21');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (3,3,3,'2026-11-18 12:58:16');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (3,4,4,'2026-11-18 12:06:39');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (3,5,6,'2026-11-18 12:18:35');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (3,6,7,'2026-11-18 12:39:57');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (3,7,8,'2026-11-18 12:14:46');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (3,8,9,'2026-11-18 12:01:07');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (3,9,11,'2026-11-18 12:30:22');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (3,10,13,'2026-11-18 12:07:18');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (3,11,14,'2026-11-18 12:15:08');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (4,3,3,'2026-11-29 12:58:21');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (4,4,4,'2026-11-29 12:57:23');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (4,5,6,'2026-11-29 12:43:57');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (4,7,8,'2026-11-29 12:02:37');
INSERT INTO `tournament_players` (`tournament_id`, `player_id`, `deck_id`, `registered_at`) VALUES (4,11,14,'2026-11-29 12:13:02');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (1,'ranked',1,1,1,'confirmed',4,4,'2026-10-12 10:22:43','2026-10-12 20:37:04','2026-10-12 22:31:40');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (2,'ranked',1,1,1,'confirmed',3,9,'2026-10-12 10:22:43','2026-10-12 20:56:41','2026-10-12 22:31:16');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (3,'ranked',1,1,1,'confirmed',8,5,'2026-10-12 10:22:43','2026-10-12 20:57:01','2026-10-12 22:57:24');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (4,'ranked',1,1,1,'confirmed',2,6,'2026-10-12 10:22:43','2026-10-12 20:38:05','2026-10-12 22:04:38');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (5,'ranked',1,2,1,'confirmed',2,3,'2026-10-14 10:12:08','2026-10-14 20:44:53','2026-10-14 22:52:16');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (6,'ranked',1,2,1,'confirmed',8,4,'2026-10-14 10:12:08','2026-10-14 20:19:00','2026-10-14 22:24:49');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (7,'ranked',1,2,1,'confirmed',5,5,'2026-10-14 10:12:08','2026-10-14 20:05:12','2026-10-14 22:33:21');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (8,'ranked',1,2,1,'confirmed',7,7,'2026-10-14 10:12:08','2026-10-14 20:58:11','2026-10-14 22:40:08');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (9,'ranked',1,3,1,'confirmed',2,8,'2026-10-16 10:06:59','2026-10-16 20:23:21','2026-10-16 22:20:06');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (10,'ranked',1,3,1,'confirmed',7,7,'2026-10-16 10:06:59','2026-10-16 20:44:37','2026-10-16 22:20:58');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (11,'ranked',1,3,1,'confirmed',4,4,'2026-10-16 10:06:59','2026-10-16 20:37:03','2026-10-16 22:02:51');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (12,'ranked',1,3,1,'confirmed',6,9,'2026-10-16 10:06:59','2026-10-16 20:16:12','2026-10-16 22:02:51');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (13,'casual',NULL,NULL,1,'confirmed',10,11,'2026-10-17 17:44:48','2026-10-17 19:40:39','2026-10-17 21:14:10');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (14,'casual',NULL,NULL,1,'confirmed',2,2,'2026-10-18 17:54:28','2026-10-18 19:42:56','2026-10-18 21:03:16');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (15,'casual',NULL,NULL,1,'confirmed',7,7,'2026-10-19 17:18:39','2026-10-19 19:00:16','2026-10-19 21:45:34');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (16,'casual',NULL,NULL,1,'confirmed',4,9,'2026-10-20 17:39:42','2026-10-20 19:10:20','2026-10-20 21:01:34');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (17,'casual',NULL,NULL,1,'confirmed',8,5,'2026-10-21 17:17:23','2026-10-21 19:47:44','2026-10-21 21:27:56');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (18,'casual',NULL,NULL,1,'confirmed',2,2,'2026-10-22 17:50:43','2026-10-22 19:12:02','2026-10-22 21:27:05');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (19,'casual',NULL,NULL,1,'confirmed',11,3,'2026-10-23 17:00:21','2026-10-23 19:23:58','2026-10-23 21:10:15');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (20,'casual',NULL,NULL,1,'confirmed',6,10,'2026-10-24 17:17:59','2026-10-24 19:35:44','2026-10-24 21:42:43');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (21,'casual',NULL,NULL,1,'cancelled',NULL,8,'2026-10-22 17:27:01','2026-10-22 19:07:55',NULL);
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (22,'casual',NULL,NULL,1,'cancelled',NULL,8,'2026-10-25 17:07:45','2026-10-25 19:47:30',NULL);
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (23,'ranked',2,1,2,'confirmed',2,2,'2026-11-01 10:55:48','2026-11-01 20:13:42','2026-11-01 22:56:12');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (24,'ranked',2,1,2,'confirmed',7,7,'2026-11-01 10:55:48','2026-11-01 20:53:54','2026-11-01 22:28:16');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (25,'ranked',2,1,2,'confirmed',11,3,'2026-11-01 10:55:48','2026-11-01 20:04:12','2026-11-01 22:27:12');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (26,'ranked',2,1,2,'confirmed',5,5,'2026-11-01 10:55:48','2026-11-01 20:55:36','2026-11-01 22:28:00');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (27,'ranked',2,2,2,'confirmed',2,7,'2026-11-02 10:21:31','2026-11-02 20:05:29','2026-11-02 22:25:21');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (28,'ranked',2,2,2,'confirmed',5,11,'2026-11-02 10:21:31','2026-11-02 20:17:46','2026-11-02 22:21:21');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (29,'ranked',2,2,2,'confirmed',4,4,'2026-11-02 10:21:31','2026-11-02 20:47:38','2026-11-02 22:57:03');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (30,'ranked',2,2,2,'confirmed',6,6,'2026-11-02 10:21:31','2026-11-02 20:58:22','2026-11-02 22:27:01');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (31,'ranked',2,3,2,'confirmed',2,5,'2026-11-03 10:57:30','2026-11-03 20:55:05','2026-11-03 22:14:47');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (32,'ranked',2,3,2,'confirmed',7,7,'2026-11-03 10:57:30','2026-11-03 20:57:36','2026-11-03 22:19:52');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (33,'ranked',2,3,2,'confirmed',6,6,'2026-11-03 10:57:30','2026-11-03 20:22:03','2026-11-03 22:34:47');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (34,'ranked',2,3,2,'confirmed',10,10,'2026-11-03 10:57:30','2026-11-03 20:57:52','2026-11-03 22:00:29');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (35,'casual',NULL,NULL,2,'confirmed',2,2,'2026-11-04 17:02:35','2026-11-04 19:03:22','2026-11-04 21:22:16');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (36,'casual',NULL,NULL,2,'confirmed',8,8,'2026-11-05 17:37:20','2026-11-05 19:19:28','2026-11-05 21:32:54');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (37,'casual',NULL,NULL,2,'confirmed',4,4,'2026-11-06 17:20:23','2026-11-06 19:45:29','2026-11-06 21:44:17');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (38,'casual',NULL,NULL,2,'confirmed',7,6,'2026-11-07 17:00:04','2026-11-07 19:27:27','2026-11-07 21:08:12');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (39,'casual',NULL,NULL,2,'confirmed',11,11,'2026-11-08 17:00:37','2026-11-08 19:23:48','2026-11-08 21:54:43');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (40,'casual',NULL,NULL,2,'confirmed',4,3,'2026-11-09 17:59:37','2026-11-09 19:30:25','2026-11-09 21:39:18');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (41,'casual',NULL,NULL,2,'confirmed',2,5,'2026-11-10 17:47:25','2026-11-10 19:15:28','2026-11-10 21:57:47');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (42,'casual',NULL,NULL,2,'confirmed',6,6,'2026-11-11 17:27:00','2026-11-11 19:51:32','2026-11-11 21:16:03');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (43,'ranked',3,1,3,'confirmed',2,7,'2026-11-19 10:54:46','2026-11-19 20:11:05','2026-11-19 22:25:46');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (44,'ranked',3,1,3,'confirmed',5,5,'2026-11-19 10:54:46','2026-11-19 20:48:54','2026-11-19 22:53:08');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (45,'ranked',3,1,3,'confirmed',4,6,'2026-11-19 10:54:46','2026-11-19 20:31:35','2026-11-19 22:31:47');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (46,'ranked',3,1,3,'confirmed',10,11,'2026-11-19 10:54:46','2026-11-19 20:46:53','2026-11-19 22:22:49');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (47,'ranked',3,1,3,'confirmed',9,3,'2026-11-19 10:54:46','2026-11-19 20:39:30','2026-11-19 22:58:44');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (48,'ranked',3,2,3,'confirmed',2,5,'2026-11-27 10:42:14','2026-11-27 20:40:32','2026-11-27 22:06:06');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (49,'ranked',3,2,3,'pending',4,10,'2026-11-27 10:42:14','2026-11-29 11:04:18',NULL);
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (50,'ranked',3,2,3,'disputed',7,7,'2026-11-27 10:42:14','2026-11-29 14:04:18',NULL);
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (51,'ranked',3,2,3,'scheduled',NULL,NULL,'2026-11-27 10:42:14',NULL,NULL);
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (52,'ranked',3,2,3,'pending',11,3,'2026-11-27 10:42:14','2026-11-28 09:04:18',NULL);
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (53,'casual',NULL,NULL,3,'confirmed',4,4,'2026-11-20 17:17:36','2026-11-20 19:41:08','2026-11-20 21:23:19');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (54,'casual',NULL,NULL,3,'confirmed',10,10,'2026-11-21 17:47:51','2026-11-21 19:55:55','2026-11-21 21:55:58');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (55,'casual',NULL,NULL,3,'confirmed',7,7,'2026-11-23 17:51:52','2026-11-23 19:03:49','2026-11-23 21:35:21');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (56,'casual',NULL,NULL,3,'confirmed',11,3,'2026-11-24 17:39:58','2026-11-24 19:55:52','2026-11-24 21:50:06');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (57,'casual',NULL,NULL,3,'confirmed',4,4,'2026-11-25 17:25:45','2026-11-25 19:25:24','2026-11-25 21:42:36');
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (58,'casual',NULL,NULL,3,'disputed',8,8,'2026-11-28 17:27:13','2026-11-28 19:02:48',NULL);
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (59,'casual',NULL,NULL,3,'challenged',NULL,NULL,'2026-11-29 14:04:18',NULL,NULL);
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (60,'casual',NULL,NULL,3,'pending',5,5,'2026-11-29 14:04:18','2026-11-29 14:04:18',NULL);
INSERT INTO `matches` (`match_id`, `match_type`, `tournament_id`, `round_no`, `version_id`, `status`, `winner_id`, `reported_by`, `created_at`, `reported_at`, `confirmed_at`) VALUES (61,'casual',NULL,NULL,3,'accepted',NULL,NULL,'2026-11-28 17:00:20',NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (1,4,1,4,5,1000,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (1,7,2,8,3,1000,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (2,3,1,3,3,1000,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (2,9,2,11,5,1000,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (3,5,2,6,7,1000,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (3,8,1,9,7,1000,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (4,2,1,1,1,1000,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (4,6,2,7,1,1000,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (5,2,1,1,1,1016,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (5,3,2,3,3,1016,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (6,4,2,4,5,1016,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (6,8,1,9,7,1016,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (7,5,1,6,7,984,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (7,9,2,11,5,984,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (8,6,1,7,1,984,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (8,7,2,8,3,984,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (9,2,1,1,1,1032,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (9,8,2,9,7,1032,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (10,5,2,6,7,1000,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (10,7,1,8,3,1000,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (11,3,1,3,3,1000,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (11,4,2,4,5,1000,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (12,6,1,7,1,968,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (12,9,2,11,5,968,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (13,10,1,13,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (13,11,2,14,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (14,2,1,1,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (14,6,2,7,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (15,3,1,3,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (15,7,2,8,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (16,4,1,4,5,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (16,9,2,11,5,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (17,5,2,6,7,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (17,8,1,9,7,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (18,2,2,1,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (18,10,1,13,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (19,3,2,3,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (19,11,1,14,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (20,6,1,7,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (20,10,2,13,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (21,4,2,4,5,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (21,8,1,9,7,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (22,8,1,9,7,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (22,9,2,11,5,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (23,2,1,1,1,1048,15);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (23,4,2,4,5,1016,-15);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (24,7,1,8,3,1016,15);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (24,10,2,13,1,1000,-15);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (25,3,2,3,3,984,-15);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (25,11,1,14,3,1000,15);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (26,5,1,6,7,984,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (26,6,2,7,1,984,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (27,2,1,1,1,1063,15);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (27,7,2,8,3,1031,-15);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (28,5,2,6,7,1000,17);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (28,11,1,14,3,1015,-17);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (29,4,1,4,5,1001,15);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (29,10,2,13,1,985,-15);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (30,3,1,3,3,969,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (30,6,2,7,1,968,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (31,2,1,1,1,1078,13);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (31,5,2,6,7,1017,-13);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (32,4,2,4,5,1016,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (32,7,1,8,3,1016,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (33,6,2,7,1,984,17);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (33,11,1,14,3,998,-17);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (34,3,2,3,3,953,-15);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (34,10,1,13,1,970,15);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (35,2,1,1,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (35,3,2,3,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (36,8,2,9,7,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (36,9,1,11,5,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (37,4,1,4,5,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (37,5,2,6,7,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (38,6,2,7,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (38,7,1,8,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (39,10,2,13,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (39,11,1,14,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (40,3,1,3,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (40,4,2,4,5,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (41,2,2,1,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (41,5,1,6,7,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (42,6,1,7,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (42,9,2,11,5,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (43,2,1,1,1,1091,13);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (43,7,2,8,3,1032,-13);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (44,5,2,6,7,1004,17);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (44,8,1,9,7,1016,-17);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (45,4,2,4,5,1000,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (45,6,1,7,1,1001,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (46,10,1,13,1,985,16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (46,11,2,14,3,981,-16);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (47,3,2,3,3,938,-15);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (47,9,1,11,5,952,15);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (48,2,1,1,1,1104,12);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (48,5,2,6,7,1021,-12);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (49,4,1,4,5,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (49,10,2,13,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (50,7,2,8,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (50,9,1,11,5,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (51,6,2,7,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (51,8,1,9,7,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (52,3,2,3,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (52,11,1,14,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (53,4,1,4,5,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (53,6,2,7,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (54,5,2,6,7,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (54,10,1,13,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (55,7,2,8,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (55,9,1,11,5,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (56,3,1,3,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (56,11,2,14,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (57,2,1,1,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (57,4,2,4,5,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (58,8,1,9,7,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (58,10,2,13,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (59,2,2,NULL,NULL,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (59,3,1,3,3,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (60,2,2,1,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (60,5,1,6,7,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (61,2,1,1,1,NULL,NULL);
INSERT INTO `match_participants` (`match_id`, `player_id`, `slot`, `deck_id`, `hero_id`, `rating_before`, `rating_change`) VALUES (61,9,2,11,5,NULL,NULL);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,4,13,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,4,16,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,4,17,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,4,18,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,4,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,4,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,4,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,4,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,7,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,7,9,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,7,11,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,7,12,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,7,26,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,7,28,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,7,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (1,7,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,3,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,3,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,3,9,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,3,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,3,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,3,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,3,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,3,31,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,9,13,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,9,14,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,9,15,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,9,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,9,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,9,27,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,9,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (2,9,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,5,19,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,5,22,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,5,24,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,5,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,5,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,5,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,5,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,5,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,8,19,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,8,23,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,8,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,8,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,8,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,8,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,8,31,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (3,8,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,2,2,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,2,3,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,2,4,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,2,5,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,2,6,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,2,28,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,2,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,2,30,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,6,2,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,6,3,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,6,5,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,6,6,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,6,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,6,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,6,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (4,6,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,2,2,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,2,3,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,2,4,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,2,5,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,2,6,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,2,28,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,2,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,2,30,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,3,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,3,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,3,9,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,3,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,3,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,3,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,3,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (5,3,31,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,4,13,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,4,16,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,4,17,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,4,18,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,4,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,4,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,4,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,4,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,8,19,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,8,23,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,8,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,8,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,8,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,8,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,8,31,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (6,8,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,5,19,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,5,22,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,5,24,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,5,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,5,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,5,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,5,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,5,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,9,13,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,9,14,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,9,15,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,9,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,9,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,9,27,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,9,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (7,9,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,6,2,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,6,3,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,6,5,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,6,6,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,6,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,6,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,6,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,6,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,7,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,7,9,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,7,11,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,7,12,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,7,26,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,7,28,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,7,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (8,7,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,2,2,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,2,3,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,2,4,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,2,5,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,2,6,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,2,28,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,2,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,2,30,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,8,19,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,8,23,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,8,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,8,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,8,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,8,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,8,31,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (9,8,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,5,19,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,5,22,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,5,24,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,5,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,5,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,5,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,5,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,5,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,7,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,7,9,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,7,11,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,7,12,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,7,26,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,7,28,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,7,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (10,7,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,3,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,3,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,3,9,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,3,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,3,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,3,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,3,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,3,31,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,4,13,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,4,16,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,4,17,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,4,18,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,4,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,4,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,4,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (11,4,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,6,2,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,6,3,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,6,5,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,6,6,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,6,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,6,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,6,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,6,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,9,13,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,9,14,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,9,15,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,9,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,9,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,9,27,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,9,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (12,9,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,10,1,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,10,2,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,10,3,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,10,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,10,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,10,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,10,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,10,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,11,7,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,11,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,11,9,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,11,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,11,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,11,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,11,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (13,11,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,2,2,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,2,3,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,2,4,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,2,5,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,2,6,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,2,28,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,2,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,2,30,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,6,2,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,6,3,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,6,5,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,6,6,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,6,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,6,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,6,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (14,6,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,3,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,3,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,3,9,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,3,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,3,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,3,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,3,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,3,31,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,7,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,7,9,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,7,11,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,7,12,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,7,26,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,7,28,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,7,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (15,7,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,4,13,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,4,16,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,4,17,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,4,18,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,4,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,4,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,4,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,4,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,9,13,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,9,14,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,9,15,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,9,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,9,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,9,27,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,9,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (16,9,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,5,19,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,5,22,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,5,24,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,5,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,5,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,5,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,5,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,5,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,8,19,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,8,23,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,8,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,8,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,8,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,8,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,8,31,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (17,8,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,2,2,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,2,3,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,2,4,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,2,5,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,2,6,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,2,28,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,2,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,2,30,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,10,1,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,10,2,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,10,3,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,10,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,10,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,10,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,10,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (18,10,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,3,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,3,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,3,9,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,3,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,3,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,3,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,3,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,3,31,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,11,7,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,11,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,11,9,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,11,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,11,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,11,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,11,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (19,11,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,6,2,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,6,3,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,6,5,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,6,6,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,6,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,6,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,6,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,6,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,10,1,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,10,2,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,10,3,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,10,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,10,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,10,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,10,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (20,10,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,2,2,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,2,3,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,2,4,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,2,5,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,2,6,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,2,28,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,2,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,2,30,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,4,13,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,4,16,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,4,17,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,4,18,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,4,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,4,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,4,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (23,4,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,7,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,7,9,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,7,11,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,7,12,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,7,26,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,7,28,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,7,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,7,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,10,1,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,10,2,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,10,3,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,10,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,10,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,10,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,10,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (24,10,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,3,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,3,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,3,9,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,3,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,3,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,3,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,3,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,3,31,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,11,7,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,11,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,11,9,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,11,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,11,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,11,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,11,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (25,11,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,5,19,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,5,22,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,5,24,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,5,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,5,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,5,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,5,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,5,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,6,2,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,6,3,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,6,5,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,6,6,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,6,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,6,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,6,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (26,6,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,2,2,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,2,3,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,2,4,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,2,5,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,2,6,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,2,28,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,2,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,2,30,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,7,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,7,9,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,7,11,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,7,12,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,7,26,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,7,28,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,7,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (27,7,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,5,19,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,5,22,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,5,24,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,5,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,5,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,5,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,5,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,5,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,11,7,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,11,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,11,9,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,11,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,11,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,11,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,11,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (28,11,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,4,13,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,4,16,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,4,17,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,4,18,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,4,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,4,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,4,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,4,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,10,1,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,10,2,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,10,3,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,10,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,10,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,10,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,10,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (29,10,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,3,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,3,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,3,9,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,3,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,3,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,3,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,3,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,3,31,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,6,2,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,6,3,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,6,5,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,6,6,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,6,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,6,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,6,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (30,6,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,2,2,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,2,3,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,2,4,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,2,5,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,2,6,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,2,28,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,2,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,2,30,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,5,19,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,5,22,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,5,24,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,5,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,5,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,5,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,5,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (31,5,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,4,13,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,4,16,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,4,17,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,4,18,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,4,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,4,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,4,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,4,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,7,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,7,9,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,7,11,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,7,12,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,7,26,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,7,28,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,7,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (32,7,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,6,2,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,6,3,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,6,5,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,6,6,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,6,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,6,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,6,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,6,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,11,7,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,11,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,11,9,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,11,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,11,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,11,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,11,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (33,11,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,3,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,3,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,3,9,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,3,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,3,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,3,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,3,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,3,31,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,10,1,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,10,2,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,10,3,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,10,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,10,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,10,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,10,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (34,10,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,2,2,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,2,3,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,2,4,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,2,5,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,2,6,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,2,28,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,2,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,2,30,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,3,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,3,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,3,9,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,3,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,3,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,3,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,3,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (35,3,31,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,8,19,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,8,23,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,8,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,8,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,8,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,8,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,8,31,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,8,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,9,13,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,9,14,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,9,15,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,9,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,9,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,9,27,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,9,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (36,9,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,4,13,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,4,16,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,4,17,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,4,18,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,4,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,4,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,4,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,4,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,5,19,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,5,22,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,5,24,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,5,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,5,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,5,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,5,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (37,5,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,6,2,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,6,3,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,6,5,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,6,6,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,6,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,6,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,6,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,6,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,7,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,7,9,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,7,11,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,7,12,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,7,26,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,7,28,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,7,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (38,7,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,10,1,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,10,2,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,10,3,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,10,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,10,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,10,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,10,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,10,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,11,7,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,11,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,11,9,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,11,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,11,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,11,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,11,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (39,11,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,3,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,3,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,3,9,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,3,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,3,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,3,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,3,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,3,31,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,4,13,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,4,16,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,4,17,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,4,18,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,4,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,4,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,4,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (40,4,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,2,2,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,2,3,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,2,4,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,2,5,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,2,6,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,2,28,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,2,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,2,30,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,5,19,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,5,22,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,5,24,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,5,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,5,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,5,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,5,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (41,5,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,6,2,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,6,3,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,6,5,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,6,6,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,6,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,6,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,6,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,6,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,9,13,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,9,14,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,9,15,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,9,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,9,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,9,27,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,9,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (42,9,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,2,2,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,2,3,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,2,4,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,2,5,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,2,6,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,2,28,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,2,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,2,30,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,7,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,7,9,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,7,11,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,7,12,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,7,26,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,7,28,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,7,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (43,7,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,5,19,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,5,22,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,5,24,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,5,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,5,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,5,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,5,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,5,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,8,19,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,8,23,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,8,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,8,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,8,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,8,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,8,31,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (44,8,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,4,13,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,4,16,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,4,17,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,4,18,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,4,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,4,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,4,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,4,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,6,2,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,6,3,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,6,5,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,6,6,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,6,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,6,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,6,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (45,6,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,10,1,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,10,2,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,10,3,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,10,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,10,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,10,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,10,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,10,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,11,7,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,11,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,11,9,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,11,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,11,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,11,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,11,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (46,11,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,3,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,3,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,3,9,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,3,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,3,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,3,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,3,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,3,31,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,9,13,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,9,14,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,9,15,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,9,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,9,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,9,27,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,9,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (47,9,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,2,2,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,2,3,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,2,4,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,2,5,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,2,6,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,2,28,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,2,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,2,30,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,5,19,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,5,22,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,5,24,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,5,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,5,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,5,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,5,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (48,5,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,4,13,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,4,16,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,4,17,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,4,18,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,4,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,4,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,4,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,4,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,10,1,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,10,2,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,10,3,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,10,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,10,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,10,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,10,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (49,10,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,7,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,7,9,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,7,11,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,7,12,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,7,26,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,7,28,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,7,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,7,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,9,13,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,9,14,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,9,15,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,9,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,9,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,9,27,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,9,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (50,9,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,3,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,3,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,3,9,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,3,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,3,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,3,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,3,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,3,31,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,11,7,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,11,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,11,9,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,11,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,11,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,11,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,11,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (52,11,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,4,13,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,4,16,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,4,17,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,4,18,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,4,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,4,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,4,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,4,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,6,2,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,6,3,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,6,5,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,6,6,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,6,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,6,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,6,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (53,6,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,5,19,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,5,22,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,5,24,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,5,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,5,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,5,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,5,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,5,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,10,1,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,10,2,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,10,3,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,10,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,10,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,10,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,10,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (54,10,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,7,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,7,9,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,7,11,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,7,12,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,7,26,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,7,28,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,7,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,7,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,9,13,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,9,14,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,9,15,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,9,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,9,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,9,27,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,9,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (55,9,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,3,7,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,3,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,3,9,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,3,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,3,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,3,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,3,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,3,31,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,11,7,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,11,8,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,11,9,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,11,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,11,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,11,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,11,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (56,11,32,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,2,2,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,2,3,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,2,4,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,2,5,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,2,6,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,2,28,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,2,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,2,30,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,4,13,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,4,16,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,4,17,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,4,18,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,4,25,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,4,26,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,4,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (57,4,29,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,8,19,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,8,23,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,8,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,8,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,8,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,8,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,8,31,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,8,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,10,1,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,10,2,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,10,3,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,10,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,10,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,10,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,10,30,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (58,10,32,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,2,2,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,2,3,4);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,2,4,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,2,5,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,2,6,6);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,2,28,3);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,2,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,2,30,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,5,19,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,5,22,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,5,24,2);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,5,25,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,5,26,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,5,28,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,5,29,1);
INSERT INTO `match_deck_cards` (`match_id`, `player_id`, `card_id`, `card_level`) VALUES (60,5,32,1);
SET FOREIGN_KEY_CHECKS = 1;

-- Move all dates so that the data looks recent on the day of import
SET @shift = TIMESTAMPDIFF(SECOND, '2026-11-29 15:04:19', NOW());
UPDATE players SET created_at = created_at + INTERVAL @shift SECOND WHERE created_at IS NOT NULL;
UPDATE balance_versions SET published_at = published_at + INTERVAL @shift SECOND WHERE published_at IS NOT NULL;
UPDATE player_cards SET unlocked_at = unlocked_at + INTERVAL @shift SECOND WHERE unlocked_at IS NOT NULL;
UPDATE decks SET created_at = created_at + INTERVAL @shift SECOND WHERE created_at IS NOT NULL;
UPDATE tournaments SET created_at = created_at + INTERVAL @shift SECOND WHERE created_at IS NOT NULL;
UPDATE tournament_players SET registered_at = registered_at + INTERVAL @shift SECOND WHERE registered_at IS NOT NULL;
UPDATE matches SET created_at = created_at + INTERVAL @shift SECOND WHERE created_at IS NOT NULL;
UPDATE matches SET reported_at = reported_at + INTERVAL @shift SECOND WHERE reported_at IS NOT NULL;
UPDATE matches SET confirmed_at = confirmed_at + INTERVAL @shift SECOND WHERE confirmed_at IS NOT NULL;
