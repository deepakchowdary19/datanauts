// Run only with an isolated migrated database and its corresponding test API.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {createRequire} from 'node:module';
const require=createRequire(new URL('../api/package.json', import.meta.url));
const {Pool}=require('pg');
if(!process.env.PORTAL_TEST_DATABASE_URL || !process.env.PORTAL_TEST_API_URL) throw new Error('Set PORTAL_TEST_DATABASE_URL and PORTAL_TEST_API_URL for a disposable environment.');
const pool=new Pool({connectionString:process.env.PORTAL_TEST_DATABASE_URL,max:8});
const root=process.env.PORTAL_TEST_API_URL.replace(/\/$/,'');
async function api(path, body, token=randomUUID()) {const r=await fetch(`${root}${path}`,{method:body?'POST':'GET',headers:{'Content-Type':'application/json','X-Client-Token':token},...(body?{body:JSON.stringify(body)}:{})});return {status:r.status,body:await r.json()};}
const one=async (q,p=[]) => (await pool.query(q,p)).rows[0];
try {
 const suffix=randomUUID().slice(0,15);
 const hospital=await one("INSERT INTO hospitals(hospital_name,address,city,state,latitude,longitude) VALUES($1,'Test','Test','CA',37,-122) RETURNING hospital_id",[`Multi test ${suffix}`]);
 const h=Number(hospital.hospital_id);
 const donor=await one("INSERT INTO donors(first_name,last_name,date_of_birth,blood_group) VALUES('Test','Donor','1990-01-01','O-') RETURNING donor_id");
 const donation=await one("INSERT INTO donations(donor_id,hospital_id) VALUES($1,$2) RETURNING donation_id",[donor.donor_id,h]);
 for(let i=1;i<=3;i++) await pool.query("INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,collection_date,expiry_date) VALUES($1,$2,$3,'O-',CURRENT_DATE-1,CURRENT_DATE+10)",[donation.donation_id,h,`MULTI-${suffix}-${i}`]);
 const before=await one("SELECT count(*)::int AS n FROM blood_units WHERE hospital_id=$1 AND status='AVAILABLE'",[h]); assert.equal(before.n,3);
 const user1=randomUUID(),user2=randomUUID();
 const body={name:'Test recipient',phone:'555',bloodGroup:'A+',sourceType:'inventory',sourceId:h,quantity:2};
 const attempts=await Promise.all([api('/user/blood-requests',body,user1),api('/user/blood-requests',body,user2)]);
 assert.deepEqual(attempts.map(x=>x.status).sort(),[201,409]);
 const winner=attempts.findIndex(x=>x.status===201), id=attempts[winner].body.requestId, token=winner===0?user1:user2;
 assert.equal((await one('SELECT count(*)::int AS n FROM user_request_units WHERE user_request_id=$1 AND state=\'RESERVED\'',[id])).n,2);
 assert.equal((await one("SELECT count(*)::int AS n FROM blood_units WHERE hospital_id=$1 AND status='AVAILABLE'",[h])).n,1);
 let result=await api(`/management/blood/${id}/complete`,{}); assert.equal(result.status,409);
 const appointment=(await one("SELECT (((CURRENT_TIMESTAMP AT TIME ZONE 'America/Los_Angeles')::date+1)+time '10:00') AT TIME ZONE 'America/Los_Angeles' AS t")).t.toISOString();
 result=await api(`/management/blood/${id}/schedule`,{appointmentAt:appointment,doctorName:'Dr Test'}); assert.equal(result.status,200);
 result=await api('/user/my-requests',null,token); assert.equal(Number(result.body[0].quantity_requested),2); assert.equal(result.body[0].doctor_name,'Dr Test');
 result=await api(`/management/blood/${id}/complete`,{}); assert.equal(result.status,200);
 assert.equal((await one("SELECT count(*)::int AS n FROM user_request_units WHERE user_request_id=$1 AND state='ISSUED' AND issued_at IS NOT NULL",[id])).n,2);
 assert.equal((await one('SELECT count(*)::int AS n FROM transfusions t JOIN user_request_units ru ON ru.unit_id=t.unit_id WHERE ru.user_request_id=$1',[id])).n,0);
 result=await api(`/management/blood/${id}/complete`,{}); assert.equal(result.status,409);
 result=await api(`/reports/analytics?hospitalId=${h}`); assert.equal(result.status,200); assert.equal(result.body.reduce((n,r)=>n+r.units_issued,0),2);
 result=await api(`/reports/low-stock?hospitalId=${h}&threshold=1`); assert.ok(result.body.some(x=>x.blood_group==='AB+' && x.available_units===0));
 const slots=await api(`/user/hospitals/${h}/donation-slots`); assert.equal(slots.status,200);
 const offer=await api('/user/donation-requests',{name:'Test donor',phone:'555',bloodGroup:'O-',hospitalId:h,appointmentAt:slots.body[0].appointment_at}); assert.equal(offer.status,201);
 const offerId=Number(offer.body.donation_request_id),donorBody={...body,sourceType:'donor',sourceId:offerId};
 result=await api('/user/blood-requests',donorBody); assert.equal(result.status,409);
 result=await api('/user/blood-requests',{...donorBody,quantity:1}); assert.equal(result.status,201); const donorRequest=result.body.requestId;
 result=await api(`/management/blood/${donorRequest}/complete`,{}); assert.equal(result.status,409);
 const future=(await one("SELECT to_char(CURRENT_DATE+10,'YYYY-MM-DD') AS d")).d;
 result=await api(`/management/donations/${offerId}/complete`,{dateOfBirth:'1990-01-01',expiryDate:future,screened:true}); assert.equal(result.status,200);
 result=await api(`/management/blood/${donorRequest}/schedule`,{appointmentAt:appointment,doctorName:'Dr Test'}); assert.equal(result.status,200);
 result=await api(`/management/blood/${donorRequest}/complete`,{}); assert.equal(result.status,200);
 // All-or-nothing insufficient quantity does not create requests or reserve a partial allocation.
 const countBefore=(await one('SELECT COUNT(*)::int AS n FROM user_blood_requests WHERE hospital_id=$1',[h])).n;
 const availableBefore=(await one("SELECT COUNT(*)::int AS n FROM blood_units WHERE hospital_id=$1 AND status='AVAILABLE'",[h])).n;
 result=await api('/user/blood-requests',{...body,quantity:100}); assert.equal(result.status,409);
 assert.equal((await one('SELECT COUNT(*)::int AS n FROM user_blood_requests WHERE hospital_id=$1',[h])).n,countBefore);
 assert.equal((await one("SELECT COUNT(*)::int AS n FROM blood_units WHERE hospital_id=$1 AND status='AVAILABLE'",[h])).n,availableBefore);
 for(let i=4;i<=5;i++) await pool.query("INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,collection_date,expiry_date) VALUES($1,$2,$3,'O-',CURRENT_DATE-1,CURRENT_DATE+10)",[donation.donation_id,h,`MULTI-${suffix}-${i}`]);
 result=await api('/user/blood-requests',{...body,quantity:2}); assert.equal(result.status,201); const cancelId=result.body.requestId;
 result=await api(`/management/blood/${cancelId}/cancel`,{}); assert.equal(result.status,200);
 assert.equal((await one("SELECT COUNT(*)::int AS n FROM user_request_units WHERE user_request_id=$1 AND state='RELEASED'",[cancelId])).n,2);
 console.log('PASS: quantity reservation, contention, all-or-nothing failure, appointments, fulfillment, cancellation, donor offers, analytics, and zero stock.');
} finally {await pool.end();}
