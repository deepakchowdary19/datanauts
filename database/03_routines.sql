CREATE OR REPLACE FUNCTION expire_blood_units()
RETURNS INTEGER AS $$
DECLARE updated_count INTEGER;
BEGIN
    UPDATE blood_units
    SET status = 'EXPIRED'
    WHERE status IN ('AVAILABLE','RESERVED')
      AND expiry_date < CURRENT_DATE;
    GET DIAGNOSTICS updated_count = ROW_COUNT;
    RETURN updated_count;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fulfill_blood_request(p_request_id BIGINT, p_quantity INTEGER)
RETURNS INTEGER AS $$
DECLARE
    request_row blood_requests%ROWTYPE;
    selected_unit BIGINT;
    reserved_count INTEGER := 0;
BEGIN
    SELECT * INTO request_row FROM blood_requests
    WHERE request_id = p_request_id AND status IN ('PENDING','PARTIALLY_FULFILLED')
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Request % does not exist or is not fulfillable', p_request_id;
    END IF;

    FOR selected_unit IN
        SELECT bu.unit_id
        FROM blood_units bu
        JOIN compatibility_rules cr
          ON cr.donor_blood_group = bu.blood_group
         AND cr.recipient_blood_group = request_row.requested_blood_group
         AND cr.component_type = request_row.component_type
         AND cr.is_compatible
        WHERE bu.hospital_id = request_row.hospital_id
          AND bu.component_type = request_row.component_type
          AND bu.status = 'AVAILABLE'
          AND bu.expiry_date >= CURRENT_DATE
        ORDER BY bu.expiry_date, bu.unit_id
        LIMIT p_quantity
        FOR UPDATE OF bu SKIP LOCKED
    LOOP
        UPDATE blood_units SET status = 'RESERVED' WHERE unit_id = selected_unit;
        INSERT INTO transfusions (request_id, unit_id, patient_id, hospital_id, volume_ml)
        VALUES (p_request_id, selected_unit, request_row.patient_id, request_row.hospital_id, 450);
        UPDATE blood_units SET status = 'USED' WHERE unit_id = selected_unit;
        reserved_count := reserved_count + 1;
    END LOOP;

    UPDATE blood_requests
    SET status = CASE WHEN reserved_count >= request_row.quantity_required THEN 'FULFILLED'
                      WHEN reserved_count > 0 THEN 'PARTIALLY_FULFILLED'
                      ELSE status END
    WHERE request_id = p_request_id;

    RETURN reserved_count;
END;
$$ LANGUAGE plpgsql;

