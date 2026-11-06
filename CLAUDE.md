# HeroBring — project context

University team project for the **Database Design** course (Inha University, ISE,
Prof. Humayun Kabir). Team "Merry DristMass": Yerassyl Murat (ER modeling, FKs,
integrity), Pak Nikita (backend, SQL, transactions), Li Andrey (frontend, deck
builder, demo), Li Vladislav (original idea, schema design, normalization).
The team communicates in Russian.

## Idea
Relational DB app for a hero-based card game, now based on **Clash Royale**:
card catalog, player collections, deck building and validation, versioned balance
updates, match history, ratings and analytics. **New direction:** friends and
communities organize **offline tournaments** (meet in person, play friendly
battles on phones), and the app keeps brackets, results and ratings.
Data is pulled from the **official Clash Royale API** (developer.clashroyale.com).

Why Clash Royale: the original proposal already matched it (8-card deck, at most
one hero = champion, resource cost = elixir, card levels, balance updates).

## Stack (from the proposal)
MySQL 8 (InnoDB) · Node.js + Express + mysql2 · HTML/CSS/JS + Bootstrap ·
MySQL Workbench · draw.io (Crow's Foot ER) · Git.

## Files
- `database/schema.sql`: schema v3 (23 tables, triggers, Elo procedures, views). Tested on MySQL 8.0.
- `docs/database.md`: design notes (normalization, Elo ledger, integrity rules, bugs fixed from v2).
- `docs/er.mmd`: ER diagram (Mermaid source).
- `src/`: Node.js + Express + mysql2 + EJS app; `scripts/`: db-reset, seed, sync.
- `docs/HeroBring_Project_Proposal.docx`: the original proposal.

## Game rules (project rules)
- Valid deck = exactly 8 distinct, owned, active cards, at most 1 champion.
- Drafts may be incomplete. A valid deck is locked: set it back to draft to edit.
- Rating: Elo, start 1000, K 40 for the first 10 rated games then 20, never below 100.
- A game counts after the opponent (or a non-playing organizer / admin) confirms it.
- Card versions, match snapshots and rating events are immutable.

## Schema overview
- Reference: `Rarities` (api_max_level, display_start_level → convert API level to
  game level: `display = api_level + display_start_level − 1`), `GameModes`.
- Users: `Users` (game_tag `#...`, tag_verified_at, current_rating maintained aggregate).
- API audit: `ApiSyncRuns` (cards/player/battlelog, http_status, counts, error).
- Catalog: `Cards` (api_card_id: 26xxxxxx troop / 27xxxxxx building / 28xxxxxx spell),
  `BalancePatches`, `CardVersions` (elixir, HP and damage entered by admin, since the API has no stats).
- Collections: `PlayerCards`, `Decks`, `DeckCards`.
- Community: `Communities`, `CommunityMembers`, `Venues`.
- Tournaments: `Tournaments` (format, best_of, level_cap, deck_lock),
  `TournamentParticipants`, `TournamentDeckCards`, `TournamentRounds`,
  `TournamentSeries` (composite FKs force players to be registered participants).
- Matches: `Matches` (source manual/api, unique `external_battle_key` = SHA-256 of
  battleTime + sorted tags, status pending/confirmed/disputed/voided),
  `MatchPlayers` (crowns, rating before/after), `MatchCards` (frozen version + level),
  `RatingEvents`.
- Procedure `sp_confirm_match(match_id, confirmed_by)`: single transaction, locks
  both users in id order, writes rating events, updates ratings.
- Views: v_card_current, v_player_performance, v_community_leaderboard,
  v_tournament_standings, v_card_version_winrate, v_card_pairs,
  v_rating_consistency (must return 0 rows), v_sync_failures.

## Clash Royale API notes
- Key from developer.clashroyale.com, tied to allowed IPs. A changing home IP breaks it;
  an alternative is the RoyaleAPI proxy (proxy.royaleapi.dev, check their docs for the IP).
- Header `Authorization: Bearer <token>`. Keep the token in backend `.env` only and
  add it to .gitignore.
- Encode `#` in tags as `%23`. Battlelog holds only ~25 recent battles, so import the
  same day.
- Import only battles where **both** tags belong to registered users.
- To verify a tag, ask the player to equip a given deck, then check `currentDeck`.
- Verify `Rarities.api_max_level` and card id ranges against a real `/v1/cards` response.

## Next steps
1. Verify card ids and `Rarities.api_max_level` against a real `/v1/cards` response (`npm run sync cards`).
2. Test the schema on MariaDB (XAMPP) as well.
3. Presentation: demo flow = report game -> confirm -> rating; start tournament -> report games -> bracket advances.
