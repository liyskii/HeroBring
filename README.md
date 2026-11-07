# HeroBring

Ratings and brackets for Clash Royale played in person. Friends meet, play
friendly battles on their phones and report the result; the opponent confirms
it, an Elo rating updates, and tournament brackets advance on their own.

ISE 3235 Database Design, Inha University (Prof. Humayun Kabir).
Team: Li Vladislav, Pak Nikita, Li Andrey, Yerassyl Murat.

## What it does

- **Elo rating.** Start 1000; K = 40 for the first 10 rated games, then 20;
  draws count as half a point. Every change is an immutable row in a rating
  ledger, so history charts, audits and “undo” are plain SQL.
- **Two-sided confirmation.** A reported game counts only after the opponent
  confirms it. The opponent can dispute; an organizer or admin resolves it
  (confirm, or void with a reason). Voiding appends reversal entries — nothing
  is deleted.
- **Tournaments.** Single elimination (byes for the top seeds), round robin and
  Swiss (no rematches, Buchholz tiebreak). Best of 1/3/5, seeding by rating,
  optional deck lock and level cap, walkovers for no-shows. Winners move to the
  next series automatically and final places are written when it ends.
- **Communities.** Friend groups with owners, organizers, members, venues and
  their own ladder. Public or invite-only.
- **Cards, collections, decks.** Card catalog with versioned balance patches;
  player collections with levels; deck builder whose rules (8 owned cards, at
  most one champion) are enforced by database triggers.
- **Analytics.** Card win rate per balance version, card pairs, usage.
- **Clash Royale API import** (optional): card list, player card levels, and
  battles between two registered players (rated automatically). Every call is
  logged in `ApiSyncRuns`.

## Run it

Requirements: Node.js 18+, MySQL 8.0.16+ or MariaDB 10.4+ (XAMPP works).

```bash
npm install
cp .env.example .env          # set DB_USER / DB_PASSWORD
npm run db:reset              # creates the `herobring` database and demo data
npm start                     # http://localhost:3000
```

Demo logins: `admin` / `admin12345`, any player (e.g. `yerassyl`) / `password123`.

`database/schema.sql` can also be run directly in MySQL Workbench or
phpMyAdmin; `npm run db:seed` then loads the demo data.

```bash
npm test                      # unit tests + database rule tests (skipped without a DB)
npm run sync cards            # needs CR_API_TOKEN in .env
npm run sync battlelog yerassyl
```

The database tests void one game; run `npm run db:reset` afterwards for clean demo data.

## Layout

```text
database/schema.sql      tables, constraints, triggers, procedures, views
docs/database.md         design notes: normalization, Elo, integrity rules
docs/er.mmd              ER diagram (Mermaid)
src/server.js            Express app
src/db.js                MySQL pool, transactions
src/services/            business logic (matches, tournaments, ratings, cards, API import)
src/lib/                 pure code: Elo math, bracket/pairing algorithms
src/routes/              web pages and JSON API (/api/...)
src/views/               EJS templates
src/public/              one CSS file, one small JS file
scripts/                 db-reset, seed, sync
test/                    node:test suites
```

## Design

The interface follows sports-results sites (lichess, chess-results, ATP
rankings, Challonge/Liquipedia brackets) rather than a dashboard template:
dense tables with tabular numerals, rules instead of cards, one accent colour
for actions, green/red only for rating changes, and dark mode from the system
setting. All pages work without JavaScript; the script only adds conveniences
(rating preview, deck counter).

## Deploy to a VPS

On a fresh Ubuntu 22.04/24.04 or Debian 12 server:

```bash
# from your computer
scp herobring.zip root@YOUR_VPS_IP:/opt/
ssh root@YOUR_VPS_IP
# on the server
apt-get install -y unzip && cd /opt && unzip herobring.zip -d herobring && cd herobring
bash deploy/install-vps.sh                  # or: DOMAIN=example.com SEED=no bash deploy/install-vps.sh
```

The script installs Node.js 20, MySQL and nginx, creates a database user with a
random password in `.env`, loads the schema (and demo data unless `SEED=no`),
and runs the app as a systemd service behind nginx on port 80. Re-run it after
updating the code; add `RESET_DB=yes` to recreate the database.
