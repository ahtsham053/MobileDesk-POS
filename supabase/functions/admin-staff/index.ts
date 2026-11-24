import { createClient } from 'npm:@supabase/supabase-js@2.119.0';
const headers = { 'Access-Control-Allow-Origin': Deno.env.get('APP_ORIGIN') ?? 'http://127.0.0.1:5173', 'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info', 'Access-Control-Allow-Methods': 'POST, OPTIONS', 'Vary': 'Origin', 'Content-Type': 'application/json' };
const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), {status, headers});
Deno.serve(async req => {
 if(req.method==='OPTIONS')return new Response('ok',{headers});
 if(req.method!=='POST')return reply({error:'METHOD_NOT_ALLOWED'},405);
 const url=Deno.env.get('SUPABASE_URL')!, publicKey=Deno.env.get('SUPABASE_PUBLISHABLE_KEY')??Deno.env.get('SUPABASE_ANON_KEY')!;
 const authorization=req.headers.get('Authorization')??'';
 const caller=createClient(url,publicKey,{global:{headers:{Authorization:authorization}},auth:{persistSession:false}});
 const {data:{user},error:authError}=await caller.auth.getUser();
 if(authError||!user)return reply({error:'UNAUTHORIZED'},401);
 const {data:context,error:ctxError}=await caller.rpc('get_session_context');
 if(ctxError||context?.staff?.role_id!=='Owner'||!context?.staff?.is_active)return reply({error:'PERMISSION_DENIED'},403);
 // The privileged client is constructed only after JWT + live Owner validation.
 const admin=createClient(url,Deno.env.get('SUPABASE_SECRET_KEY')??Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false,autoRefreshToken:false}});
 try{
  const body=await req.json();
  const {action,user_id}=body;
  if(!['create','disable','enable','role','password'].includes(action))return reply({error:'INVALID_ACTION'},400);
  if(action!=='create'&&(!user_id||!/^[0-9a-f-]{36}$/i.test(user_id)))return reply({error:'INVALID_USER'},400);
  if(['create','role'].includes(action)&&!['Owner','Cashier','Technician'].includes(body.role_id))return reply({error:'INVALID_ROLE'},400);
  if(['create','password'].includes(action)&&(typeof body.password!=='string'||body.password.length<12||body.password.length>128))return reply({error:'PASSWORD_REQUIRES_12_TO_128_CHARACTERS'},400);
  const change=async(target:string)=>{const {error}=await admin.rpc('admin_staff_change',{p_actor:user.id,p_target:target,p_action:action,p_data:{username:body.username,full_name:body.full_name,role_id:body.role_id}});if(error)throw error;};
  if(action==='create'){
   if(typeof body.username!=='string'||!/^[a-z0-9][a-z0-9._-]{2,39}$/.test(body.username)||typeof body.full_name!=='string'||!body.full_name.trim()||body.full_name.length>100)return reply({error:'INVALID_STAFF_DETAILS'},400);
   const {data,error}=await admin.auth.admin.createUser({email:`${body.username}@staff.mobiledesk.local`,password:body.password,email_confirm:true});if(error)throw error;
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
  return reply({ok:true});
 }catch(error){const message=typeof error==='object'&&error&&'message' in error?String(error.message):'ADMIN_REQUEST_FAILED';return reply({error:message},400);}
});
