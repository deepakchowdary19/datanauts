# Blood Donation and Hospital Inventory System

A PostgreSQL-backed database project for tracking donors, donations, blood units, hospital inventory, patient requests, compatibility, and inventory issues.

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

Open http://localhost:5173 for management or http://localhost:5173/user for requests. PostgreSQL initialization scripts run in filename order only when the database volume is first created. Existing databases must apply new migrations as described below.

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

A pending donor offer is not a collected or screened unit. Inventory options show the number of compatible units at each hospital. Requesting a quantity reserves all requested units atomically using database row locks; a pending donor offer represents one unit. The user-request tables are separate from the original management request flow; management can review, complete, cancel and replace sources on the main dashboard.

For an existing Docker database, apply the non-destructive migration once after starting the database:

```bash
docker compose exec -T db psql -v ON_ERROR_STOP=1 -U postgres -d blood_bank < database/07_user_portal.sql
docker compose exec -T db psql -v ON_ERROR_STOP=1 -U postgres -d blood_bank < database/08_availability_search.sql
docker compose exec -T db psql -v ON_ERROR_STOP=1 -U postgres -d blood_bank < database/09_user_request_history.sql
docker compose exec -T db psql -v ON_ERROR_STOP=1 -U postgres -d blood_bank < database/10_management.sql
docker compose exec -T db psql -v ON_ERROR_STOP=1 -U postgres -d blood_bank < database/11_multi_unit_appointments.sql
docker compose exec -T db psql -v ON_ERROR_STOP=1 -U postgres -d blood_bank < database/12_management_reports.sql
```

New database volumes run these scripts automatically. For a database already upgraded through 10, apply only 11 and 12; do not rerun earlier scripts after upgrading because older routine definitions can replace newer ones. Rebuild the API and UI with `docker compose up --build`. Do not delete your database volume to apply migrations.

The database function `find_nearby_blood(recipient_group, latitude, longitude)` finds compatible options, calculates straight-line distance, and sorts results in PostgreSQL.

The user portal displays requests made in the same browser using a locally stored identifier. Requests created before this identifier was added cannot be automatically linked. This demo does not implement user accounts.

Management actions are PostgreSQL functions in `database/11_multi_unit_appointments.sql`. Management assigns appointment time and doctor and can fulfill, cancel, or replace units. Fulfillment marks every reserved unit as used and records issue times; it does not create a new transfusion record. Historic transfusions are preserved. Donation completion requires donor date of birth, expiry date and screening confirmation. A pending donor offer represents one unit.

### Management scenario tests

Run `tests/management_scenarios.sql` in a disposable PostgreSQL database initialized with the project migrations. The script uses a transaction and rolls its fixtures back. For simultaneous completion, install the API dependencies and run `tests/management_concurrency.mjs` with `MANAGEMENT_TEST_DATABASE_URL` pointing to a disposable database. `tests/portal_multi_unit.mjs` tests quantity, concurrency, appointments, reporting, and cancellation against a disposable database and test API using `PORTAL_TEST_DATABASE_URL` and `PORTAL_TEST_API_URL`. Both create fixtures and must not be run against a database containing real data.

### Additional inventory sample data

`database/data_inject.sql` adds sample donors, donations, and inventory at the three sample hospitals. It can be run again without duplicating records or resetting existing unit statuses. To load it into an existing Docker database:

```bash
docker compose exec -T db psql -v ON_ERROR_STOP=1 -U postgres -d blood_bank < database/data_inject.sql
```

New database volumes run the script automatically during initialization.

### Management reports

The sidebar provides hospital inventory and appointment views, low-stock reporting, monthly analytics, donor contributions, and request fulfillment. Report definitions and interpretation are in `docs/COMPLEX_QUERIES.md`. The issue timeline includes recorded portal issues, including linked historical transfusions; older direct transfusions without a portal link are not included. A scheduled appointment is entered by management; unscheduled requests have no assigned time or doctor.

### Large synthetic dataset

`database/13_large_sample_data.sql` generates 1,000 synthetic donors, patients, historical blood requests, historical transfusions, donation requests, portal requests and issued-unit links, plus 2,000 donations and 2,000 blood units. Names and identifiers are marked as demo data. It retains the three sample hospitals and existing compatibility rules; those are reference data rather than high-volume transactions. The historical transfusions model the original workflow; new portal fulfillment records inventory issues without creating a transfusion.

The script runs automatically on a new database volume. For an existing database already migrated through `11_multi_unit_appointments.sql` and `12_management_reports.sql`, run:

```bash
docker compose exec -T db psql -v ON_ERROR_STOP=1 -U postgres -d blood_bank -f /docker-entrypoint-initdb.d/13_large_sample_data.sql
```

The seed is repeatable and does not reset existing records. To validate sample counts and historic relationships:

```bash
docker compose exec -T db psql -v ON_ERROR_STOP=1 -U postgres -d blood_bank < tests/large_sample_data_check.sql
```
