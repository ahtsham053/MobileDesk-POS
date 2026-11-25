import { createClient } from 'npm:@supabase/supabase-js@2.119.0';
const allowedOrigins = new Set([
 'https://mobile-desk-pos.vercel.app',
 'http://127.0.0.1:5173',
 'http://localhost:5173',
 Deno.env.get('APP_ORIGIN') ?? '',
]);
const corsHeaders = (req: Request) => {
 const origin = req.headers.get('Origin');
 return {
  ...(origin && allowedOrigins.has(origin) ? { 'Access-Control-Allow-Origin': origin } : {}),
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Vary': 'Origin',
  'Content-Type': 'application/json',
 };
};
const reply = (req: Request, body: unknown, status = 200) => new Response(JSON.stringify(body), {status, headers: corsHeaders(req)});
const legacyStaffUsername=/^[a-z0-9][a-z0-9._-]{2,39}$/;
async function staffEmail(username:string){
 const normalized=username.trim().normalize('NFKC').toLowerCase();
 if(normalized.includes('@'))return normalized;
 if(legacyStaffUsername.test(normalized))return `${normalized}@staff.mobiledesk.local`;
 const digest=new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(normalized)));
 const suffix=Array.from(digest.slice(0,30),byte=>byte.toString(16).padStart(2,'0')).join('');
 return `u-${suffix}@staff.mobiledesk.local`;
}
Deno.serve(async req => {
 const headers = corsHeaders(req);
 if(req.method==='OPTIONS')return new Response('ok',{headers});
 if(req.method!=='POST')return reply(req,{error:'METHOD_NOT_ALLOWED'},405);
 const url=Deno.env.get('SUPABASE_URL')!, publicKey=Deno.env.get('SUPABASE_PUBLISHABLE_KEY')??Deno.env.get('SUPABASE_ANON_KEY')!;
 const authorization=req.headers.get('Authorization')??'';
 const caller=createClient(url,publicKey,{global:{headers:{Authorization:authorization}},auth:{persistSession:false}});
 const {data:{user},error:authError}=await caller.auth.getUser();
 if(authError||!user)return reply(req,{error:'UNAUTHORIZED'},401);
 const {data:context,error:ctxError}=await caller.rpc('get_session_context');
 if(ctxError||context?.staff?.role_id!=='Owner'||!context?.staff?.is_active)return reply(req,{error:'PERMISSION_DENIED'},403);
 // The privileged client is constructed only after JWT + live Owner validation.
 const admin=createClient(url,Deno.env.get('SUPABASE_SECRET_KEY')??Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false,autoRefreshToken:false}});
 try{
  const body=await req.json();
  const {action,user_id}=body;
  if(!['create','disable','enable','role','password'].includes(action))return reply(req,{error:'INVALID_ACTION'},400);
  if(action!=='create'&&(!user_id||!/^[0-9a-f-]{36}$/i.test(user_id)))return reply(req,{error:'INVALID_USER'},400);
  if(['create','role'].includes(action)&&!['Owner','Cashier','Technician'].includes(body.role_id))return reply(req,{error:'INVALID_ROLE'},400);
  if(['create','password'].includes(action)&&(typeof body.password!=='string'||body.password.length<6||body.password.length>128))return reply(req,{error:'PASSWORD_REQUIRES_6_TO_128_CHARACTERS'},400);
  const username=typeof body.username==='string'?body.username.trim().normalize('NFKC'):'';
  const change=async(target:string)=>{const {error}=await admin.rpc('admin_staff_change',{p_actor:user.id,p_target:target,p_action:action,p_data:{username,full_name:body.full_name,role_id:body.role_id}});if(error)throw error;};
  if(action==='create'){
   if(typeof body.username!=='string'||username.length<1||username.length>40||/[\u0000-\u001f\u007f]/.test(username)||typeof body.full_name!=='string'||!body.full_name.trim()||body.full_name.length>100)return reply(req,{error:'INVALID_STAFF_DETAILS'},400);
   const {data,error}=await admin.auth.admin.createUser({email:await staffEmail(username),password:body.password,email_confirm:true});if(error)throw error;
   try{await change(data.user.id);}catch(e){await admin.auth.admin.deleteUser(data.user.id);throw e;}
  }else if(action==='disable'){
   // Fail closed: disable database access and revoke sessions before Auth ban.
   await change(user_id);
   const {error}=await admin.auth.admin.updateUserById(user_id,{ban_duration:'876000h'});if(error)throw error;
  }else if(action==='enable'){
   const {error}=await admin.auth.admin.updateUserById(user_id,{ban_duration:'none'});if(error)throw error;await change(user_id);
  }else if(action==='password'){
   await change(user_id);const {error}=await admin.auth.admin.updateUserById(user_id,{password:body.password});if(error)throw error;
  }else await change(user_id);
  return reply(req,{ok:true});
 }catch(error){const message=typeof error==='object'&&error&&'message' in error?String(error.message):'ADMIN_REQUEST_FAILED';return reply(req,{error:message},400);}
});
