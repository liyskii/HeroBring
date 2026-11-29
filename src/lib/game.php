<?php
/*
 * Business logic: decks, matches, ratings, tournaments.
 * Every multi-row change runs inside one transaction (tx) and locks the
 * rows it changes with SELECT ... FOR UPDATE, so concurrent or repeated
 * submissions cannot corrupt the data.
 */
require_once __DIR__ . '/db.php';

function current_version(): int
{
    return (int) val('SELECT MAX(version_id) FROM balance_versions');
}

/* ======================= Decks ======================= */

/** List of rule violations for a deck (empty array = deck is valid). */
function deck_problems(int $deckId): array
{
    $d = one('SELECT * FROM v_deck_validity WHERE deck_id = ?', [$deckId]);
    if (!$d) return ['Deck not found.'];
    $p = [];
    if ($d['card_count'] != DECK_SIZE) $p[] = "Deck has {$d['card_count']} of " . DECK_SIZE . ' cards.';
    if ($d['not_owned'] > 0)           $p[] = "{$d['not_owned']} card(s) are not in the owner's collection.";
    if ($d['archived_cards'] > 0)      $p[] = "{$d['archived_cards']} card(s) are archived.";
    if ($d['wrong_faction'] > 0)       $p[] = "{$d['wrong_faction']} card(s) do not match the hero faction ({$d['hero_faction']}).";
    return $p;
}

/** Make sure the deck exists, belongs to the player and follows all rules. */
function assert_valid_deck(int $deckId, int $playerId): array
{
    $deck = one('SELECT * FROM decks WHERE deck_id = ? AND player_id = ?', [$deckId, $playerId]);
    if (!$deck) throw new RuleError('Choose one of your own decks.');
    $problems = deck_problems($deckId);
    if ($problems) throw new RuleError("Deck \"{$deck['deck_name']}\" is not valid: " . implode(' ', $problems));
    return $deck;
}

function create_deck(int $playerId, string $name, int $heroId): int
{
    if ($name === '') throw new RuleError('Deck name is required.');
    q('INSERT INTO decks (player_id, hero_id, deck_name) VALUES (?, ?, ?)', [$playerId, $heroId, $name]);
    return (int) db()->lastInsertId();
}

/**
 * A deck that is registered for an unfinished tournament, or chosen for a
 * match that has not been reported yet, must not change: the result is
 * saved from this deck, so an incomplete deck would block the match.
 * Returns the reason, or null when the deck may be edited.
 */
function deck_lock_reason(int $deckId): ?string
{
    $t = val("SELECT t.name FROM tournament_players tp JOIN tournaments t ON t.tournament_id = tp.tournament_id
              WHERE tp.deck_id = ? AND t.status <> 'finished' LIMIT 1", [$deckId]);
    if ($t) return "This deck is registered for the tournament \"$t\" and is locked until it ends.";
    $m = val("SELECT m.match_id FROM match_participants mp JOIN matches m ON m.match_id = mp.match_id
              WHERE mp.deck_id = ? AND m.status IN ('challenged','accepted','scheduled') LIMIT 1", [$deckId]);
    if ($m) return "This deck is used in match #$m, which has no result yet. It is locked until the result is reported.";
    return null;
}

function assert_deck_editable(int $deckId): void
{
    $reason = deck_lock_reason($deckId);
    if ($reason) throw new RuleError($reason);
}

function add_card_to_deck(int $deckId, int $playerId, int $cardId): void
{
    tx(function () use ($deckId, $playerId, $cardId) {
        $deck = one('SELECT d.*, h.faction FROM decks d JOIN heroes h ON h.hero_id = d.hero_id
                     WHERE d.deck_id = ? AND d.player_id = ? FOR UPDATE', [$deckId, $playerId]);
        if (!$deck) throw new RuleError('Deck not found.');
        assert_deck_editable($deckId);
        $card = one('SELECT c.* FROM cards c JOIN player_cards pc ON pc.card_id = c.card_id
                     WHERE c.card_id = ? AND pc.player_id = ?', [$cardId, $playerId]);
        if (!$card)                 throw new RuleError('You do not own this card.');
        if (!$card['is_active'])    throw new RuleError('This card is archived and cannot be used.');
        if ($card['faction'] !== 'Neutral' && $card['faction'] !== $deck['faction'])
            throw new RuleError("{$card['name']} is a {$card['faction']} card; this deck's hero is {$deck['faction']}.");
        $used = array_column(all('SELECT slot_number FROM deck_cards WHERE deck_id = ?', [$deckId]), 'slot_number');
        if (count($used) >= DECK_SIZE) throw new RuleError('Deck is full (' . DECK_SIZE . ' cards).');
        $slot = 1;
        while (in_array($slot, $used)) $slot++;
        // PRIMARY KEY (deck_id, card_id) rejects a duplicate card
        q('INSERT INTO deck_cards (deck_id, card_id, slot_number) VALUES (?, ?, ?)', [$deckId, $cardId, $slot]);
    });
}

function remove_card_from_deck(int $deckId, int $playerId, int $cardId): void
{
    tx(function () use ($deckId, $playerId, $cardId) {
        if (!one('SELECT deck_id FROM decks WHERE deck_id = ? AND player_id = ? FOR UPDATE', [$deckId, $playerId]))
            throw new RuleError('Deck not found.');
        assert_deck_editable($deckId);
        q('DELETE FROM deck_cards WHERE deck_id = ? AND card_id = ?', [$deckId, $cardId]);
    });
}

function delete_deck(int $deckId, int $playerId): bool
{
    return tx(function () use ($deckId, $playerId) {
        if (!one('SELECT deck_id FROM decks WHERE deck_id = ? AND player_id = ? FOR UPDATE', [$deckId, $playerId]))
            return false;
        assert_deck_editable($deckId);
        return q('DELETE FROM decks WHERE deck_id = ?', [$deckId])->rowCount() > 0;
    });
}

/* ======================= Collection ======================= */

/** Give a player PACK_SIZE random active cards: new cards unlock, owned cards level up. */
function open_pack(int $playerId): array
{
    return tx(function () use ($playerId) {
        $cards = all('SELECT card_id, name FROM cards WHERE is_active = 1 ORDER BY RAND() LIMIT ' . PACK_SIZE);
        $got = [];
        foreach ($cards as $c) {
            q('INSERT INTO player_cards (player_id, card_id) VALUES (?, ?)
               ON DUPLICATE KEY UPDATE card_level = LEAST(card_level + 1, 15)', [$playerId, $c['card_id']]);
            $lvl = val('SELECT card_level FROM player_cards WHERE player_id = ? AND card_id = ?', [$playerId, $c['card_id']]);
            $got[] = $c['name'] . ($lvl > 1 ? " (level $lvl)" : ' (new)');
        }
        return $got;
    });
}

/** New players start with every active Common card at level 1. */
function give_starter_cards(int $playerId): void
{
    q("INSERT IGNORE INTO player_cards (player_id, card_id)
       SELECT ?, card_id FROM cards WHERE rarity = 'Common' AND is_active = 1", [$playerId]);
}

/* ======================= Matches ======================= */

function match_row(int $matchId, bool $lock = false): array
{
    $m = one('SELECT * FROM matches WHERE match_id = ?' . ($lock ? ' FOR UPDATE' : ''), [$matchId]);
    if (!$m) throw new RuleError('Match not found.');
    return $m;
}

function participants(int $matchId): array
{
    return all('SELECT mp.*, p.username FROM match_participants mp JOIN players p ON p.player_id = mp.player_id
                WHERE mp.match_id = ? ORDER BY mp.slot', [$matchId]);
}

function is_participant(int $matchId, int $playerId): bool
{
    return (bool) val('SELECT 1 FROM match_participants WHERE match_id = ? AND player_id = ?', [$matchId, $playerId]);
}

/** Casual play: player A challenges player B with one of A's decks. */
function create_challenge(int $fromId, int $toId, int $deckId): int
{
    if ($fromId === $toId) throw new RuleError('You cannot challenge yourself.');
    return tx(function () use ($fromId, $toId, $deckId) {
        $deck = assert_valid_deck($deckId, $fromId);
        $opp = one("SELECT player_id FROM players WHERE player_id = ? AND role = 'player'", [$toId]);
        if (!$opp) throw new RuleError('Opponent not found.');
        $open = val("SELECT COUNT(*) FROM matches m
                     JOIN match_participants a ON a.match_id = m.match_id AND a.player_id = ?
                     JOIN match_participants b ON b.match_id = m.match_id AND b.player_id = ?
                     WHERE m.match_type = 'casual' AND m.status IN ('challenged','accepted')", [$fromId, $toId]);
        if ($open) throw new RuleError('You already have an open match with this player.');
        q("INSERT INTO matches (match_type, version_id, status) VALUES ('casual', ?, 'challenged')", [current_version()]);
        $mid = (int) db()->lastInsertId();
        q('INSERT INTO match_participants (match_id, player_id, slot, deck_id, hero_id) VALUES (?, ?, 1, ?, ?)',
          [$mid, $fromId, $deckId, $deck['hero_id']]);
        q('INSERT INTO match_participants (match_id, player_id, slot) VALUES (?, ?, 2)', [$mid, $toId]);
        return $mid;
    });
}

function accept_challenge(int $matchId, int $playerId, int $deckId): void
{
    tx(function () use ($matchId, $playerId, $deckId) {
        $m = match_row($matchId, true);
        $slot = val('SELECT slot FROM match_participants WHERE match_id = ? AND player_id = ?', [$matchId, $playerId]);
        if ($m['status'] !== 'challenged' || $slot != 2) throw new RuleError('This challenge cannot be accepted.');
        $deck = assert_valid_deck($deckId, $playerId);
        q('UPDATE match_participants SET deck_id = ?, hero_id = ? WHERE match_id = ? AND player_id = ?',
          [$deckId, $deck['hero_id'], $matchId, $playerId]);
        q("UPDATE matches SET status = 'accepted' WHERE match_id = ?", [$matchId]);
    });
}

function decline_challenge(int $matchId, int $playerId): void
{
    tx(function () use ($matchId, $playerId) {
        $m = match_row($matchId, true);
        if ($m['status'] !== 'challenged' || !is_participant($matchId, $playerId))
            throw new RuleError('This challenge cannot be declined.');
        q("UPDATE matches SET status = 'declined' WHERE match_id = ?", [$matchId]);
    });
}

/**
 * A participant reports the result. The decks actually used are copied
 * into match_deck_cards together with current card levels (snapshot).
 * The status guard + row lock reject duplicate submissions.
 */
function report_result(int $matchId, int $playerId, int $winnerId, ?string $at = null): void
{
    tx(function () use ($matchId, $playerId, $winnerId, $at) {
        $m = match_row($matchId, true);
        if (!in_array($m['status'], ['scheduled', 'accepted'], true))
            throw new RuleError('A result for this match was already submitted.');
        if (!is_participant($matchId, $playerId)) throw new RuleError('You are not playing in this match.');
        if (!is_participant($matchId, $winnerId)) throw new RuleError('The winner must be one of the two players.');

        foreach (participants($matchId) as $p) {
            if (!$p['deck_id']) throw new RuleError("{$p['username']} has no deck for this match.");
            $n = q('INSERT INTO match_deck_cards (match_id, player_id, card_id, card_level)
                    SELECT ?, ?, dc.card_id, pc.card_level
                    FROM deck_cards dc
                    JOIN player_cards pc ON pc.card_id = dc.card_id AND pc.player_id = ?
                    WHERE dc.deck_id = ?', [$matchId, $p['player_id'], $p['player_id'], $p['deck_id']])->rowCount();
            if ($n !== DECK_SIZE) throw new RuleError("{$p['username']}'s deck is not complete, result rejected.");
        }
        q("UPDATE matches SET status = 'pending', winner_id = ?, reported_by = ?, reported_at = COALESCE(?, NOW())
           WHERE match_id = ?", [$winnerId, $playerId, $at, $matchId]);
    });
}

/** Elo expected score + rating change for player A against B. */
function elo_change(int $ra, int $rb, bool $aWon): int
{
    $expected = 1 / (1 + pow(10, ($rb - $ra) / 400));
    return (int) round(ELO_K * (($aWon ? 1 : 0) - $expected));
}

/**
 * Finalize a pending (or disputed) result. For ranked matches the two
 * ratings are updated in the same transaction as the status change.
 * Must be called inside tx().
 */
function finalize_match(int $matchId, ?string $at = null): void
{
    $m = match_row($matchId, true);
    if (!in_array($m['status'], ['pending', 'disputed'], true)) throw new RuleError('Match is not waiting for confirmation.');
    if ($m['match_type'] === 'ranked') {
        $ps = all('SELECT mp.player_id, p.rating FROM match_participants mp
                   JOIN players p ON p.player_id = mp.player_id
                   WHERE mp.match_id = ? ORDER BY mp.slot FOR UPDATE', [$matchId]);
        [$a, $b] = $ps;
        $changeA = elo_change($a['rating'], $b['rating'], $m['winner_id'] == $a['player_id']);
        $changeB = elo_change($b['rating'], $a['rating'], $m['winner_id'] == $b['player_id']);
        foreach ([[$a, $changeA], [$b, $changeB]] as [$p, $chg]) {
            q('UPDATE match_participants SET rating_before = ?, rating_change = ? WHERE match_id = ? AND player_id = ?',
              [$p['rating'], $chg, $matchId, $p['player_id']]);
            q('UPDATE players SET rating = GREATEST(rating + ?, 0) WHERE player_id = ?', [$chg, $p['player_id']]);
        }
    }
    q("UPDATE matches SET status = 'confirmed', confirmed_at = COALESCE(?, NOW()) WHERE match_id = ?", [$at, $matchId]);
}

function confirm_result(int $matchId, int $playerId, ?string $at = null): void
{
    tx(function () use ($matchId, $playerId, $at) {
        $m = match_row($matchId, true);
        if ($m['status'] !== 'pending') throw new RuleError('Nothing to confirm for this match.');
        if (!is_participant($matchId, $playerId) || $m['reported_by'] == $playerId)
            throw new RuleError('Only the opponent of the reporting player can confirm.');
        finalize_match($matchId, $at);
    });
}

function dispute_result(int $matchId, int $playerId): void
{
    tx(function () use ($matchId, $playerId) {
        $m = match_row($matchId, true);
        if ($m['status'] !== 'pending' || !is_participant($matchId, $playerId) || $m['reported_by'] == $playerId)
            throw new RuleError('This result cannot be disputed.');
        q("UPDATE matches SET status = 'disputed' WHERE match_id = ?", [$matchId]);
    });
}

/** Admin decision on a disputed match: 'reported' | 'swap' | 'cancel'. */
function resolve_dispute(int $matchId, string $decision): void
{
    tx(function () use ($matchId, $decision) {
        $m = match_row($matchId, true);
        if ($m['status'] !== 'disputed') throw new RuleError('Match is not disputed.');
        if ($decision === 'cancel') {
            q("UPDATE matches SET status = 'cancelled', winner_id = NULL WHERE match_id = ?", [$matchId]);
            q('DELETE FROM match_deck_cards WHERE match_id = ?', [$matchId]);
            return;
        }
        if ($decision === 'swap') {
            $other = val('SELECT player_id FROM match_participants WHERE match_id = ? AND player_id <> ?', [$matchId, $m['winner_id']]);
            q('UPDATE matches SET winner_id = ? WHERE match_id = ?', [$other, $matchId]);
        }
        finalize_match($matchId);
    });
}

/**
 * Admin cancels a match that has no confirmed result yet (a no-show, a
 * blocked pairing). Nothing is rated; the tournament can move on.
 */
function cancel_match(int $matchId): void
{
    tx(function () use ($matchId) {
        $m = match_row($matchId, true);
        if (!in_array($m['status'], ['challenged', 'accepted', 'scheduled', 'pending', 'disputed'], true))
            throw new RuleError('Only a match without a confirmed result can be cancelled.');
        q("UPDATE matches SET status = 'cancelled', winner_id = NULL WHERE match_id = ?", [$matchId]);
        q('DELETE FROM match_deck_cards WHERE match_id = ?', [$matchId]);
    });
}

/** Results pending longer than AUTO_CONFIRM_HOURS are confirmed automatically. */
function auto_confirm(): int
{
    $ids = array_column(all('SELECT match_id FROM matches WHERE status = ? AND reported_at < NOW() - INTERVAL ? HOUR',
                            ['pending', AUTO_CONFIRM_HOURS]), 'match_id');
    foreach ($ids as $id) {
        tx(function () use ($id) { finalize_match((int)$id); });
    }
    return count($ids);
}

/* ======================= Tournaments ======================= */

function register_for_tournament(int $tid, int $playerId, int $deckId): void
{
    tx(function () use ($tid, $playerId, $deckId) {
        $t = one('SELECT * FROM tournaments WHERE tournament_id = ? FOR UPDATE', [$tid]);
        if (!$t || $t['status'] !== 'registration') throw new RuleError('Registration for this tournament is closed.');
        if (val('SELECT 1 FROM tournament_players WHERE tournament_id = ? AND player_id = ?', [$tid, $playerId]))
            throw new RuleError('You are already registered for this tournament.');
        assert_valid_deck($deckId, $playerId);
        q('INSERT INTO tournament_players (tournament_id, player_id, deck_id) VALUES (?, ?, ?)', [$tid, $playerId, $deckId]);
    });
}

/**
 * Generate the next round (Swiss system): players are sorted by points and
 * rating, neighbours are paired, rematches are avoided when possible.
 * With an odd number of players one player gets a bye (1 point): the
 * lowest-ranked among those who have had the fewest byes.
 */
function generate_round(int $tid, ?string $at = null): array
{
    return tx(function () use ($tid, $at) {
        $t = one('SELECT * FROM tournaments WHERE tournament_id = ? FOR UPDATE', [$tid]);
        if (!$t || $t['status'] === 'finished') throw new RuleError('Tournament is finished.');
        if ($t['current_round'] >= $t['total_rounds']) throw new RuleError('All rounds are already generated.');
        $open = val("SELECT COUNT(*) FROM matches WHERE tournament_id = ? AND status NOT IN ('confirmed','cancelled')", [$tid]);
        if ($open) throw new RuleError("$open match(es) of the current round are not finished yet.");

        $players = all('SELECT s.player_id, s.byes, tp.deck_id, d.hero_id
                        FROM v_tournament_standings s
                        JOIN tournament_players tp ON tp.tournament_id = s.tournament_id AND tp.player_id = s.player_id
                        JOIN decks d ON d.deck_id = tp.deck_id
                        WHERE s.tournament_id = ?
                        ORDER BY s.points DESC, s.rating DESC, RAND()', [$tid]);
        if (count($players) < 2) throw new RuleError('At least 2 registered players are needed.');

        $played = [];
        foreach (all('SELECT a.player_id x, b.player_id y FROM matches m
                      JOIN match_participants a ON a.match_id = m.match_id AND a.slot = 1
                      JOIN match_participants b ON b.match_id = m.match_id AND b.slot = 2
                      WHERE m.tournament_id = ?', [$tid]) as $r) {
            $played[$r['x'] . '-' . $r['y']] = $played[$r['y'] . '-' . $r['x']] = true;
        }

        // Odd number of players: the lowest-ranked player with the fewest byes
        // sits out and gets 1 point (counted in v_tournament_standings).
        if (count($players) % 2 === 1) {
            $fewest = min(array_column($players, 'byes'));
            for ($i = count($players) - 1; $i >= 0; $i--) {
                if ($players[$i]['byes'] == $fewest) { array_splice($players, $i, 1); break; }
            }
        }

        $round = $t['current_round'] + 1;
        $version = current_version();
        $pairs = [];
        while (count($players) > 1) {
            $a = array_shift($players);
            $idx = 0;
            foreach ($players as $i => $b) {
                if (empty($played[$a['player_id'] . '-' . $b['player_id']])) { $idx = $i; break; }
            }
            $b = array_splice($players, $idx, 1)[0];
            q("INSERT INTO matches (match_type, tournament_id, round_no, version_id, status, created_at)
               VALUES ('ranked', ?, ?, ?, 'scheduled', COALESCE(?, NOW()))", [$tid, $round, $version, $at]);
            $mid = (int) db()->lastInsertId();
            foreach ([[$a, 1], [$b, 2]] as [$p, $slot]) {
                q('INSERT INTO match_participants (match_id, player_id, slot, deck_id, hero_id) VALUES (?, ?, ?, ?, ?)',
                  [$mid, $p['player_id'], $slot, $p['deck_id'], $p['hero_id']]);
            }
            $pairs[] = $mid;
        }
        q("UPDATE tournaments SET current_round = ?, status = 'running' WHERE tournament_id = ?", [$round, $tid]);
        return $pairs;
    });
}

function finish_tournament(int $tid): void
{
    tx(function () use ($tid) {
        $t = one('SELECT * FROM tournaments WHERE tournament_id = ? FOR UPDATE', [$tid]);
        if (!$t || $t['status'] !== 'running') throw new RuleError('Only a running tournament can be finished.');
        if ($t['current_round'] < $t['total_rounds']) throw new RuleError('Not all rounds have been played.');
        $open = val("SELECT COUNT(*) FROM matches WHERE tournament_id = ? AND status NOT IN ('confirmed','cancelled')", [$tid]);
        if ($open) throw new RuleError("$open match(es) are not finished yet.");
        q("UPDATE tournaments SET status = 'finished' WHERE tournament_id = ?", [$tid]);
    });
}
