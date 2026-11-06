# Database design

MySQL 8 / MariaDB, InnoDB, 23 tables, 14 views, 21 triggers, 4 functions,
5 procedures. Full DDL: `database/schema.sql`.

## Entities

| Area | Tables |
|------|--------|
| Reference | `Rarities`, `GameModes` |
| Accounts | `Users`, `Sessions` |
| Catalog | `Cards`, `BalancePatches`, `CardVersions` |
| Collections | `PlayerCards`, `Decks`, `DeckCards` |
| Communities | `Communities`, `CommunityMembers`, `Venues` |
| Tournaments | `Tournaments`, `TournamentParticipants`, `TournamentDeckCards`, `TournamentRounds`, `TournamentSeries` |
| Games | `Matches`, `MatchPlayers`, `MatchCards` |
| Rating | `RatingEvents` |
| API audit | `ApiSyncRuns` |

## Normalization (3NF / BCNF)

- `Rarities` holds `rarity → api_max_level, display_start_level`; keeping them
  in `Cards` would add the transitive dependency `card → rarity → max level`.
- Card stats depend on `(card_id, version_no)`, so they live in `CardVersions`,
  not `Cards`. A balance change inserts a new version; old games keep pointing
  at the version they were played with.
- v2 had `CardVersions.published_at`, which is determined by `patch_id`
  (`BalancePatches.published_at`). Removed.
- `Matches.match_type` was removed: it is fully determined by
  `series_id IS NOT NULL`. `Matches.result` was removed: a draw is
  `winner_position IS NULL`.
- Tournament games do not store `community_id` (it follows from
  series → tournament → community); a CHECK forbids it.
- A series score is **not stored**: `v_series_score` counts confirmed games,
  so the score can never disagree with the games.
- `MatchCards` is a deliberate snapshot of match-time facts (version, level),
  separate from the current `PlayerCards` / `DeckCards`.

**Documented exception:** `Users.current_rating` is a maintained aggregate of
the ledger (`1000 + SUM(RatingEvents.delta)`), kept for fast ranking. Only the
rating procedures write it, inside the same transaction as the ledger rows, and
two views check it (below).

## Elo

```
expected = 1 / (1 + 10^((R_opponent − R_player) / 400))
K        = 40 while the player has < 10 rated games, then 20
new      = round(R + K · (score − expected)),  score ∈ {1, 0.5, 0},  never below 100
```

Implemented in SQL (`fn_elo_expected`, `fn_elo_k`, `fn_elo_next`) and mirrored
in `src/lib/elo.js` for the “a win gives +7” preview (unit-tested to agree).

`RatingEvents` is an append-only ledger. Each row keeps `rating_before`,
`rating_after`, `delta` (generated column), the opponent's rating, the score,
the expected score and K. Kinds:

- `match` — from a confirmed game (one per player per game, UNIQUE);
- `reversal` — undoes a `match` event when the game is voided
  (`reverses_event_id`, UNIQUE so nothing is reversed twice);
- `adjustment` — manual correction by an admin with a note.

Voiding reverses the exact delta instead of recomputing all later games. Elo is
path-dependent, so this is an approximation, but it is the usual, auditable
choice: history is never rewritten.

## Transactions and concurrency

- `sp_rate_match(match, confirmer)` validates and rates one game. It does not
  open a transaction; the backend calls it inside its own transaction together
  with the tournament update (series winner, next series, round, final places),
  so a confirmed game and the bracket move together or not at all.
  `sp_confirm_match` wraps it with START TRANSACTION / COMMIT for manual use.
- The match row is locked first (`FOR UPDATE`), then both users **in ascending
  id order**, so two confirmations touching the same players cannot deadlock.
- `submission_key` (client UUID) makes a resubmitted form idempotent;
  `external_battle_key` (SHA-256 of battle time + sorted tags) stops the same
  API battle being imported from both players' battlelogs.

## Integrity rules

Declarative (PK / FK / UNIQUE / CHECK):

- composite FKs force tournament series players and winners to be registered
  participants of *that* tournament, and match cards to belong to a player of
  *that* match;
- `(series_id, game_no)`, `(tournament_id, round_number, bracket_pos)` and
  `(next_series_id, next_slot)` are unique;
- state/column agreement: `confirmed_at` only when confirmed, `voided_at` and
  `void_reason` together, `completed` series ⇔ winner set, Swiss ⇔
  `swiss_rounds`, API matches ⇔ `sync_id` and battle key, etc.

Triggers (rules that span rows or protect history):

- card versions, match snapshots and rating events are immutable;
  matches and match players are never deleted (void instead);
- a confirmed result cannot be edited; a voided match is final;
- a tournament game needs an open series, at most `best_of` standing games and
  one open game at a time; its players must be the series players;
- a player appears once per tournament round; a decided series keeps its winner;
- decks: `valid` only with 8 owned, active cards and at most one champion;
  a valid deck is locked;
- card levels never decrease.

Inside `sp_rate_match`: only the opponent, an organizer who is not playing, or
an admin may confirm; crowns must agree with the result; deck snapshots have 0
or 8 cards; tournament games cannot be draws.

Checks that must always return 0 rows (shown on the admin page):

- `v_rating_consistency` — `current_rating` equals `1000 + SUM(delta)`;
- `v_rating_chain_breaks` — each event starts where the previous one ended.

## Views

`v_player_games` (one row per player per confirmed game) is the base for
`v_player_stats`, `v_leaderboard`, `v_head_to_head` and
`v_community_leaderboard`. Tournaments: `v_series_score`,
`v_tournament_standings`. Cards: `v_card_current`, `v_card_version_winrate`,
`v_card_pairs`. Operations: `v_pending_confirmations`, `v_sync_failures`.

## Bugs fixed from the v2 draft

- `Matches.winner_id` had a composite FK to `MatchPlayers`, while a CHECK
  required `winner_id` for every win. Since the match row must exist before
  its players, **no win could ever be inserted** (error 1452). Replaced by
  `winner_position`.
- Ratings were a flat ±10; now Elo with a full ledger.
- Every game required 16 snapshot cards, which offline players rarely enter;
  snapshots are now optional (0 or 8 per player).
- `TournamentSeries.player1_id` was NOT NULL, so later bracket rounds could not
  exist before their players were known; series are now linked
  (`next_series_id`) and created up front.
