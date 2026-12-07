// Run against a disposable migrated database. Set MANAGEMENT_TEST_DATABASE_URL explicitly.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createRequire } from 'node:module';
const require = createRequire(new URL('../api/package.json', import.meta.url));
const { Pool } = require('pg');
if (!process.env.MANAGEMENT_TEST_DATABASE_URL) throw new Error('Set MANAGEMENT_TEST_DATABASE_URL to a disposable test database.');
const pool = new Pool({ connectionString: process.env.MANAGEMENT_TEST_DATABASE_URL, max: 4 });
const one = async (sql, args = []) => (await pool.query(sql, args)).rows[0];
try {
  const suffix = randomUUID().slice(0, 20);
  const hospital = await one("INSERT INTO hospitals(hospital_name,address,city,state) VALUES($1,'Test','Test','CA') RETURNING hospital_id", [`Concurrency ${suffix}`]);
  const donor = await one("INSERT INTO donors(first_name,last_name,date_of_birth,blood_group) VALUES('Test','Donor','1990-01-01','O-') RETURNING donor_id");
  const donation = await one("INSERT INTO donations(donor_id,hospital_id) VALUES($1,$2) RETURNING donation_id", [donor.donor_id, hospital.hospital_id]);
  const unit = await one("INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,collection_date,expiry_date) VALUES($1,$2,$3,'O-',CURRENT_DATE-1,CURRENT_DATE+7) RETURNING unit_id", [donation.donation_id, hospital.hospital_id, `CONC-${suffix}`]);
  const request = await one("SELECT reserve_user_blood('inventory',$1,'A+','Concurrency Patient','555') AS id", [unit.unit_id]);
  await pool.query("UPDATE user_blood_requests SET appointment_at=CURRENT_TIMESTAMP,doctor_name='Test doctor' WHERE user_request_id=$1", [request.id]);
  const attempts = await Promise.allSettled([1, 2].map(() => pool.query("SELECT fulfill_portal_request($1)", [request.id])));
  assert.equal(attempts.filter(x => x.status === 'fulfilled').length, 1);
  assert.equal(attempts.filter(x => x.status === 'rejected').length, 1);
  assert.equal(Number((await one("SELECT COUNT(*) AS n FROM user_request_units WHERE unit_id=$1 AND state='ISSUED'", [unit.unit_id])).n), 1);
  const offer = await one("INSERT INTO donation_requests(donor_name,phone,blood_group,hospital_id) VALUES('Concurrency Donor','555','O-',$1) RETURNING donation_request_id", [hospital.hospital_id]);
  await pool.query("SELECT schedule_portal_appointment('donations',$1,(SELECT appointment_at FROM available_donation_slots($2) LIMIT 1),'Test doctor')", [offer.donation_request_id, hospital.hospital_id]);
  const donations = await Promise.allSettled([1, 2].map(() => pool.query("SELECT complete_portal_donation($1,'1990-01-01',CURRENT_DATE+7,TRUE)", [offer.donation_request_id])));
  assert.equal(donations.filter(x => x.status === 'fulfilled').length, 1);
  assert.equal(donations.filter(x => x.status === 'rejected').length, 1);
  assert.equal(Number((await one('SELECT COUNT(*) AS n FROM blood_units WHERE unit_code=$1', [`PORTAL-DONATION-${offer.donation_request_id}`])).n), 1);
  console.log('PASS: concurrent blood and donation completion each produce exactly one issue or donation.');
} finally { await pool.end(); }
