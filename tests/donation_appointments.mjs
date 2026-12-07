// Run only against a disposable database and corresponding test API.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createRequire } from 'node:module';
const { Pool } = createRequire(new URL('../api/package.json', import.meta.url))('pg');
if (!process.env.PORTAL_TEST_DATABASE_URL || !process.env.PORTAL_TEST_API_URL) throw new Error('Set PORTAL_TEST_DATABASE_URL and PORTAL_TEST_API_URL.');
const db = new Pool({connectionString: process.env.PORTAL_TEST_DATABASE_URL, max: 20});
const root = process.env.PORTAL_TEST_API_URL.replace(/\/$/, '');
const call = async (path, body, token=randomUUID()) => {
  const res = await fetch(root + path, {method:body?'POST':'GET',headers:{'Content-Type':'application/json','X-Client-Token':token},...(body?{body:JSON.stringify(body)}:{})});
  return {status:res.status,body:await res.json()};
};
const one = async (sql, args=[]) => (await db.query(sql,args)).rows[0];
try {
  const h=Number((await one("INSERT INTO hospitals(hospital_name,address,city,state,latitude,longitude) VALUES($1,'Test','Test','CA',37,-122) RETURNING hospital_id",[`Appointments ${randomUUID()}`])).hospital_id);
  const token=randomUUID();
  let response=await call(`/user/hospitals/${h}/donation-slots`);
  assert.equal(response.status,200);
  const day=[...new Set(response.body.map(x=>x.local_date))].find(date => response.body.filter(x=>x.local_date===date).length===8);
  assert.ok(day,'a full future day should be available');
  const slots=response.body.filter(x=>x.local_date===day);
  assert.equal(slots.length,8);
  const body={name:'Test donor',phone:'555',bloodGroup:'O-',hospitalId:h,appointmentAt:slots[0].appointment_at};
  const race=await Promise.all(Array.from({length:10},()=>call('/user/donation-requests',body,randomUUID())));
  assert.equal(race.filter(r=>r.status===201).length,1,'only one user can book the same slot');
  assert.equal(race.filter(r=>r.status===409).length,9);
  const rest=await Promise.all(slots.slice(1).map(slot=>call('/user/donation-requests',{...body,appointmentAt:slot.appointment_at},token)));
  assert.equal(rest.filter(r=>r.status===201).length,7,JSON.stringify(rest));
  const booked=await one("SELECT COUNT(*)::int AS n FROM donation_requests WHERE hospital_id=$1 AND (appointment_at AT TIME ZONE 'America/Los_Angeles')::date=$2 AND status='PENDING'",[h,day]);
  assert.equal(booked.n,8);
  response=await call(`/user/hospitals/${h}/donation-slots`);
  assert.ok(!response.body.some(x=>x.local_date===day),'full day should not be offered');
  const cancelId=rest[0].body.donation_request_id;
  assert.equal((await call(`/management/donations/${cancelId}/cancel`,{})).status,200);
  response=await call(`/user/hospitals/${h}/donation-slots`);
  assert.ok(response.body.some(x=>x.appointment_at===slots[1].appointment_at),'cancellation frees the slot');
  const requestList=await call('/user/my-requests',null,token);
  assert.ok(requestList.body.some(x=>x.appointment_at===slots[2].appointment_at));
  const unscheduled=await one("INSERT INTO donation_requests(donor_name,phone,blood_group,hospital_id) VALUES('Legacy','555','O-',$1) RETURNING donation_request_id",[h]);
  assert.equal((await call(`/management/donations/${unscheduled.donation_request_id}/complete`,{dateOfBirth:'1990-01-01',expiryDate:'2099-01-01',screened:true})).status,409);
  const taken=await call(`/management/donations/${unscheduled.donation_request_id}/schedule`,{appointmentAt:slots[0].appointment_at,doctorName:'Dr Test'});
  assert.equal(taken.status,409,'management cannot bypass slot limits');
  // A daily limit smaller than the number of slots is enforced even across concurrent distinct slots.
  const h2=Number((await one("INSERT INTO hospitals(hospital_name,address,city,state,latitude,longitude) VALUES($1,'Test','Test','CA',37,-122) RETURNING hospital_id",[`Daily capacity ${randomUUID()}`])).hospital_id);
  await db.query('UPDATE hospital_donation_settings SET daily_limit=2 WHERE hospital_id=$1',[h2]);
  const choices=(await call(`/user/hospitals/${h2}/donation-slots`)).body;
  const limitedDay=[...new Set(choices.map(x=>x.local_date))].find(date=>choices.filter(x=>x.local_date===date).length===8);
  assert.ok(limitedDay,'a complete future day should be offered before bookings');
  const limitedSlots=choices.filter(x=>x.local_date===limitedDay);
  const limitedRace=await Promise.all(limitedSlots.map(slot=>call('/user/donation-requests',{...body,hospitalId:h2,appointmentAt:slot.appointment_at})));
  assert.equal(limitedRace.filter(r=>r.status===201).length,2,JSON.stringify(limitedRace));
  assert.equal(limitedRace.filter(r=>r.status===409).length,6,JSON.stringify(limitedRace));
  const afterLimit=(await call(`/user/hospitals/${h2}/donation-slots`)).body;
  assert.ok(!afterLimit.some(x=>x.local_date===limitedDay),'day at capacity must not offer unused hours');
  console.log('PASS: slot race, configured daily limit, slot release, request history, management enforcement and appointment gating.');
} finally { await db.end(); }
