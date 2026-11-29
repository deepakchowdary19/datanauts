# Normalized Schema Documentation

## Design target

The database is designed to satisfy Third Normal Form (3NF). Every table represents one business subject, every row has a key, and non-key attributes depend on the key, the whole key, and nothing but the key.

## Functional dependencies

| Relation | Main dependency |
|---|---|
| `hospitals` | `hospital_id -> hospital_name, address, city, state, phone` |
| `donors` | `donor_id -> donor details and blood_group` |
| `patients` | `patient_id -> patient details, medical_record_number, hospital_id` |
| `donations` | `donation_id -> donor_id, hospital_id, donation_date, screening_status` |
| `blood_units` | `unit_id -> donation_id, hospital_id, unit_code, group, dates, status` |
| `blood_requests` | `request_id -> patient_id, hospital_id, requested group, quantity, priority, status` |
| `transfusions` | `transfusion_id -> request_id, unit_id, patient_id, hospital_id, date, outcome` |
| `compatibility_rules` | `(donor_group, recipient_group, component_type) -> is_compatible` |

## First Normal Form (1NF)

- Every column contains one atomic value.
- Contact information is stored in separate scalar columns.
- A request stores a numeric quantity instead of a list of units.
- Multiple units assigned to one request are represented by multiple `transfusions` rows.

## Second Normal Form (2NF)

- Every table has a single-column surrogate primary key, except the unique business key on compatibility rules.
- No non-key field depends on only part of a composite key.
- Repeating relationships such as donor-to-donation and request-to-transfusion are separated into their own tables.

## Third Normal Form (3NF)

- Hospital details are stored once in `hospitals`, not repeated in donors, patients, or units.
- Donor details are stored once in `donors`; `donations` stores only `donor_id`.
- A blood unit references its donation instead of copying donation notes or donor contact information.
- A request references a patient and hospital instead of copying their full details.
- Transfusions reference the request and unit, while the history-specific attributes remain in `transfusions`.
- Compatibility is stored as a relationship between blood groups and component type instead of embedded procedural logic.

## Why some attributes are repeated

`blood_group` appears in donors, patients, blood units, and requests because it is a fact about each individual business object at that point in the workflow. For example, a unit's tested blood group must remain available even if donor data is later corrected. `CHECK` constraints restrict values to the supported blood-group domain.

## Integrity controls

- Primary keys identify rows.
- Foreign keys prevent orphan records.
- Unique constraints protect hospital names, donor emails, medical-record numbers, and unit codes.
- Check constraints validate blood groups, statuses, quantities, and dates.
- The expiry trigger and fulfillment procedure enforce business rules that cannot be expressed by a simple column constraint.

