# Entity relationship diagram

This diagram reflects the current PostgreSQL schema, including multi-unit portal requests. The `compatibility_rules` table is matched by blood group and component in queries; it has no direct foreign key to a blood unit.

```mermaid
erDiagram
    HOSPITALS ||--o{ PATIENTS : treats
    HOSPITALS ||--o{ DONATIONS : receives
    HOSPITALS ||--o{ BLOOD_UNITS : stores
    HOSPITALS ||--o{ BLOOD_REQUESTS : receives
    HOSPITALS ||--o{ DONATION_REQUESTS : schedules
    HOSPITALS ||--o{ USER_BLOOD_REQUESTS : receives
    HOSPITALS ||--o{ TRANSFUSIONS : performs
    DONORS ||--o{ DONATIONS : makes
    DONATIONS ||--o{ BLOOD_UNITS : creates
    PATIENTS ||--o{ BLOOD_REQUESTS : has
    PATIENTS ||--o{ TRANSFUSIONS : receives
    BLOOD_REQUESTS ||--o{ TRANSFUSIONS : records
    BLOOD_UNITS ||--o| TRANSFUSIONS : historic_use
    BLOOD_UNITS o|--o{ DONATION_REQUESTS : result_unit
    BLOOD_UNITS o|--o{ USER_BLOOD_REQUESTS : original_source
    DONATION_REQUESTS o|--o{ USER_BLOOD_REQUESTS : donor_offer
    BLOOD_REQUESTS o|--o{ USER_BLOOD_REQUESTS : legacy_request
    TRANSFUSIONS o|--o{ USER_BLOOD_REQUESTS : historic_transfusion
    USER_BLOOD_REQUESTS ||--o{ USER_REQUEST_UNITS : reserves
    BLOOD_UNITS ||--o{ USER_REQUEST_UNITS : allocated

    HOSPITALS {
        bigint hospital_id PK
        varchar hospital_name UK
        varchar city
        float latitude
        float longitude
    }
    DONORS {
        bigint donor_id PK
        varchar first_name
        varchar last_name
        varchar blood_group
    }
    DONATIONS {
        bigint donation_id PK
        bigint donor_id FK
        bigint hospital_id FK
        date donation_date
    }
    BLOOD_UNITS {
        bigint unit_id PK
        bigint donation_id FK
        bigint hospital_id FK
        varchar unit_code UK
        varchar blood_group
        date expiry_date
        varchar status
    }
    PATIENTS {
        bigint patient_id PK
        bigint hospital_id FK
        varchar medical_record_number UK
        varchar blood_group
    }
    BLOOD_REQUESTS {
        bigint request_id PK
        bigint patient_id FK
        bigint hospital_id FK
        integer quantity_required
        varchar status
    }
    TRANSFUSIONS {
        bigint transfusion_id PK
        bigint request_id FK
        bigint unit_id FK
        bigint patient_id FK
        bigint hospital_id FK
    }
    COMPATIBILITY_RULES {
        bigint rule_id PK
        varchar donor_blood_group
        varchar recipient_blood_group
        varchar component_type
        boolean is_compatible
    }
    DONATION_REQUESTS {
        bigint donation_request_id PK
        bigint hospital_id FK
        bigint result_unit_id FK
        varchar blood_group
        varchar status
        timestamptz appointment_at
    }
    USER_BLOOD_REQUESTS {
        bigint user_request_id PK
        bigint hospital_id FK
        bigint unit_id FK
        bigint donation_request_id FK
        bigint legacy_request_id FK
        bigint transfusion_id FK
        integer quantity_requested
        varchar status
        timestamptz appointment_at
    }
    USER_REQUEST_UNITS {
        bigint user_request_id PK,FK
        bigint unit_id PK,FK
        varchar state
        timestamptz issued_at
    }
```

A portal request references either an original inventory unit or a donor offer; the check constraint requires exactly one. `user_request_units` records all units associated with a request and their state. Its partial unique index prevents a unit from being actively reserved or issued by two portal requests. Historic transfusion links remain for records created before multi-unit inventory fulfillment.
