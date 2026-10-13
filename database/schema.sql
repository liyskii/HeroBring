CREATE DATABASE IF NOT EXISTS herobring_db 
CHARACTER SET utf8mb4 
COLLATE utf8mb4_unicode_ci;

USE herobring_db;

-- 1. Players Entity
CREATE TABLE players (
    player_id INT AUTO_INCREMENT PRIMARY KEY,
    username VARCHAR(50) NOT NULL UNIQUE,
    email VARCHAR(100) NOT NULL UNIQUE,
    trophies INT DEFAULT 0 CHECK (trophies >= 0),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- 2. Heroes (Commanders) Entity
CREATE TABLE heroes (
    hero_id INT AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(50) NOT NULL UNIQUE,
    faction VARCHAR(30) NOT NULL,
    passive_ability VARCHAR(255) NOT NULL
);

-- 3. Cards Catalog Entity (Normalized to 3NF)
CREATE TABLE cards (
    card_id INT AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(50) NOT NULL UNIQUE,
    card_type ENUM('Troop', 'Spell', 'Artifact') NOT NULL,
    rarity ENUM('Common', 'Rare', 'Epic', 'Legendary') NOT NULL,
    faction VARCHAR(30) NOT NULL,
    mana_cost INT NOT NULL CHECK (mana_cost BETWEEN 1 AND 10),
    attack_power INT DEFAULT 0 CHECK (attack_power >= 0),
    health INT DEFAULT 0 CHECK (health >= 0)
);

-- 4. Player Cards Inventory (M:N between Players and Cards)
CREATE TABLE player_cards (
    player_id INT NOT NULL,
    card_id INT NOT NULL,
    card_level INT DEFAULT 1 CHECK (card_level BETWEEN 1 AND 15),
    unlocked_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (player_id, card_id),
    FOREIGN KEY (player_id) REFERENCES players(player_id) ON DELETE CASCADE,
    FOREIGN KEY (card_id) REFERENCES cards(card_id) ON DELETE CASCADE
);

-- 5. Decks Entity
CREATE TABLE decks (
    deck_id INT AUTO_INCREMENT PRIMARY KEY,
    player_id INT NOT NULL,
    hero_id INT NOT NULL,
    deck_name VARCHAR(50) NOT NULL,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (player_id) REFERENCES players(player_id) ON DELETE CASCADE,
    FOREIGN KEY (hero_id) REFERENCES heroes(hero_id) ON DELETE RESTRICT
);

-- 6. Deck Cards Composition (M:N between Decks and Cards, 8 cards per deck)
CREATE TABLE deck_cards (
    deck_id INT NOT NULL,
    card_id INT NOT NULL,
    slot_number INT NOT NULL CHECK (slot_number BETWEEN 1 AND 8),
    PRIMARY KEY (deck_id, card_id),
    UNIQUE (deck_id, slot_number),
    FOREIGN KEY (deck_id) REFERENCES decks(deck_id) ON DELETE CASCADE,
    FOREIGN KEY (card_id) REFERENCES cards(card_id) ON DELETE RESTRICT
);

-- 7. Matches History Entity
CREATE TABLE matches (
    match_id INT AUTO_INCREMENT PRIMARY KEY,
    player1_id INT NOT NULL,
    player2_id INT NOT NULL,
    winner_id INT NULL,
    p1_deck_id INT NOT NULL,
    p2_deck_id INT NOT NULL,
    played_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (player1_id) REFERENCES players(player_id) ON DELETE CASCADE,
    FOREIGN KEY (player2_id) REFERENCES players(player_id) ON DELETE CASCADE,
    FOREIGN KEY (winner_id) REFERENCES players(player_id) ON DELETE SET NULL,
    FOREIGN KEY (p1_deck_id) REFERENCES decks(deck_id) ON DELETE RESTRICT,
    FOREIGN KEY (p2_deck_id) REFERENCES decks(deck_id) ON DELETE RESTRICT
);