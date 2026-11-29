# HeroBring ⚔️

**Card Collection, Deck Building and Match Analytics**: a relational database application for a card-battle game league.

- **Course:** ISE3235 Database Design, Inha University (Prof. Humayun Kabir)
- **Team:** Merry DristMass: Li Vladislav, Yerassyl Murat, Pak Nikita, Li Andrey
- **Stack:** MariaDB (InnoDB) + PHP 8 (PDO) via XAMPP, phpMyAdmin, Bootstrap 5
- **Look:** medieval theme (Cinzel and Alegreya fonts, bundled locally), icons from [game-icons.net](https://game-icons.net) under CC BY 3.0

## Idea

Players play the card game offline (at a club or a tournament table). HeroBring is the league system around the game:

* **Card catalog and collections:** heroes and cards, each player's owned cards and levels, card packs.
* **Deck building:** decks of 8 owned, active cards that must match the hero's faction, validated before use.
* **Ranked play (tournaments):** an admin creates a tournament, the system generates Swiss pairings, players report the result, the opponent confirms, and Elo ratings change in one transaction.
* **Casual play:** players challenge each other directly. Same confirmation flow, no rating change.
* **Control:** results must be confirmed by the opponent (or are auto-confirmed after 24 h); disputed results go to an admin; players with many rejected reports are flagged.
* **Balance and analytics:** admins publish balance versions. Card stats are versioned and every match keeps a snapshot of the decks and levels actually played, so later changes never rewrite history. Analytics show card and hero usage, win rates and average deck cost, filtered by date, version and match type.

## Where does the match data come from?

| Data | Source |
|---|---|
| Cards, heroes, balance versions | Administrator (the game publisher) |
| Collections | Card packs / starter collection on registration |
| Ranked matches | Created by the system when a tournament round is generated |
| Casual matches | Created when one player challenges another |
| Results | Reported by a participant, confirmed by the opponent, or decided by an admin |

## Run it (XAMPP)

1. Install XAMPP and start **Apache** and **MySQL** in the XAMPP Control Panel.
2. Open <http://localhost/phpmyadmin> → **Import** → choose `database/herobring.sql` → **Import**.
   This creates `herobring_db` with all tables, views and sample data.
3. Copy the project folder into `C:\xampp\htdocs\` (for example `C:\xampp\htdocs\herobring`).
4. Open <http://localhost/herobring/>.

| Account | Password | Role |
|---|---|---|
| admin | admin123 | administrator |
| alice, bob, chen, dana, erik, fatima, goro, hana, ivan, jisoo | pass123 | players |

If MySQL has a password, change it in `src/config.php`.

## Structure

```text
herobring/
├── database/
│   ├── schema.sql          # tables, constraints, views
│   ├── seed_data.sql       # sample data
│   └── herobring.sql       # schema + data (import this one)
├── docs/
│   ├── proposal.md         # submitted proposal
│   ├── er_diagram.png      # ER diagram (also .svg / .dot)
│   └── normalization.md    # functional dependencies, 1NF → 3NF/BCNF
├── src/                    # PHP web application
│   ├── config.php          # DB connection and game rules
│   ├── lib/db.php          # PDO, helpers, auth
│   ├── lib/game.php        # business logic and transactions
│   ├── lib/layout.php      # page layout and shared UI
│   └── *.php               # pages
└── tools/
    ├── generate_seed.php   # builds sample data with the real application logic
    └── export_seed.sh      # writes database/seed_data.sql and herobring.sql
```

## Database

13 tables in 3NF: `players`, `heroes`, `balance_versions`, `cards`, `card_versions`, `player_cards`, `decks`, `deck_cards`, `tournaments`, `tournament_players`, `matches`, `match_participants`, `match_deck_cards`.

Views: `v_card_current`, `v_deck_validity`, `v_leaderboard`, `v_player_record`, `v_card_usage`, `v_hero_usage`, `v_tournament_standings`, `v_disputed_matches`, `v_suspicious_players`, `v_current_version`.

See [docs/normalization.md](docs/normalization.md) and [docs/er_diagram.png](docs/er_diagram.png).
