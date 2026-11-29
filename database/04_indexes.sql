CREATE INDEX IF NOT EXISTS idx_units_status_group ON blood_units(status, blood_group);
CREATE INDEX IF NOT EXISTS idx_units_hospital_expiry ON blood_units(hospital_id, expiry_date);
CREATE INDEX IF NOT EXISTS idx_requests_status_priority ON blood_requests(status, priority);
CREATE INDEX IF NOT EXISTS idx_requests_patient ON blood_requests(patient_id);
CREATE INDEX IF NOT EXISTS idx_transfusions_date ON transfusions(transfusion_date);

