# ER Diagram

Paste the following Mermaid diagram into GitHub, Mermaid Live, or the Mermaid extension in VS Code.

```mermaid
erDiagram
    HOSPITALS ||--o{ PATIENTS : treats
    HOSPITALS ||--o{ DONATIONS : receives
    HOSPITALS ||--o{ BLOOD_UNITS : stores
    HOSPITALS ||--o{ BLOOD_REQUESTS : receives
    HOSPITALS ||--o{ TRANSFUSIONS : performs
    DONORS ||--o{ DONATIONS : makes
    DONATIONS ||--o{ BLOOD_UNITS : creates
    PATIENTS ||--o{ BLOOD_REQUESTS : submits
    BLOOD_REQUESTS ||--o{ TRANSFUSIONS : fulfills
    BLOOD_UNITS ||--o| TRANSFUSIONS : assigned_to
    COMPATIBILITY_RULES }o--o{ BLOOD_UNITS : validates

    HOSPITALS {
        bigint hospital_id PK
        varchar hospital_name UK
        varchar city
        char state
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
        varchar requested_blood_group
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
```

