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


## User portal

Open http://localhost:5173/user to search by recipient blood group and location, request one listed option, or submit a donation request at a hospital. Current location uses browser permission. Manual search accepts the sample hospital names or cities; hospital coordinates are approximate for this project.

A pending donor offer is not a collected or screened unit. Requesting an option creates a pending user request and reserves the selected unit or donor offer in one database function using row locks. The user-request tables are separate from the original management request flow; management can review, complete, cancel and replace sources on the main dashboard.

For an existing Docker database, apply the non-destructive migration once after starting the database:

```bash
docker compose exec -T db psql -v ON_ERROR_STOP=1 -U postgres -d blood_bank < database/07_user_portal.sql
docker compose exec -T db psql -v ON_ERROR_STOP=1 -U postgres -d blood_bank < database/08_availability_search.sql
docker compose exec -T db psql -v ON_ERROR_STOP=1 -U postgres -d blood_bank < database/09_user_request_history.sql
docker compose exec -T db psql -v ON_ERROR_STOP=1 -U postgres -d blood_bank < database/10_management.sql
```

New database volumes run this migration automatically. Rebuild the API and UI after pulling the changes with `docker compose up --build`. Do not delete your database volume to apply the migration.

The database function `find_nearby_blood(recipient_group, latitude, longitude)` finds compatible options, calculates straight-line distance, and sorts results in PostgreSQL.

The user portal displays requests made in the same browser using a locally stored identifier. Requests created before this identifier was added cannot be automatically linked. This demo does not implement user accounts.

Management actions are PostgreSQL functions in `database/10_management.sql`. Donation completion requires date of birth, expiry date and screening confirmation; transfusion completion requires patient date of birth and volume. Requests with a cancelled donor or expired unit remain pending and can be reassigned at the same hospital.

### Management scenario tests

Run `tests/management_scenarios.sql` in a disposable PostgreSQL database initialized with the project migrations. The script uses a transaction and rolls its fixtures back. For simultaneous completion, install the API dependencies and run `tests/management_concurrency.mjs` with `MANAGEMENT_TEST_DATABASE_URL` pointing to a disposable database; that test creates fixtures in that database.

### Additional inventory sample data

`database/data_inject.sql` adds sample donors, donations, and inventory at the three sample hospitals. It can be run again without duplicating records or resetting existing unit statuses. To load it into an existing Docker database:

```bash
docker compose exec -T db psql -v ON_ERROR_STOP=1 -U postgres -d blood_bank < database/data_inject.sql
```

New database volumes run the script automatically during initialization.
