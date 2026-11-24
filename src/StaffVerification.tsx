import {useState} from 'react';
import {createClient,type SupabaseClient} from '@supabase/supabase-js';
import {client,friendly} from './lib/supabase';
import {Button,Notice} from './components/ui';
type Result={name:string;passed:boolean};
export default function StaffVerification(){
 const [running,setRunning]=useState(false),[results,setResults]=useState<Result[]>([]),[error,setError]=useState(''),[target,setTarget]=useState('');
 async function run(){
  setRunning(true);setResults([]);setError('');
  const suffix=crypto.randomUUID().replaceAll('-','').slice(0,12),username=`qa_staff_${suffix}`;
  const randomPassword=()=>Array.from(crypto.getRandomValues(new Uint8Array(32)),v=>v.toString(16).padStart(2,'0')).join('');
  const initial=randomPassword(),replacement=randomPassword();
  let id:string|undefined;
  const fresh=()=>createClient(import.meta.env.VITE_SUPABASE_URL,import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY,{auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}});
  const check=(condition:boolean,name:string)=>{setResults(current=>[...current,{name,passed:condition}]);if(!condition)throw new Error(name);};
  const admin=async(action:string,extra:Record<string,unknown>={},actor:SupabaseClient=client())=>actor.functions.invoke('admin-staff',{body:{action,user_id:id,...extra}});
  const signIn=(password:string)=>{const c=fresh();return c.auth.signInWithPassword({email:`${username}@staff.mobiledesk.local`,password}).then(r=>({...r,client:c}));};
  try{
   const ctx=await client().rpc('get_session_context');check(!ctx.error&&ctx.data?.staff?.role_id==='Owner','Existing Owner authorization');
   const invalid=await admin('create',{username,full_name:'Temporary staff verification',role_id:'Cashier',password:'short'});check(!!invalid.error,'Short initial password rejected');
   const created=await admin('create',{username,full_name:'Temporary staff verification',role_id:'Cashier',password:initial});check(!created.error,'Create staff through deployed admin function');
   const staff=await client().from('staff').select('id,role_id,is_active').eq('username',username).single();if(staff.error)throw staff.error;id=staff.data.id;setTarget(`${username} · ${id}`);check(staff.data.role_id==='Cashier'&&staff.data.is_active,'Created account has correct active Cashier role');
   const logged=await signIn(initial);check(!logged.error,'Created account signs in with its initial password');
   const denied=await admin('role',{role_id:'Owner'},logged.client);check(denied.error?.context?.status===403,'Cashier cannot promote itself or administer staff');
   const duplicate=await admin('create',{username,full_name:'Temporary staff verification',role_id:'Cashier',password:initial});check(!!duplicate.error,'Duplicate username/email is rejected');
   const role=await admin('role',{role_id:'Technician'});check(!role.error,'Owner changes Cashier to Technician');
   const current=await logged.client.rpc('get_session_context');check(!current.error&&current.data.staff.role_id==='Technician','Existing token sees live changed role');
   const invalidRole=await admin('role',{role_id:'Administrator'});check(!!invalidRole.error,'Invalid role is rejected');
   const restored=await admin('role',{role_id:'Cashier'});check(!restored.error,'Owner restores Cashier role');
   const disabled=await admin('disable');check(!disabled.error,'Owner disables staff account');
   const oldToken=await logged.client.rpc('get_session_context');check(!!oldToken.error,'Disabled account loses access with existing token');
   const blocked=await signIn(initial);check(!!blocked.error,'Disabled account cannot sign in again');
   const enabled=await admin('enable');check(!enabled.error,'Owner re-enables staff account');
   const enabledLogin=await signIn(initial);check(!enabledLogin.error,'Re-enabled account can sign in');
   const weakReset=await admin('password',{password:'short'});check(!!weakReset.error,'Short password reset is rejected');
   const reset=await admin('password',{password:replacement});check(!reset.error,'Owner resets staff password');
   const oldPassword=await signIn(initial);check(!!oldPassword.error,'Old password stops working after reset');
   const newPassword=await signIn(replacement);check(!newPassword.error,'New password signs in successfully');
   const lastCtx=await newPassword.client.rpc('get_session_context');check(!lastCtx.error&&lastCtx.data.staff.id===id&&lastCtx.data.staff.role_id==='Cashier','Reset account retains correct identity and permissions');
  }catch(e){setError(friendly(e));}
  finally{
   if(id){const disabled=await admin('disable');setResults(current=>[...current,{name:'Temporary account disabled pending removal',passed:!disabled.error}]);if(disabled.error)setError('Temporary account cleanup needs attention: '+friendly(disabled.error));}
   setRunning(false);
  }
 }
 return <section className="card"><h3>Staff account check</h3><p className="muted">Development check for create, login, role changes, disable/re-enable and password reset. Uses one temporary staff account and random passwords held only in memory. Your Owner account is not changed.</p><Notice>Start this check yourself. After completion, the temporary account is disabled and will be removed. Audit history remains.</Notice><Button disabled={running} onClick={()=>void run()}>{running?'Checking staff account…':'Run staff check'}</Button>{target&&<p className="hint">Test account: {target}</p>}{results.length>0&&<div className="table-wrap"><table><thead><tr><th>Check</th><th>Result</th></tr></thead><tbody>{results.map((r,i)=><tr key={i}><td>{r.name}</td><td><span className={`badge ${r.passed?'':'inactive'}`}>{r.passed?'PASS':'FAIL'}</span></td></tr>)}</tbody></table><p>{results.filter(r=>r.passed).length} passed · {results.filter(r=>!r.passed).length} failed</p></div>}{error&&<Notice error>{error}</Notice>}</section>;
}
