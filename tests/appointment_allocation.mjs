// Run only against a disposable database and corresponding test API.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createRequire } from 'node:module';
const { Pool }=createRequire(new URL('../api/package.json',import.meta.url))('pg');
const db=new Pool({connectionString:process.env.PORTAL_TEST_DATABASE_URL});
const root=process.env.PORTAL_TEST_API_URL.replace(/\/$/,'');
const call=async(path,body)=>{const r=await fetch(root+path,{method:'POST',headers:{'Content-Type':'application/json','X-Client-Token':randomUUID()},body:JSON.stringify(body)});return {status:r.status,body:await r.json()};};
const one=async(sql,args=[]) => (await db.query(sql,args)).rows[0];
try {
 const suffix=randomUUID().slice(0,8);
 const h=Number((await one("INSERT INTO hospitals(hospital_name,address,city,state,latitude,longitude) VALUES($1,'Test','Test','CA',37,-122) RETURNING hospital_id",[`FEFO ${suffix}`])).hospital_id);
 const d=await one("INSERT INTO donors(first_name,last_name,date_of_birth,blood_group) VALUES('Test','Donor','1990-01-01','O-') RETURNING donor_id");
 const donation=await one("INSERT INTO donations(donor_id,hospital_id) VALUES($1,$2) RETURNING donation_id",[d.donor_id,h]);
 const addUnit=async(label,days)=>one("INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,collection_date,expiry_date) VALUES($1,$2,$3,'O-',CURRENT_DATE-1,CURRENT_DATE+$4::int) RETURNING unit_id",[donation.donation_id,h,`FEFO-${suffix}-${label}`,days]);
 const initial=await addUnit('initial',9);
 let response=await call('/user/blood-requests',{name:'Test',phone:'555',bloodGroup:'A+',sourceType:'inventory',sourceId:h,quantity:1});
 assert.equal(response.status,201); const requestId=response.body.requestId;
 const earlier=await addUnit('earlier',4);
 assert.equal((await call(`/management/blood/${requestId}/complete`,{})).status,409);
 const tomorrow=(await one("SELECT (((CURRENT_TIMESTAMP AT TIME ZONE 'America/Los_Angeles')::date+1)+time '10:00') AT TIME ZONE 'America/Los_Angeles' AS t")).t.toISOString();
 response=await call(`/management/blood/${requestId}/schedule`,{appointmentAt:tomorrow,doctorName:'Dr Test'}); assert.equal(response.status,200,JSON.stringify(response));
 assert.equal((await one("SELECT unit_id FROM user_request_units WHERE user_request_id=$1 AND state='RESERVED'",[requestId])).unit_id,earlier.unit_id);
 assert.equal((await one('SELECT status FROM blood_units WHERE unit_id=$1',[initial.unit_id])).status,'AVAILABLE');
 const tooLate=(await one("SELECT (((CURRENT_TIMESTAMP AT TIME ZONE 'America/Los_Angeles')::date+20)+time '10:00') AT TIME ZONE 'America/Los_Angeles' AS t")).t.toISOString();
 response=await call(`/management/blood/${requestId}/schedule`,{appointmentAt:tooLate,doctorName:'Dr Test'}); assert.equal(response.status,409);
 assert.equal((await one("SELECT unit_id FROM user_request_units WHERE user_request_id=$1 AND state='RESERVED'",[requestId])).unit_id,earlier.unit_id,'failed reschedule preserves reservation');
 assert.equal((await call(`/management/blood/${requestId}/complete`,{})).status,200);
 console.log('PASS: appointment gating, earliest-expiry reallocation and failed-reschedule rollback.');
} finally {await db.end();}
