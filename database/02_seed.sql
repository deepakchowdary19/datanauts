INSERT INTO hospitals (hospital_name, address, city, state, phone) VALUES
('SJSU Medical Center', '1 Health Way', 'San Jose', 'CA', '408-555-0101'),
('Bay Area General Hospital', '200 Market Street', 'San Francisco', 'CA', '415-555-0102'),
('South Valley Hospital', '80 Main Street', 'Santa Clara', 'CA', '408-555-0103');

INSERT INTO donors (first_name, last_name, date_of_birth, phone, email, blood_group) VALUES
('Asha','Patel','1994-04-12','408-555-1001','asha@example.com','O-'),
('Daniel','Kim','1988-11-03','408-555-1002','daniel@example.com','O+'),
('Maria','Lopez','1991-07-22','408-555-1003','maria@example.com','A+'),
('James','Brown','1985-02-16','408-555-1004','james@example.com','B+'),
('Nina','Shah','1997-09-30','408-555-1005','nina@example.com','AB+');

INSERT INTO patients (first_name, last_name, date_of_birth, medical_record_number, blood_group, hospital_id) VALUES
('Olivia','Taylor','1975-03-08','MRN-1001','A+',1),
('Noah','Wilson','1968-06-19','MRN-1002','O+',1),
('Emma','Davis','1999-12-01','MRN-1003','B+',2),
('Liam','Thomas','1982-01-14','MRN-1004','AB+',3);

INSERT INTO compatibility_rules (donor_blood_group, recipient_blood_group, component_type, is_compatible)
SELECT d, r, 'WHOLE_BLOOD',
       CASE WHEN d = 'O-' THEN TRUE
            WHEN d = 'O+' AND r IN ('O+','A+','B+','AB+') THEN TRUE
            WHEN d = 'A-' AND r IN ('A-','A+','AB-','AB+') THEN TRUE
            WHEN d = 'A+' AND r IN ('A+','AB+') THEN TRUE
            WHEN d = 'B-' AND r IN ('B-','B+','AB-','AB+') THEN TRUE
            WHEN d = 'B+' AND r IN ('B+','AB+') THEN TRUE
            WHEN d = 'AB-' AND r IN ('AB-','AB+') THEN TRUE
            WHEN d = 'AB+' AND r = 'AB+' THEN TRUE
            ELSE FALSE END
FROM unnest(ARRAY['O-','O+','A-','A+','B-','B+','AB-','AB+']) AS d
CROSS JOIN unnest(ARRAY['O-','O+','A-','A+','B-','B+','AB-','AB+']) AS r;

INSERT INTO donations (donor_id, hospital_id, donation_date, screening_status) VALUES
(1,1,'2026-10-01','APPROVED'),(2,1,'2026-10-02','APPROVED'),
(3,2,'2026-10-03','APPROVED'),(4,2,'2026-10-04','APPROVED'),
(5,3,'2026-10-05','APPROVED');

INSERT INTO blood_units (donation_id, hospital_id, unit_code, blood_group, component_type, collection_date, expiry_date) VALUES
(1,1,'UNIT-O-0001','O-','WHOLE_BLOOD','2026-10-01','2026-12-30'),
(1,1,'UNIT-O-0002','O-','WHOLE_BLOOD','2026-10-01','2026-12-30'),
(2,1,'UNIT-O-0003','O+','WHOLE_BLOOD','2026-10-02','2026-12-31'),
(2,1,'UNIT-O-0004','O+','WHOLE_BLOOD','2026-10-02','2026-11-25'),
(3,2,'UNIT-A-0001','A+','WHOLE_BLOOD','2026-10-03','2026-12-31'),
(3,2,'UNIT-A-0002','A+','WHOLE_BLOOD','2026-10-03','2026-11-24'),
(4,2,'UNIT-B-0001','B+','WHOLE_BLOOD','2026-10-04','2026-12-31'),
(5,3,'UNIT-AB-0001','AB+','WHOLE_BLOOD','2026-10-05','2026-12-31'),
(1,1,'UNIT-O-0005','O-','WHOLE_BLOOD','2026-10-01','2026-11-10');

INSERT INTO blood_requests (patient_id, hospital_id, requested_blood_group, component_type, quantity_required, priority) VALUES
(1,1,'A+','WHOLE_BLOOD',2,'HIGH'),
(2,1,'O+','WHOLE_BLOOD',1,'NORMAL'),
(3,2,'B+','WHOLE_BLOOD',1,'URGENT'),
(4,3,'AB+','WHOLE_BLOOD',1,'NORMAL');

