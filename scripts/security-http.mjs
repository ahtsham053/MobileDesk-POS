import {readFile,writeFile} from 'node:fs/promises';
import {createClient} from '@supabase/supabase-js';
const file='work/.qa-session.json', q=JSON.parse(await readFile(file,'utf8'));
const url=process.env.VITE_SUPABASE_URL,key=process.env.VITE_SUPABASE_PUBLISHABLE_KEY;
let passed=0;function check(ok,name){if(!ok)throw new Error('FAIL '+name);console.log('PASS '+name);passed++;}
const make=(token)=>createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false},...(token?{global:{headers:{Authorization:`Bearer ${token}`}}}:{})});
const suffix=q.folder.slice(0,8),seller=`pending/${q.folder}/owner-gateway.png`,cashierFile=`pending/${q.folder}/cashier-gateway.png`,repair=`qa/${q.folder}/probe-gateway.png`;
const photo=(c,bucket,path)=>c.functions.invoke('private-photo-download',{body:{bucket,path}});
const stage=process.argv[2];
if(stage==='before'){
 const owner=make(),cashier=make();
 for(const [c,name,role] of [[owner,'owner','Owner'],[cashier,'cashier','Cashier']]){
  const {data,error}=await c.auth.signInWithPassword({email:`qa_${name}_${suffix}@staff.mobiledesk.local`,password:q.password});if(error)throw error;q[name+'Token']=data.session.access_token;const r=await c.rpc('get_session_context');check(!r.error&&r.data.staff.role_id===role,`${role} authenticates with live role`);
 }
 await writeFile(file,JSON.stringify(q));
 const rows=await cashier.from('staff').select('*');check(!rows.error&&rows.data.length===1&&rows.data[0].id===q.cashierId,'Cashier sees only own staff record');
 const denied=await cashier.rpc('save_settings',{p_idempotency_key:crypto.randomUUID(),p_settings:{}});check(denied.error?.message.includes('PERMISSION_DENIED'),'Cashier cannot change settings');
 const image=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+k3l0AAAAASUVORK5CYII=','base64');
 for(const [c,bucket,path] of [[owner,'seller-documents',seller],[cashier,'seller-documents',cashierFile],[owner,'repair-photos',repair]]){const r=await c.storage.from(bucket).upload(path,image,{contentType:'image/png',cacheControl:'0'});check(!r.error||String(r.error.statusCode)==='409',`Upload ${bucket} ${c===owner?'Owner':'Cashier'}`);}
 const d=await photo(owner,'seller-documents',seller);check(!d.error&&d.data.size>0,'Owner authenticated seller download works');
 const cd=await cashier.storage.from('seller-documents').download(cashierFile,{cacheNonce:crypto.randomUUID()},{cache:'no-store'});check(!!cd.error,'Cashier cannot download own seller upload');
 const list=await cashier.storage.from('seller-documents').list(`pending/${q.folder}`);check(!!list.error||list.data.length===0,'Cashier cannot list seller photos');
 const sign=await owner.storage.from('seller-documents').createSignedUrl(seller,60);check(!!sign.error,'Seller signed URLs denied even to Owner');
 const raw=await owner.storage.from('seller-documents').download(seller);check(!!raw.error,'Direct seller downloads denied; gateway required');
 const rd=await photo(owner,'repair-photos',repair);check(!rd.error,'Authorized repair download works');
 const edge=await owner.functions.invoke('admin-staff',{body:{action:'invalid'}});check(edge.error?.context?.status===400,'Active Owner reaches validated admin function');
 const ce=await cashier.functions.invoke('admin-staff',{body:{action:'invalid'}});check(ce.error?.context?.status===403,'Cashier denied admin Edge Function');
}else if(stage==='after'){
 const owner=make(q.ownerToken),cashier=make(q.cashierToken);
 for(const [c,name] of [[owner,'Owner'],[cashier,'Cashier']]){
  const table=await c.from('staff').select('*');check(!table.error&&table.data.length===0,`Disabled ${name} old token cannot read staff`);
  const rpc=await c.rpc('get_session_context');check(rpc.error?.message.includes('STAFF_INACTIVE'),`Disabled ${name} old token denied RPC`);
  const edge=await c.functions.invoke('admin-staff',{body:{action:'invalid'}});check(edge.error?.context?.status===403,`Disabled ${name} old token denied Edge Function`);
 }
 const report=await owner.rpc('list_audit_events',{p_offset:0});check(report.error?.message.includes('PERMISSION_DENIED'),'Disabled Owner old token denied report');
 const raw=await owner.storage.from('seller-documents').download(seller);check(!!raw.error,'Disabled Owner denied direct seller download');
 const d=await photo(owner,'seller-documents',seller);check(!!d.error,'Disabled Owner old token denied seller download');
 const sign=await owner.storage.from('seller-documents').createSignedUrl(seller,60);check(!!sign.error,'Disabled Owner cannot issue new signed URL');
 const rd=await photo(owner,'repair-photos',repair);check(!!rd.error,'Disabled Owner old token denied repair download');
}else if(stage==='cleanup'){
 const owner=make(q.ownerToken);
 const s=await owner.storage.from('seller-documents').remove([seller,cashierFile,`pending/${q.folder}/owner.png`,`pending/${q.folder}/cashier.png`]);check(!s.error,'Seller test photos removed');
 const r=await owner.storage.from('repair-photos').remove([repair,`qa/${q.folder}/probe.png`]);check(!r.error,'Repair test photo removed');
}else throw new Error('Unknown stage');
console.log(`${passed} checks passed, 0 failed`);
