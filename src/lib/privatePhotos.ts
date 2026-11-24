import { client } from './supabase';
type PrivateBucket = 'seller-documents' | 'repair-photos';
export async function uploadPrivatePhoto(bucket: PrivateBucket, path: string, file: File) {
  const {data,error}=await client().storage.from(bucket).upload(path,file,{cacheControl:'0',upsert:false,contentType:file.type});
  if(error)throw error;return data;
}
export async function downloadPrivatePhoto(bucket: PrivateBucket, path: string) {
  const {data,error,response}=await client().functions.invoke('private-photo-download',{body:{bucket,path}});
  if(error)throw error;
  return new Blob([data],{type:response?.headers.get('X-Photo-Content-Type')??'application/octet-stream'});
}
// Call dispose() when the photo dialog closes or the component unmounts.
export async function privatePhotoPreview(bucket:PrivateBucket,path:string){
  const blob=await downloadPrivatePhoto(bucket,path),url=URL.createObjectURL(blob);
  return {url,dispose:()=>URL.revokeObjectURL(url)};
}
