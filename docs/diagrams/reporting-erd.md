# ERDs: the clinical source and the reporting layer

Both diagrams render on GitHub, and in VS Code with a Mermaid preview extension. The clinical one shows the links implied by column names: none is declared as a foreign key in the source (see `docs/data-diagnosis.md`). `source-erd.png` is the hand-drawn version with the checked relationships marked.

## 1. The clinical source (schema `clinical`, never written to)

```mermaid
erDiagram
    specialties ||--o{ providers : "specialty_id"
    departments ||--o{ providers : "department_id (current only)"
    patients ||--o{ encounters : "patient_id"
    providers ||--o{ encounters : "provider_id"
    departments |o--o{ encounters : "department_id (empty before 1 Jul 2025)"
    specialties ||--o{ encounters : "specialty_id (copy)"
    encounters ||--o{ diagnoses : "encounter_id"
    encounters ||--o{ procedures : "encounter_id"
    providers |o--o{ procedures : "provider_id"
    encounters |o--o{ billing : "encounter_id"

    specialties {
        int specialty_id PK
        text specialty_name
    }
    departments {
        int department_id PK
        text department_name
        int hospital_id
        text hospital_name
    }
    providers {
        int provider_id PK
        text full_name
        int specialty_id
        int department_id
        text npi
        bool active
        date hired_at
    }
    patients {
        int patient_id PK
        text first_name
        text last_name
        date date_of_birth
        text sex
        text city
        text region
        date registered_at
    }
    encounters {
        int encounter_id PK
        int patient_id
        int provider_id
        int department_id
        text visit_type
        date admission_date
        date discharge_date
        text admission_source
        text discharge_disposition
        int specialty_id
    }
    diagnoses {
        int diagnosis_id PK
        int encounter_id
        text icd10_code
        text icd10_description
        bool is_primary
        date diagnosed_at
    }
    procedures {
        int procedure_id PK
        int encounter_id
        text cpt_code
        text cpt_description
        date performed_at
        int provider_id
    }
    billing {
        int billing_id PK
        int encounter_id
        numeric charge_amount
        text payer_type
        date billed_at
        numeric paid_amount
        text payment_status
    }
```

## 2. The reporting layer (schema `reporting`)

Two fact tables at their own grain (ADR-001), the dimensions they share, two bridges for diagnoses and procedures (ADR-002), and a provider dimension with one row per department period (ADR-004). Every dimension has an Unknown row, so no fact row is dropped by a join. Pre-computed summaries for the four questions are built from these tables at each refresh (ADR-003) and are not shown.

```mermaid
erDiagram
    dim_date ||--o{ fact_encounter : "admission_date_key"
    dim_patient ||--o{ fact_encounter : "patient_key"
    dim_provider ||--o{ fact_encounter : "provider_key (version valid at admission)"
    dim_specialty ||--o{ fact_encounter : "specialty_key"
    dim_department ||--o{ fact_encounter : "department_key (at the visit)"
    fact_encounter ||--o{ bridge_encounter_diagnosis : "encounter_id"
    dim_diagnosis ||--o{ bridge_encounter_diagnosis : "diagnosis_key"
    fact_encounter ||--o{ bridge_encounter_procedure : "encounter_id"
    dim_procedure ||--o{ bridge_encounter_procedure : "procedure_key"
    dim_date ||--o{ fact_billing : "billed_date_key"
    dim_specialty ||--o{ fact_billing : "specialty_key"
    fact_encounter |o--o{ fact_billing : "encounter_id (empty if the encounter is missing)"
    dim_department ||--o{ dim_provider : "department_key"
    dim_specialty ||--o{ dim_provider : "specialty_key"

    fact_encounter {
        int encounter_id PK "from clinical.encounters"
        int patient_key FK
        int provider_key FK
        int specialty_key FK
        text specialty_source "encounter, provider or unknown"
        int department_key FK
        int admission_date_key FK
        date admission_date
        date discharge_date
        text visit_type
        bool is_discharged
        bool readmitted_30d "the brief's definition"
        bool readmitted_30d_inpatient "inpatient to inpatient"
    }
    fact_billing {
        int billing_id PK "from clinical.billing"
        int encounter_id "empty when the encounter doesn't exist"
        int specialty_key FK
        int billed_date_key FK
        date billed_at
        numeric charge_amount
        numeric paid_amount
        text payer_type
        text payment_status
    }
    dim_date {
        int date_key PK "yyyymmdd"
        date calendar_date
        date month_start
        int year
        int month
    }
    dim_patient {
        int patient_key PK
        int patient_id "from clinical.patients"
        date date_of_birth
        text sex
        text region
    }
    dim_provider {
        int provider_key PK
        int provider_id "from clinical.providers"
        text full_name
        int specialty_key FK
        int department_key FK
        date valid_from
        date valid_to "9999-12-31 while current"
        bool is_current
        text history_source "observed, inferred or current only"
    }
    dim_specialty {
        int specialty_key PK
        int specialty_id
        text specialty_name
    }
    dim_department {
        int department_key PK
        int department_id
        text department_name
        text hospital_name
    }
    dim_diagnosis {
        int diagnosis_key PK
        text icd10_code "one form: upper case, matched without the dot"
        text icd10_description
    }
    dim_procedure {
        int procedure_key PK
        text cpt_code
        text cpt_description
    }
    bridge_encounter_diagnosis {
        int encounter_id PK
        int diagnosis_key PK
        bool is_primary
        text code_as_written
    }
    bridge_encounter_procedure {
        int encounter_id PK
        int procedure_key PK
    }
```
Also drawn in Lucidchart: reporting-erd-lucid.png.

## Why a separate schema in the same database

The brief allows a separate schema or a separate database on existing infrastructure. A separate schema, `reporting`, in the same PostgreSQL database:

- **keeps the clinical tables untouched:** the reporting layer only reads `clinical` during the refresh, and never writes to it;
- **needs no link between databases:** a separate database would need `postgres_fdw` or `dblink` to read the clinical tables, an extra piece to set up, secure and explain, for no gain at this size;
- **keeps the load off business hours:** the refresh is the only time the clinical tables are read, and it runs on a documented schedule outside the hours the DBA protects (Part 3).

The cost: both live on one server, so a very heavy report could still compete with bedside systems for the same CPU. The summaries make the four questions small reads, which limits that; a separate server would remove it, but is new infrastructure, which the brief rules out this year.
