-- Current inventory by hospital and blood group
SELECT h.hospital_name, bu.blood_group, COUNT(*) AS available_units
FROM blood_units bu
JOIN hospitals h ON h.hospital_id = bu.hospital_id
WHERE bu.status = 'AVAILABLE' AND bu.expiry_date >= CURRENT_DATE
GROUP BY h.hospital_name, bu.blood_group
ORDER BY h.hospital_name, bu.blood_group;

-- Requests with patient and hospital details
SELECT br.request_id,
       p.first_name || ' ' || p.last_name AS patient,
       h.hospital_name, br.requested_blood_group,
       br.quantity_required, br.priority, br.status
FROM blood_requests br
JOIN patients p ON p.patient_id = br.patient_id
JOIN hospitals h ON h.hospital_id = br.hospital_id
ORDER BY CASE br.priority WHEN 'URGENT' THEN 1 WHEN 'HIGH' THEN 2 ELSE 3 END, br.request_date;

-- Units expiring within seven days
SELECT unit_code, blood_group, expiry_date, status
FROM blood_units
WHERE expiry_date BETWEEN CURRENT_DATE AND CURRENT_DATE + INTERVAL '7 days'
ORDER BY expiry_date;

-- Low-stock groups: fewer than two available units
SELECT blood_group, COUNT(*) AS available_units
FROM blood_units
WHERE status = 'AVAILABLE' AND expiry_date >= CURRENT_DATE
GROUP BY blood_group
HAVING COUNT(*) < 2;

-- Usage history
SELECT h.hospital_name, p.first_name || ' ' || p.last_name AS patient,
       bu.unit_code, bu.blood_group, t.transfusion_date
FROM transfusions t
JOIN hospitals h ON h.hospital_id = t.hospital_id
JOIN patients p ON p.patient_id = t.patient_id
JOIN blood_units bu ON bu.unit_id = t.unit_id
ORDER BY t.transfusion_date DESC;

-- Performance test
EXPLAIN ANALYZE
SELECT unit_id FROM blood_units
WHERE hospital_id = 1 AND status = 'AVAILABLE'
  AND expiry_date >= CURRENT_DATE;

