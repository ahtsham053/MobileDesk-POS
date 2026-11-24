import {useState,type FormEvent} from 'react';
import {useQuery} from '@tanstack/react-query';
import {Pencil,Plus,Search,Tags,Trash2} from 'lucide-react';
import {Button,Notice,SuccessNotice} from './components/ui';
import {Field,Modal,useInventoryPost,type Posting} from './components/InventoryShared';
import PageHeadingIcon from './components/PageHeadingIcon';
import {client,friendly} from './lib/supabase';
import type {InventoryData} from './lib/inventory';
import './catalog-data.css';

type Kind='category'|'brand';
type Reference={id:string;name:string};
const labels:Record<Kind,string>={category:'Category',brand:'Brand'};
const plural:Record<Kind,string>={category:'Categories',brand:'Brands'};
async function loadCatalogData(){const {data,error}=await client().rpc('get_inventory',{p_search:'',p_product:null,p_offset:0});if(error)throw error;return data as InventoryData;}

export default function CatalogSetup({online}:{online:boolean}){
 const [kind,setKind]=useState<Kind>('category'),[search,setSearch]=useState(''),[editing,setEditing]=useState<Reference|null>(null),[deleting,setDeleting]=useState<Reference|null>(null);
 const posting=useInventoryPost(online),query=useQuery({queryKey:['inventory','catalog-board'],queryFn:loadCatalogData});
 const data=query.data,items:Reference[]=data?(kind==='category'?data.categories:data.brands):[];
 const filtered=items.filter(item=>item.name.toLowerCase().includes(search.trim().toLowerCase()));
 function openAdd(){posting.setError('');posting.setMessage('');setEditing({id:'',name:''});}
 function openEdit(record:Reference){posting.setError('');posting.setMessage('');setEditing(record);}
 function openDelete(record:Reference){posting.setError('');posting.setMessage('');setDeleting(record);}
 async function remove(){if(!deleting)return;const result=await posting.post('delete_catalog_reference',{p_kind:kind,p_id:deleting.id},`${labels[kind]} deleted`);if(result)setDeleting(null);}
 const count=(section:Kind)=>section==='category'?(data?.categories.length??0):(data?.brands.length??0);
 return <div className="catalog-data-page">
  <div className="page-title catalog-data-title"><div><h1><PageHeadingIcon><Tags size={22}/></PageHeadingIcon>CATALOG DATA</h1><p>Manage product categories and brands.</p></div><Button disabled={!online||!data} onClick={openAdd}><Plus size={16}/>Add {labels[kind]}</Button></div>
  {posting.message&&<SuccessNotice onDismiss={()=>posting.setMessage('')}>{posting.message}</SuccessNotice>}
  {query.error&&<Notice error>{friendly(query.error)}</Notice>}
  {!data&&query.isPending&&<Notice>Loading catalog data…</Notice>}
  {data&&<section className="catalog-data-card">
   <div className="catalog-data-tabs" role="tablist" aria-label="Catalog data types">{(['category','brand'] as Kind[]).map(section=><button type="button" role="tab" aria-selected={kind===section} className={kind===section?'selected':''} key={section} onClick={()=>{setKind(section);setSearch('');posting.setError('');}}>{plural[section]} <span>{count(section)}</span></button>)}</div>
   <div className="catalog-data-toolbar"><div className="search-input"><Search size={16}/><input aria-label={'Search '+plural[kind].toLowerCase()} placeholder={'Search '+plural[kind].toLowerCase()+'…'} value={search} onChange={e=>setSearch(e.target.value)}/></div><span>{filtered.length} {filtered.length===1?labels[kind].toLowerCase():plural[kind].toLowerCase()}</span></div>
   <div className="table-wrap catalog-data-table"><table><thead><tr><th>Name</th><th className="catalog-data-actions-heading">Actions</th></tr></thead><tbody>{filtered.map(record=><tr key={record.id}><td>{record.name}</td><td><div className="catalog-data-actions"><Button type="button" variant="outline" disabled={!online} onClick={()=>openEdit(record)}><Pencil size={14}/>Edit</Button><Button type="button" variant="danger" disabled={!online} onClick={()=>openDelete(record)}><Trash2 size={14}/>Delete</Button></div></td></tr>)}</tbody></table>{!filtered.length&&<p className="empty">{search?'No matching entries.':`No ${plural[kind].toLowerCase()} added yet.`}</p>}</div>
   <p className="catalog-data-note">Entries linked to products must be unlinked before they can be deleted.</p>
  </section>}
  {editing&&<Modal title={`${editing.id?'Edit':'Add'} ${labels[kind]}`} onClose={()=>setEditing(null)} busy={posting.busy}><ReferenceEditor kind={kind} record={editing.id?editing:null} posting={posting} online={online} onDone={()=>setEditing(null)}/></Modal>}
  {deleting&&<Modal title={`Delete ${labels[kind]}`} onClose={()=>setDeleting(null)} busy={posting.busy}><div className="catalog-data-confirm"><p>Delete <strong>{deleting.name}</strong>?</p><p>This cannot be deleted while it is linked to a product.</p>{posting.error&&<Notice error>{posting.error}</Notice>}<div className="catalog-data-actions"><Button type="button" variant="outline" disabled={posting.busy} onClick={()=>setDeleting(null)}>Cancel</Button><Button type="button" variant="danger" disabled={!online||posting.busy} onClick={()=>void remove()}><Trash2 size={14}/>{posting.busy?'Deleting…':'Delete'}</Button></div></div></Modal>}
 </div>;
}

function ReferenceEditor({kind,record,posting,online,onDone}:{kind:Kind;record:Reference|null;posting:Posting;online:boolean;onDone:()=>void}){
 const [name,setName]=useState(record?.name??'');
 async function submit(e:FormEvent<HTMLFormElement>){e.preventDefault();if(!name.trim()){posting.setError('Enter a name.');return;}const result=await posting.post('save_catalog',{p_kind:kind,p_data:{name:name.trim()},...(record?{p_id:record.id}:{})},`${labels[kind]} ${record?'updated':'added'}`);if(result)onDone();}
 return <form className="catalog-data-form" onSubmit={submit}><fieldset disabled={!online||posting.busy}><Field label={`${labels[kind]} name`} name="catalog-reference-name" value={name} onChange={setName} required/>{posting.error&&<Notice error>{posting.error}</Notice>}<div className="catalog-data-actions"><Button type="submit" disabled={!online||posting.busy}>{posting.busy?'Saving…':record?'Save changes':`Add ${labels[kind]}`}</Button><Button type="button" variant="outline" disabled={posting.busy} onClick={onDone}>Cancel</Button></div></fieldset></form>;
}
