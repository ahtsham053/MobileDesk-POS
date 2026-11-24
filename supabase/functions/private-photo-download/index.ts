import { createClient } from 'npm:@supabase/supabase-js@2.119.0';
const cors={'Access-Control-Allow-Origin':Deno.env.get('APP_ORIGIN')??'http://127.0.0.1:5173','Access-Control-Allow-Headers':'authorization,apikey,content-type,x-client-info','Access-Control-Allow-Methods':'POST,OPTIONS','Vary':'Origin','Access-Control-Expose-Headers':'X-Photo-Content-Type','Cache-Control':'no-store, private, max-age=0','Pragma':'no-cache'};
const error=(message:string,status:number)=>new Response(JSON.stringify({error:message}),{status,headers:{...cors,'Content-Type':'application/json'}});
Deno.serve(async req=>{
 if(req.method==='OPTIONS')return new Response('ok',{headers:cors});
 if(req.method!=='POST')return error('METHOD_NOT_ALLOWED',405);
 const url=Deno.env.get('SUPABASE_URL')!;
 const caller=createClient(url,Deno.env.get('SUPABASE_PUBLISHABLE_KEY')??Deno.env.get('SUPABASE_ANON_KEY')!,{global:{headers:{Authorization:req.headers.get('Authorization')??''}},auth:{persistSession:false}});
 const {data:{user},error:invalid}=await caller.auth.getUser();if(invalid||!user)return error('UNAUTHORIZED',401);
 const {data:ctx,error:denied}=await caller.rpc('get_session_context');if(denied||!ctx?.staff?.is_active)return error('PERMISSION_DENIED',403);
 let body;try{body=await req.json();}catch{return error('INVALID_REQUEST',400);}
 if(typeof body.path!=='string'||body.path.length>500||body.path.startsWith('/')||body.path.split('/').some((x:string)=>!x||x==='.'||x==='..'))return error('INVALID_PATH',400);
 if(body.bucket==='seller-documents'){
  if(!ctx.permissions.includes('seller.read')||ctx.staff.role_id!=='Owner')return error('PERMISSION_DENIED',403);
 }else if(body.bucket==='repair-photos'){
  const {data:allowed,error:photoDenied}=await caller.rpc('can_download_repair_photo',{p_path:body.path});
  if(photoDenied||allowed!==true)return error('PERMISSION_DENIED',403);
 }else return error('PERMISSION_DENIED',403);
 const admin=createClient(url,Deno.env.get('SUPABASE_SECRET_KEY')??Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false,autoRefreshToken:false}});
 const {data,error:missing}=await admin.storage.from(body.bucket).download(body.path);
 if(missing||!data)return error('PHOTO_NOT_FOUND',404);
 return new Response(data,{headers:{...cors,'Content-Type':'application/octet-stream','X-Photo-Content-Type':data.type||'application/octet-stream','Content-Disposition':'inline','X-Content-Type-Options':'nosniff'}});
});
