# UI and Database Test Cases

Run the stack with `docker compose up --build`. Open the management dashboard at
http://localhost:5173 and the request form at http://localhost:5173/user.

| ID | Action | Expected result |
|---|---|---|
| TC-01 | Submit a blood request from the user page | It appears in the management blood requests with pending status. |
| TC-02 | Submit a donation request from the user page | It appears in the management donation requests with pending status. |
| TC-03 | Fulfill a pending request from management | The request becomes done and the associated records are saved. |
| TC-04 | Cancel a pending request from management | The request becomes cancelled and any eligible reserved unit is released. |
| TC-05 | Refresh the user page after management action | The updated request status is visible in the same browser. |
| TC-06 | Attempt two simultaneous completions | Only one completion succeeds. |

## User portal management scenarios

The management dashboard lists blood and donation requests made through `/user`.
The PostgreSQL functions in `database/10_management.sql` perform the actions and
lock the records they change.

| Scenario | Expected result |
|---|---|
| Complete an inventory request | Request becomes `DONE`, unit becomes `USED`, and one transfusion is recorded. |
| Complete a donor-backed blood request before collection | Rejected; the request remains pending. |
| Complete a screened donor offer | Donation and unit are created; the unit is reserved if a recipient already requested it. |
| Cancel a blood request | Request becomes `CANCELLED` and its eligible reserved unit is released. |
| Cancel a donor offer | Donation becomes `CANCELLED`; an associated blood request stays pending and needs attention. |
| Replace a missing or expired unit | Only an available, unexpired, compatible unit at the same hospital can be reserved. |
| Repeat or race a completion | Only one transaction succeeds; no duplicate transfusion or unit is recorded. |
| Force a failure during completion | The transaction rolls back all related records and status changes. |

Run `tests/management_scenarios.sql` against a disposable database containing the
project migrations. It rolls its fixtures back. `tests/management_concurrency.mjs`
tests simultaneous completion against a disposable database; set
`MANAGEMENT_TEST_DATABASE_URL` and install the API dependencies first.
