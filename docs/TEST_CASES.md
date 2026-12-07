# UI and Database Test Cases

Run the stack with `docker compose up --build`. Open the management dashboard at
http://localhost:5173 and the request form at http://localhost:5173/user.

| ID | Action | Expected result |
|---|---|---|
| TC-01 | Submit a blood request from the user page | It appears in the management blood requests with pending status. |
| TC-02 | Submit a donation request from the user page | It appears in the management donation requests with pending status. |
| TC-03 | Schedule and fulfill a pending request from management | The request becomes done and the associated records are saved. |
| TC-04 | Cancel a pending request from management | The request becomes cancelled and any eligible reserved unit is released. |
| TC-05 | Refresh the user page after management action | The updated request status is visible in the same browser. |
| TC-06 | Attempt two simultaneous completions | Only one completion succeeds. |

## User portal management scenarios

The management dashboard lists blood and donation requests made through `/user`.
The current PostgreSQL functions in `database/11_multi_unit_appointments.sql` and `database/14_appointment_capacity.sql` perform the actions and
lock the records they change.

| Scenario | Expected result |
|---|---|
| Complete an inventory request | Request becomes `DONE`, every reserved unit becomes `USED`, and issue times are recorded. No new transfusion is created. |
| Complete a donor-backed blood request before collection | Rejected; the request remains pending. |
| Complete a screened donor offer | Donation and unit are created; the unit is reserved if a recipient already requested it. |
| Cancel a blood request | Request becomes `CANCELLED` and its eligible reserved unit is released. |
| Cancel a donor offer | Donation becomes `CANCELLED`; an associated blood request stays pending and needs attention. |
| Replace a missing or expired unit | Only an available, unexpired, compatible unit at the same hospital can be reserved. |
| Repeat or race a completion | Only one transaction succeeds; no duplicate issue or unit is recorded. |
| Force a failure during completion | The transaction rolls back all related records and status changes. |

Run `tests/management_scenarios.sql` against a disposable database containing the
project migrations. It rolls its fixtures back. `tests/management_concurrency.mjs`
tests simultaneous completion against a disposable database; set
`MANAGEMENT_TEST_DATABASE_URL` and install the API dependencies first.

## Multi-unit and reporting scenarios

`tests/portal_multi_unit.mjs` requires a disposable migrated PostgreSQL database and a test API. Set `PORTAL_TEST_DATABASE_URL` and `PORTAL_TEST_API_URL` before running it. The test covers simultaneous multi-unit requests, atomic rejection when stock is insufficient, appointment assignment, fulfillment, cancellation, donor offers, monthly outflow, and zero-stock groups. It inserts fixtures, so it must not run against a database containing real data.

`tests/concurrency_demo.sql` can be run manually in two psql sessions against a disposable database to observe row-lock waiting. It leaves the transaction open until the tester commits or rolls back.

## Large sample data

`tests/large_sample_data_check.sql` is a read-only validation of the large synthetic dataset. It checks at least 1,000 sample rows in major tables and verifies that historic requests, units, patients and hospitals are linked consistently. Run `database/13_large_sample_data.sql` before the check. On rerun, the seed must not duplicate records or reset unit states.


## Appointment capacity and expiry allocation

Run `tests/donation_appointments.mjs` and `tests/appointment_allocation.mjs` with `PORTAL_TEST_DATABASE_URL` and `PORTAL_TEST_API_URL` pointing to a disposable test stack. They cover competing bookings, daily capacity, freeing cancelled slots, appointment requirements, earliest-expiry reallocation, and rollback when units do not last until the selected appointment. The tests create fixtures.


## Run all automated tests

With Docker running, execute `./tests/run_tests.sh` from the project root. The script creates and cleans up isolated containers and a private Docker network; it does not connect to the application's database. A failed assertion makes the command fail. For an output log, run `./tests/run_tests.sh > test-output.txt 2>&1`.

| Test | Input or operation | Expected result |
|---|---|---|
| DB-01 | Valid donor CRUD; duplicate email, invalid blood group and missing hospital | CRUD succeeds; constraints reject invalid rows |
| DB-02 | Compatible, incompatible and expired units at different coordinates | Only valid compatible units appear, nearest hospital first |
| DB-03 | Claim a pending donor offer | It disappears from the availability search |
| DB-04 | Multiple inventory units and requests in one month | Report counts stay accurate and include zero-stock groups |
| DB-05 | Load the low-stock demo seed | Three sample hospital/group combinations appear below the default threshold |
| Management | Complete, cancel or replace requests; retry a completion | State changes are consistent; invalid actions fail; rollback restores data |
| Concurrent reservation | Two users compete for the same units | At most one can reserve the contested units; insufficient quantities do not partially reserve |
| Donation appointments | Competing slot bookings and a day with limit two | Exactly one wins each slot; no more than two bookings succeed for the day |
| Expiry allocation | Schedule a blood request, then attempt a date past available unit expiries | Earlier-valid units are chosen; failed rescheduling preserves the original reservation |
| Sample data | Check synthetic table counts and historic relationships | At least 1,000 sample rows in major tables and consistent links |

The tests cover database logic and API integration, not a full browser UI test or query performance benchmark.
