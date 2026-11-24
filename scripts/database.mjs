import pg from 'pg';
import {readFile,readdir} from 'node:fs/promises';
import {createHash} from 'node:crypto';
const action=process.argv[2];
if(!['migrate','test'].includes(action))throw new Error('Use node scripts/database.mjs migrate|test');
if(!process.env.MOBILEDESK_DATABASE_URL)throw new Error('Set MOBILEDESK_DATABASE_URL securely in this terminal. Do not put it in frontend env variables.');
if(action==='test'&&process.env.MOBILEDESK_TEST_DATABASE!=='1')throw new Error('Tests require a dedicated development database. Set MOBILEDESK_TEST_DATABASE=1 only after confirming the destination.');
const c=new pg.Client({connectionString:process.env.MOBILEDESK_DATABASE_URL});
try{
 await c.connect();
 if(action==='migrate'){
  await c.query('create schema if not exists private');
  await c.query('create table if not exists private.schema_migrations(name text primary key, hash text not null, applied_at timestamptz not null default now())');
  await c.query('alter table private.schema_migrations enable row level security');
  await c.query('revoke all on private.schema_migrations from public, anon, authenticated');
  for(const name of (await readdir('supabase/migrations')).filter(n=>n.endsWith('.sql')).sort()){
   const sql=await readFile(`supabase/migrations/${name}`,'utf8'), hash=createHash('sha256').update(sql).digest('hex');
   const previous=await c.query('select hash from private.schema_migrations where name=$1',[name]);
   if(previous.rowCount){if(previous.rows[0].hash!==hash)throw new Error(`Applied migration changed: ${name}`);console.log(`SKIP ${name}`);continue;}
   await c.query('begin');try{await c.query(sql);await c.query('insert into private.schema_migrations(name,hash) values($1,$2)',[name,hash]);await c.query('commit');console.log(`PASS ${name}`);}catch(e){await c.query('rollback');throw e;}
  }
 }else{
  for(const name of (await readdir('supabase/tests')).filter(n=>n.endsWith('.sql')).sort()){
   const result=await c.query(await readFile(`supabase/tests/${name}`,'utf8'));const statements=Array.isArray(result)?result:[result];const output=statements.flatMap(r=>r.rows??[]).flatMap(r=>Object.values(r)).filter(v=>typeof v==='string'&&/^(ok |not ok |1\.\.|#)/.test(v));
   console.log(output.join('\n'));if(output.some(v=>/^not ok |^# Looks like/.test(v)))throw new Error(`FAILED ${name}`);console.log(`PASS ${name}`);
  }
 }
}catch(e){console.error(e.message);process.exitCode=1;}finally{await c.end();}
