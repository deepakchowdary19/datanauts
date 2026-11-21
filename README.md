# Blood Donation and Hospital Inventory System

A PostgreSQL-backed database project for tracking donors, donations, blood units, hospital inventory, patient requests, compatibility, and transfusions.

## Architecture

```text
React UI (localhost:5173, container)
        |
        v
Express API (localhost:4000, container)
        |
        v
PostgreSQL 16 (localhost:5432, container + named volume)
```

The browser never connects directly to PostgreSQL. Database credentials stay in the API's local `.env` file.

## Repository structure

```text
database/   schema, seed data, procedures, triggers, queries, indexes
docs/       ER diagram and project documentation
api/        Node.js/Express REST API
ui/         React/Vite dashboard
```

## Requirements

- Docker Desktop or Docker Engine with Compose

## 1. Start the complete stack

```bash
docker compose up --build
```

Open http://localhost:5173. The database scripts are mounted into PostgreSQL's initialization directory and run in filename order on the first startup.

To stop services while preserving database data, run `docker compose down`. To reset the database and rerun initialization scripts, run `docker compose down -v` followed by `docker compose up --build`.

## Optional: run API/UI outside Docker

Use this only when PostgreSQL is running locally on port 5432. Copy `api/.env.example` to `api/.env`, then run `npm install && npm run dev` in `api` and `npm install && npm run dev` in `ui`.

## API endpoints

| Method | Endpoint | Purpose |
|---|---|---|
| GET | `/api/health` | Database connectivity check |
| GET | `/api/dashboard` | Summary counts |
| GET | `/api/inventory` | Current inventory by blood group |
| GET | `/api/expiring-units` | Units expiring within seven days |
| GET | `/api/requests` | Blood requests with patient and hospital names |
| POST | `/api/requests` | Create a blood request |
| POST | `/api/requests/:id/fulfill` | Reserve compatible units transactionally |
| POST | `/api/test/compatibility` | Test a donor/recipient blood-group rule |
| POST | `/api/maintenance/expire` | Mark expired units unavailable |

## Academic requirements covered

- Eight interrelated tables
- Primary keys, foreign keys, checks, and unique constraints
- 3NF-oriented relational design
- Seed/DML data
- Compatibility validation
- Expiry trigger and maintenance procedure
- Transactional request fulfillment with row locking
- Reporting queries and views
- Indexing and `EXPLAIN ANALYZE` examples
- React dashboard connected through an Express API

See [docs/ER_DIAGRAM.md](docs/ER_DIAGRAM.md) and [database/05_queries.sql](database/05_queries.sql).
See [docs/NORMALIZATION.md](docs/NORMALIZATION.md) for the 3NF explanation and [docs/TEST_CASES.md](docs/TEST_CASES.md) for browser test scenarios.

