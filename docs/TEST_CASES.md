# UI and Database Test Cases

Run the stack with `docker compose up --build`, then open http://localhost:5173.

| ID | UI action | Expected result |
|---|---|---|
| TC-01 | Click **Refresh data** | Dashboard counts and tables load from PostgreSQL through the API. |
| TC-02 | Run **Compatibility check** with O- donor and AB+ recipient | Result is compatible. |
| TC-03 | Run **Compatibility check** with A+ donor and B+ recipient | Result is incompatible. |
| TC-04 | Click **Expire old units** | API calls `expire_blood_units()` and reports the number updated. |
| TC-05 | Click **Fulfill request 1** | Compatible available units are selected transactionally and the request status changes. |
| TC-06 | Submit a new request with quantity 0 | API rejects the request with HTTP 400. |
| TC-07 | Submit a request for an unknown patient | Foreign-key validation returns an error. |
| TC-08 | Fulfill the same request from two API clients | Row locks prevent the same blood unit from being assigned twice. |
| TC-09 | Stop the database container | UI displays a connection error instead of crashing. |
| TC-10 | Restart the database container | The named volume preserves the data. |

## Concurrency demonstration

Use two terminals:

```bash
docker compose exec db psql -U postgres -d blood_bank
```

In both sessions run the transaction in `database/06_transactions.sql`, selecting the same available unit. The first session obtains the row lock. `SKIP LOCKED` causes the second fulfillment attempt to skip rows already being processed.

