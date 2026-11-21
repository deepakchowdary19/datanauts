DROP TABLE IF EXISTS transfusions, blood_requests, blood_units, donations, compatibility_rules, patients, donors, hospitals CASCADE;

CREATE TABLE hospitals (
    hospital_id BIGSERIAL PRIMARY KEY,
    hospital_name VARCHAR(120) NOT NULL UNIQUE,
    address VARCHAR(200) NOT NULL,
    city VARCHAR(80) NOT NULL,
    state CHAR(2) NOT NULL,
    phone VARCHAR(30),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE donors (
    donor_id BIGSERIAL PRIMARY KEY,
    first_name VARCHAR(60) NOT NULL,
    last_name VARCHAR(60) NOT NULL,
    date_of_birth DATE NOT NULL,
    phone VARCHAR(30),
    email VARCHAR(160) UNIQUE,
    blood_group VARCHAR(3) NOT NULL CHECK (blood_group IN ('O-','O+','A-','A+','B-','B+','AB-','AB+')),
    registration_date DATE NOT NULL DEFAULT CURRENT_DATE
);

CREATE TABLE patients (
    patient_id BIGSERIAL PRIMARY KEY,
    first_name VARCHAR(60) NOT NULL,
    last_name VARCHAR(60) NOT NULL,
    date_of_birth DATE NOT NULL,
    medical_record_number VARCHAR(40) NOT NULL UNIQUE,
    blood_group VARCHAR(3) NOT NULL CHECK (blood_group IN ('O-','O+','A-','A+','B-','B+','AB-','AB+')),
    hospital_id BIGINT NOT NULL REFERENCES hospitals(hospital_id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE compatibility_rules (
    rule_id BIGSERIAL PRIMARY KEY,
    donor_blood_group VARCHAR(3) NOT NULL CHECK (donor_blood_group IN ('O-','O+','A-','A+','B-','B+','AB-','AB+')),
    recipient_blood_group VARCHAR(3) NOT NULL CHECK (recipient_blood_group IN ('O-','O+','A-','A+','B-','B+','AB-','AB+')),
    component_type VARCHAR(20) NOT NULL DEFAULT 'WHOLE_BLOOD' CHECK (component_type IN ('WHOLE_BLOOD','RED_CELLS','PLASMA','PLATELETS')),
    is_compatible BOOLEAN NOT NULL,
    UNIQUE (donor_blood_group, recipient_blood_group, component_type)
);

CREATE TABLE donations (
    donation_id BIGSERIAL PRIMARY KEY,
    donor_id BIGINT NOT NULL REFERENCES donors(donor_id),
    hospital_id BIGINT NOT NULL REFERENCES hospitals(hospital_id),
    donation_date DATE NOT NULL DEFAULT CURRENT_DATE,
    screening_status VARCHAR(20) NOT NULL DEFAULT 'APPROVED' CHECK (screening_status IN ('PENDING','APPROVED','REJECTED')),
    notes TEXT
);

CREATE TABLE blood_units (
    unit_id BIGSERIAL PRIMARY KEY,
    donation_id BIGINT NOT NULL REFERENCES donations(donation_id),
    hospital_id BIGINT NOT NULL REFERENCES hospitals(hospital_id),
    unit_code VARCHAR(40) NOT NULL UNIQUE,
    blood_group VARCHAR(3) NOT NULL CHECK (blood_group IN ('O-','O+','A-','A+','B-','B+','AB-','AB+')),
    component_type VARCHAR(20) NOT NULL DEFAULT 'WHOLE_BLOOD' CHECK (component_type IN ('WHOLE_BLOOD','RED_CELLS','PLASMA','PLATELETS')),
    collection_date DATE NOT NULL,
    expiry_date DATE NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'AVAILABLE' CHECK (status IN ('AVAILABLE','RESERVED','USED','EXPIRED','DISCARDED')),
    CHECK (expiry_date > collection_date)
);

CREATE TABLE blood_requests (
    request_id BIGSERIAL PRIMARY KEY,
    patient_id BIGINT NOT NULL REFERENCES patients(patient_id),
    hospital_id BIGINT NOT NULL REFERENCES hospitals(hospital_id),
    requested_blood_group VARCHAR(3) NOT NULL CHECK (requested_blood_group IN ('O-','O+','A-','A+','B-','B+','AB-','AB+')),
    component_type VARCHAR(20) NOT NULL DEFAULT 'WHOLE_BLOOD' CHECK (component_type IN ('WHOLE_BLOOD','RED_CELLS','PLASMA','PLATELETS')),
    quantity_required INTEGER NOT NULL CHECK (quantity_required > 0),
    priority VARCHAR(10) NOT NULL DEFAULT 'NORMAL' CHECK (priority IN ('URGENT','HIGH','NORMAL')),
    status VARCHAR(20) NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','PARTIALLY_FULFILLED','FULFILLED','CANCELLED')),
    request_date TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE transfusions (
    transfusion_id BIGSERIAL PRIMARY KEY,
    request_id BIGINT NOT NULL REFERENCES blood_requests(request_id),
    unit_id BIGINT NOT NULL UNIQUE REFERENCES blood_units(unit_id),
    patient_id BIGINT NOT NULL REFERENCES patients(patient_id),
    hospital_id BIGINT NOT NULL REFERENCES hospitals(hospital_id),
    transfusion_date TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    volume_ml INTEGER CHECK (volume_ml > 0),
    outcome VARCHAR(20) NOT NULL DEFAULT 'COMPLETED' CHECK (outcome IN ('COMPLETED','CANCELLED','ADVERSE_EVENT')),
    notes TEXT
);

CREATE OR REPLACE FUNCTION mark_expired_unit()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.expiry_date < CURRENT_DATE AND NEW.status IN ('AVAILABLE', 'RESERVED') THEN
        NEW.status := 'EXPIRED';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_mark_expired_unit
BEFORE INSERT OR UPDATE ON blood_units
FOR EACH ROW EXECUTE FUNCTION mark_expired_unit();

CREATE OR REPLACE VIEW available_inventory AS
SELECT hospital_id, blood_group, component_type, COUNT(*) AS available_units
FROM blood_units
WHERE status = 'AVAILABLE' AND expiry_date >= CURRENT_DATE
GROUP BY hospital_id, blood_group, component_type;

