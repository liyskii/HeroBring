\# HeroBring ⚔️

> A Normalized Relational Database System for Tactical Card Roster Management, Deck Synergy Construction, and Match Analytics.



\- \*\*Course:\*\* ISE 3235 Database Design (Inha University)

\- \*\*Instructor:\*\* Prof. Humayun Kabir, Ph.D.

\- \*\*DBMS:\*\* MariaDB / MySQL (via XAMPP)

\- \*\*Administration:\*\* phpMyAdmin



\---



\## 📌 Project Overview

\*\*HeroBring\*\* is a tactical card-battle database management platform inspired by games like \*Clash Royale\* and \*Gwent\*. The application eliminates data redundancies and balance-modification anomalies by organizing cards, player collections, deck setups, and match histories into a schema normalized to \*\*Third Normal Form (3NF)\*\* and \*\*Boyce-Codd Normal Form (BCNF)\*\*.



\---



\## 📂 Project Structure

```text

herobring/

├── docs/

│   ├── proposal.md          # 1-page submitted team project proposal

│   └── er\_diagram.png       # Conceptual \& Logical ER Diagrams

├── database/

│   ├── schema.sql           # DDL scripts (CREATE TABLE, PK, FK, CHECK)

│   └── seed\_data.sql        # Sample cards, heroes, and test player datasets

├── src/

│   ├── backend/             # Server API routes, SQL queries, \& transactions

│   └── frontend/            # Web dashboard, deck builder UI, \& match analytics

├── .gitignore

└── README.md

