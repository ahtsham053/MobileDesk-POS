import { useState } from 'react';
import { client, friendly } from '../lib/supabase';
import { Notice, SuccessNotice } from './ui';
export function ShopLogo({ writable }: { writable: boolean }) {
  const [busy,setBusy]=useState(false),[message,setMessage]=useState(''),[error,setError]=useState('');
  async function upload(file?:File){
    if(!file)return;
    setError('');setMessage('');
    if(!['image/png','image/jpeg','image/webp'].includes(file.type)||file.size>2*1024*1024){setError('Choose a PNG, JPEG or WebP image up to 2 MB.');return;}
    setBusy(true);
    try{const {error}=await client().storage.from('shop-assets').upload('logo',file,{upsert:true,contentType:file.type});if(error)throw error;setMessage('Shop logo saved.');}catch(e){setError(friendly(e));}finally{setBusy(false);}
  }
  return <div><label htmlFor="shop-logo">Shop logo</label><input id="shop-logo" type="file" accept="image/png,image/jpeg,image/webp" disabled={!writable||busy} onChange={e=>{void upload(e.target.files?.[0]);e.target.value='';}}/><p className="hint">PNG, JPEG or WebP · Maximum 2 MB</p>{busy&&<Notice>Uploading logo…</Notice>}{message&&<SuccessNotice onDismiss={()=>setMessage('')}>{message}</SuccessNotice>}{error&&<Notice error>{error}</Notice>}</div>;
}
