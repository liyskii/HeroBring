# Functional Dependencies and Normalization

All 13 tables are in **3NF** (and in BCNF: in every non-trivial FD the left side is a candidate key).

## 1. Starting point: one wide "match log" relation

A naive design stores everything about a match in one table:

```
MatchLog(match_id, played_at, player_username, player_email, player_rating,
         deck_name, hero_name, hero_faction, card_name, card_rarity,
         card_faction, mana_cost, attack_power, health, card_level, winner)
```

Problems:

| Anomaly | Example |
|---|---|
| Update | Changing *Inferno Drake* attack from 9 to 7 must update every row that ever used it, and it also rewrites old matches. |
| Insert | A new card cannot be stored until somebody plays it in a match. |
| Delete | Deleting the only match of a player deletes the player's email and rating. |
| Redundancy | The player's email is repeated 8 times per match (once per card). |

## 2. Functional dependencies

| # | Functional dependency | Table after decomposition |
|---|---|---|
| FD1 | player_id → username, email, password_hash, role, rating | players |
| FD2 | username → player_id; email → player_id (candidate keys) | players |
| FD3 | hero_id → name, faction, passive_ability | heroes |
| FD4 | card_id → name, card_type, rarity, faction, is_active | cards |
| FD5 | (card_id, version_id) → mana_cost, attack_power, health | card_versions |
| FD6 | version_id → version_name, notes, published_by, published_at | balance_versions |
| FD7 | (player_id, card_id) → card_level, unlocked_at | player_cards |
| FD8 | deck_id → player_id, hero_id, deck_name, created_at | decks |
| FD9 | (player_id, deck_name) → deck_id (candidate key) | decks |
| FD10 | (deck_id, card_id) → slot_number; (deck_id, slot_number) → card_id | deck_cards |
| FD11 | tournament_id → name, status, total_rounds, current_round, created_by | tournaments |
| FD12 | (tournament_id, player_id) → deck_id, registered_at | tournament_players |
| FD13 | match_id → match_type, tournament_id, round_no, version_id, status, winner_id, reported_by, dates | matches |
| FD14 | (match_id, player_id) → slot, deck_id, hero_id, rating_before, rating_change | match_participants |
| FD15 | (match_id, slot) → player_id (candidate key) | match_participants |
| FD16 | (match_id, player_id, card_id) → card_level | match_deck_cards |

## 3. Normal forms step by step

**1NF.** All attributes are atomic: a deck is not stored as a list "card1, card2, …"; every card of a deck is one row of `deck_cards`, every participant is one row of `match_participants`.

**2NF.** No partial dependencies on a composite key.
In `MatchLog` the key would be (match_id, player_id, card_id), but `card_name` depends only on `card_id` and `player_email` only on `player_id`. These attributes were moved to `cards` and `players`.
In `card_versions` the stats depend on the whole key (card_id, version_id), not on card_id alone, because the same card has different stats in different versions.

**3NF.** No transitive dependencies.
`deck_id → hero_id → hero_faction`: the faction is stored only in `heroes`, not in `decks`.
`match_id → version_id → version_name`: the version name is stored only in `balance_versions`.
Card stats are not copied into match records; they are found through `matches.version_id` and `card_versions`.

**BCNF.** Every determinant is a candidate key: e.g. in `deck_cards` both (deck_id, card_id) and (deck_id, slot_number) are keys (PRIMARY KEY + UNIQUE).

## 4. Deliberately stored history (not redundancy)

| Column | Why it is not a 3NF violation |
|---|---|
| `match_participants.rating_before`, `rating_change` | Fact of that match. The current `players.rating` changes later, so it cannot be derived again. |
| `match_participants.hero_id` | A deck's hero can be changed or the deck deleted after the match. |
| `match_deck_cards.card_level` | The player upgrades cards later; the match must show the level actually played. |
| `matches.version_id` | Fixes which balance version (card stats) the match was played with. |

## 5. Integrity rules in the schema

* **PRIMARY KEY / UNIQUE:** no duplicate cards in a deck, one deck name per player, one registration per tournament, exactly two slots per match.
* **FOREIGN KEY with chosen actions:** `ON DELETE CASCADE` only for dependent rows (deck → deck_cards, match → participants); `RESTRICT` for history (cards, heroes, players in matches); `SET NULL` for a deleted deck in old matches.
* **Composite FK:** `matches(match_id, winner_id) → match_participants(match_id, player_id)`, so the winner must be one of the two players.
* **CHECK:** mana cost 1–10, levels 1–15, rating ≥ 0, ranked ⇔ tournament round, result present ⇔ status pending/confirmed/disputed.
* **Transactions:** deck edits, result reporting with deck snapshot, rating update, round generation; rows are locked with `SELECT … FOR UPDATE`.
