import {createClient} from 'npm:@supabase/supabase-js@2.119.0';
const cors={'Access-Control-Allow-Origin':Deno.env.get('APP_ORIGIN')??'http://127.0.0.1:5173','Access-Control-Allow-Headers':'authorization,apikey,content-type,x-client-info','Access-Control-Allow-Methods':'POST,OPTIONS','Vary':'Origin','Cache-Control':'no-store'};
const reply=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,'Content-Type':'application/json'}});
Deno.serve(async req=>{
 if(req.method==='OPTIONS')return new Response('ok',{headers:cors});if(req.method!=='POST')return reply({error:'METHOD_NOT_ALLOWED'},405);
 const url=Deno.env.get('SUPABASE_URL')!;
 const caller=createClient(url,Deno.env.get('SUPABASE_PUBLISHABLE_KEY')??Deno.env.get('SUPABASE_ANON_KEY')!,{global:{headers:{Authorization:req.headers.get('Authorization')??''}},auth:{persistSession:false}});
 const {data:{user},error:invalid}=await caller.auth.getUser();if(invalid||!user)return reply({error:'UNAUTHORIZED'},401);
 const {data:ctx,error:denied}=await caller.rpc('get_session_context');if(denied||ctx?.staff?.role_id!=='Owner'||!ctx?.staff?.is_active)return reply({error:'PERMISSION_DENIED'},403);
 const admin=createClient(url,Deno.env.get('SUPABASE_SECRET_KEY')??Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false,autoRefreshToken:false}});
 const {data:paths,error}=await admin.rpc('claim_seller_upload_cleanup',{p_actor:user.id});if(error)return reply({error:'CLEANUP_CLAIM_FAILED'},400);
 if(!Array.isArray(paths)||paths.length===0)return reply({removed:0});
 const {error:failed}=await admin.storage.from('seller-documents').remove(paths);if(failed)return reply({error:'CLEANUP_RETRY_REQUIRED'},503);
 const {error:finish}=await admin.rpc('finish_seller_upload_cleanup',{p_actor:user.id,p_paths:paths});if(finish)return reply({error:'CLEANUP_RETRY_REQUIRED'},503);
 return reply({removed:paths.length});
});
