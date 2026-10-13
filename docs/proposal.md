\# Team Project Proposal: HeroBring



\- \*\*Course:\*\* ISE 3235 Database Design

\- \*\*Instructor:\*\* Prof. Humayun Kabir, Ph.D.

\- \*\*Team Name:\*\* DeckForge Engineering



\## 1. Team Members \& Roles

\- \*\*\[Member 1 Li Vladislav / 12250245]\*\*: Database Architecture, ER Modeling \& Normalization Lead

\- \*\*\[Member 2 Pak Nikita / 12250247]\*\*: Backend API, SQL Queries \& ACID Transactions Lead

\- \*\*\[Member 3 Li Andrey / 12250249]\*\*: Frontend UI \& System Demonstration Lead

\- \*\*\[Member 4 Yerassyl Murat / 12245017]\*\*: Data Integrity Constraints \& Testing Lead



\## 2. Project Title

HeroBring: A Normalized Relational Database System for Tactical Card Roster Management, Custom Deck Building, and Battle Match Analytics



\## 3. Features / Functionality

\- \*\*Centralized Hero \& Card Catalog\*\*: Stores base attributes (mana cost, HP, attack, rarity, faction) once, preventing update anomalies during balance patches.

\- \*\*Player Inventory Tracking\*\*: Associates unlocked cards with user profiles via associative relations without duplicating base card statistics.

\- \*\*Deck Composition Engine\*\*: Enforces deck constraints (exactly 1 hero commander, 8 cards, provision limits, and unique card rules).

\- \*\*Match Logging \& Rating Updates\*\*: Uses atomic transactions to write battle records and update both players' ladder trophy ratings simultaneously.

\- \*\*Balance Analytics\*\*: SQL views computing card win rates, usage rates, and average elixir curves.



\## 4. User Requirements

\- \*\*Players\*\*: Register, search/filter cards, view inventory, construct valid 8-card decks, and view battle match histories.

\- \*\*Admins / Balancers\*\*: Add new cards, tweak card stats globally in a single table, and run analytics queries on match statistics.



\## 5. Technical Tools

\- \*\*DBMS\*\*: MySQL / MariaDB via XAMPP (Port 3306)

\- \*\*Database Management\*\*: phpMyAdmin \& Draw.io

\- \*\*Application Stack\*\*: Node.js (Express) or Python (Flask) with HTML5/CSS3/JavaScript

\- \*\*Design Target\*\*: 3NF / BCNF compliance with PK, FK, and CHECK constraints

