# Management reports and complex SQL

The database views and search function are in `database/12_management_reports.sql`. The API passes the selected hospital and threshold as parameters; the database performs the joins and aggregations.

| Tab | Database query | What it answers |
|---|---|---|
| Overview | Hospital stock aggregation and pending appointment union | Which hospitals have stock, and which blood or donation requests have scheduled or unscheduled appointments? |
| Low stock | `hospital_stock_report` | Which whole-blood groups have fewer available units than the selected threshold at each hospital? A cross join includes groups with zero stock. |
| Analytics | `hospital_monthly_activity` and `LAG` | How many units were collected and issued, and how many blood and donation requests were created each month? Each source is aggregated before joining to avoid multiplying rows. |
| Donors | `donor_contribution_report` | How many distinct donations and units did each donor contribute at a hospital, and how do donors rank? Upcoming donor requests and monthly donations are separate queries. |
| Request fulfillment | `hospital_fulfillment_report` and `portal_blood_management` | How many requests are pending, fulfilled or cancelled; what is the completion rate among closed requests; and how long have pending requests waited? |

All reports can be filtered by hospital. Available inventory is not expired. Low-stock counts include only `WHOLE_BLOOD` units. The monthly inflow uses unit collection date; outflow uses the issue timestamp in `user_request_units`. Historical transfusions linked to portal requests are backfilled, but older direct transfusions without a portal request are excluded. Request traffic means the number of requests created, not unique people or visits. An unscheduled appointment has no doctor or time; the app does not fabricate those details.

Example exploration:

```sql
SELECT * FROM hospital_stock_report WHERE available_units < 3 ORDER BY available_units, hospital_name;
SELECT * FROM hospital_monthly_activity WHERE hospital_id = 1 ORDER BY month;
SELECT * FROM donor_contribution_report WHERE hospital_id = 1 ORDER BY hospital_rank, donor_id;
SELECT * FROM hospital_fulfillment_report ORDER BY hospital_name;
```

`12_management_reports.sql` includes supporting indexes. To evaluate an index, use a representative larger dataset and capture `EXPLAIN (ANALYZE, BUFFERS)` for the same read-only query before and after the index. Record the execution plans and timings; do not assume or claim an improvement without measurements.
