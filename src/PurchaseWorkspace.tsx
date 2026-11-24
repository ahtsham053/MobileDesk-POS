import { useEffect, useState, type FormEvent } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { PackageCheck, Plus, Printer, ReceiptText, Smartphone, Truck, X } from 'lucide-react';
import { Button, Notice } from './components/ui';
import { Field, Select, Textarea, Modal, Feedback, useInventoryPost, buckets, type Posting } from './components/InventoryShared';
import { client, friendly } from './lib/supabase';
import { money, paisa, amount } from './lib/money';
import { lineTotal, parseUnits, type InventoryData, type PurchaseData, type Order, type Receipt, type Product, type Return } from './lib/inventory';
import { uploadPrivatePhoto } from './lib/privatePhotos';
import PageHeadingIcon from './components/PageHeadingIcon';
import { ReceiptPage } from './components/ReceiptPage';
import './commerce-board.css';
import './phone-unit-fields.css';
function previewMoney(value:string){try{return money(value);}catch{return '—';}}
function minSalePrice(value:string){if(!/^\d+(\.\d{1,4})?$/.test(value))return value;const [whole,fraction='']=value.split('.');let cents=BigInt(whole)*100n+BigInt(fraction.padEnd(2,'0').slice(0,2));if([...fraction.slice(2)].some(digit=>digit!=='0'))cents+=1n;return `${cents/100n}.${(cents%100n).toString().padStart(2,'0')}`;}
async function loadPurchaseInventory():Promise<InventoryData>{const fetchPage=async(offset:number)=>{const {data,error}=await client().rpc('get_inventory',{p_search:'',p_product:null,p_offset:offset});if(error)throw error;return data as InventoryData;};const first=await fetchPage(0),pageCount=Math.ceil(first.product_count/50),remaining=await Promise.all(Array.from({length:Math.max(0,pageCount-1)},(_,index)=>fetchPage((index+1)*50)));const products=[...first.products,...remaining.flatMap(page=>page.products)];return {...first,products:[...new Map(products.map(product=>[product.id,product])).values()]};}
type Props = {
    online: boolean;
    owner: boolean;
    usedBuy: boolean;
    standaloneUsed?: boolean;
};
type UsedReceipt = {
    id: string;
    number: string;
    date: string;
    total: string;
    paid: string;
    due: string;
    seller_name: string;
    mobile: string;
    masked_cnic: string;
    product_name: string;
    identifiers: string[];
};
export default function PurchaseWorkspace({ online, owner, usedBuy, standaloneUsed=false }: Props) {
    const navigate=useNavigate();
    const [params, setParams] = useSearchParams(), requestedTab=params.get('tab'), tab=standaloneUsed?'used':requestedTab==='orders'?'receive':requestedTab??(owner?'suppliers':'used'), phoneOnly=params.get('phone')==='1';
    useEffect(()=>{if(!standaloneUsed&&requestedTab==='used')navigate('/used-phone-purchase',{replace:true});else if(requestedTab==='orders')setParams({tab:'receive'},{replace:true});},[navigate,requestedTab,setParams,standaloneUsed]);
    const [selectedSupplier,setSelectedSupplier]=useState(''),[supplierSearch,setSupplierSearch]=useState('');
    const [page, setPage] = useState(0), [dialog, setDialog] = useState(''), [showUsedForm,setShowUsedForm]=useState(false), [order, setOrder] = useState<Order | undefined>(), [receipt, setReceipt] = useState<Receipt | null>(null), [printUsed, setPrintUsed] = useState<UsedReceipt | null>(null), [refund, setRefund] = useState<Return | null>(null);
    const posting = useInventoryPost(online);

    const inv = useQuery({ queryKey: ['inventory', 'purchase-picker'], queryFn: loadPurchaseInventory });
    const q = useQuery({ queryKey: ['purchases', page], enabled: owner, queryFn: async () => { const { data, error } = await client().rpc('get_purchases', { p_offset: page * 50 }); if (error)
            throw error; return data as PurchaseData; } });
    const methods = useQuery({ queryKey: ['inventory', 'payment-methods'], enabled: !owner, queryFn: async () => { const { data, error } = await client().from('payment_methods').select('id,name,affects_cash_drawer').eq('is_active', true); if (error)
            throw error; return data ?? []; } });
    const data = q.data, products = inv.data?.products ?? [], name = (id: string) => products.find(p => p.id === id)?.name ?? id;
    const activeSupplier=data?.suppliers.find(s=>s.id===selectedSupplier)??data?.suppliers[0];
    const supplierReceipts=data?.receipts.filter(r=>r.supplier_id===activeSupplier?.id)??[];
    const receivingOrder=order&&['approved','partially_received'].includes(order.status)?order:undefined;
    async function usedReceipt(id: string) { try {
        const { data, error } = await client().rpc('get_used_purchase', { p_receipt: id });
        if (error)
            throw error;
        setPrintUsed(data);
    }
    catch (e) {
        posting.setError(friendly(e));
    } }
    return <div className={"commerce-board purchases-board purchases-"+tab}><div className="page-title finance-title"><div><span className="eyebrow">{standaloneUsed?'PHONE PURCHASE':'PURCHASING & RECEIVING'}</span><h1><PageHeadingIcon>{tab==='suppliers'?<Truck size={22}/>:tab==='receive'?<PackageCheck size={22}/>:tab==='used'?<Smartphone size={22}/>:<ReceiptText size={22}/>}</PageHeadingIcon>{tab==='suppliers'?'Suppliers directory & profile':tab==='receive'?'Receive purchase':tab==='used'?'Used-phone purchase':'Receipts & transaction history'}</h1><p>{standaloneUsed?'Record a used mobile, inspect its condition and save the purchase details.':'Receive stock and manage supplier accounts.'}</p></div>{standaloneUsed&&usedBuy&&!showUsedForm?<Button onClick={()=>setShowUsedForm(true)}><Plus size={17}/>Add Used Mobile</Button>:owner&&!standaloneUsed?<Button onClick={() => setDialog('supplier')}><Plus size={17}/>Add supplier</Button>:null}</div>{!standaloneUsed&&<div className="tabs finance-tabs">{(owner ? [['suppliers', 'Suppliers'], ['receive', 'Receive purchase'], ['history', 'Receipts & returns']] : []).map(([id, label]) => <button key={id} className={tab === id ? 'selected' : ''} onClick={() => setParams({ tab: id })}>{label}</button>)}</div>}<Feedback posting={posting}/>{(q.error || inv.error) && <Notice error>{friendly(q.error ?? inv.error)}</Notice>}{inv.isPending && <Notice>Loading catalog…</Notice>}
 {data && owner && <>
 {tab === 'suppliers' && <section className="card supplier-profile-board"><div className="supplier-profile-layout"><aside className="supplier-directory"><div className="search-input"><input aria-label="Search suppliers" placeholder="Search suppliers…" value={supplierSearch} onChange={e=>setSupplierSearch(e.target.value)}/></div><div className="supplier-directory-list">{data.suppliers.filter(s=>s.name.toLowerCase().includes(supplierSearch.toLowerCase())).map(s=><button type="button" key={s.id} className={activeSupplier?.id===s.id?'selected':''} onClick={()=>setSelectedSupplier(s.id)}><Truck size={18}/><span><strong>{s.name}</strong><small>{s.mobile||'Supplier account'}</small></span></button>)}{!data.suppliers.length&&<p className="empty">No suppliers yet. Add your first supplier.</p>}</div></aside><div className="supplier-profile-content">{activeSupplier?<><div className="supplier-profile-header"><div className="supplier-store-icon"><Truck size={29}/></div><div><h2>{activeSupplier.name}</h2><p>Supplier account</p><span>{activeSupplier.mobile||'No contact number'}</span></div><Button variant="outline" asChild><Link to={'/ledger?tab=parties&party='+activeSupplier.id}>View account</Link></Button></div><div className="supplier-profile-metrics"><div><span>Purchase receipts on this page</span><strong>{supplierReceipts.length}</strong></div><div><span>Received value on this page</span><strong>{previewMoney(supplierReceipts.reduce((sum,r)=>sum+Number(r.total),0).toFixed(2))}</strong></div><div className="payable"><span>{paisa(activeSupplier.payable)<0n?'Supplier credit':'Outstanding payable'}</span><strong>{money(activeSupplier.payable.replace('-',''))}</strong></div></div><div className="tabs"><button className="selected">Purchases</button><Button variant="outline" asChild><Link to={'/ledger?tab=payment&party='+activeSupplier.id+'&side=payable'}>Payments & statement</Link></Button></div><div className="table-wrap"><table><thead><tr><th>Date</th><th>Purchase no.</th><th>Items</th><th className="amount">Total</th><th className="amount">Cleared</th><th className="amount">Payable</th></tr></thead><tbody>{supplierReceipts.map(r=><tr key={r.id}><td>{r.business_date}</td><td><button type="button" className="text-button" onClick={()=>{setReceipt(r);setDialog('receipt');}}>{r.number}</button></td><td>{r.lines.reduce((sum,l)=>sum+l.qty,0)}</td><td className="amount">{money(r.total)}</td><td className="amount">{previewMoney(Math.max(0,Number(r.total)-Number(r.due)).toFixed(2))}</td><td className="amount">{money(r.due)}</td></tr>)}</tbody></table>{!supplierReceipts.length&&<p className="empty">No received purchases on this page for this supplier.</p>}</div></>:<p className="empty">Select a supplier to view their profile.</p>}</div></div></section>}
 {tab === 'receive' && <section className="card"><div className="card-heading"><h3>{phoneOnly?'Receive new mobile':'New purchase / receive now'}</h3>{receivingOrder&&<Button type="button" variant="outline" onClick={()=>setOrder(undefined)}><Plus size={15}/>New purchase / receive now</Button>}</div>{!phoneOnly&&data.orders.some(o=>['approved','partially_received'].includes(o.status))&&<div className="purchase-order-picker"><label htmlFor="receiving-order">Or receive an existing order</label><select id="receiving-order" value={receivingOrder?.id??''} onChange={e=>setOrder(data.orders.find(o=>o.id===e.target.value))}><option value="">Choose an existing order…</option>{data.orders.filter(o=>['approved','partially_received'].includes(o.status)).map(o=><option key={o.id} value={o.id}>{o.number} · {data.suppliers.find(s=>s.id===o.supplier_id)?.name}</option>)}</select></div>}<PurchaseEditor key={'receipt-'+(receivingOrder?.id??'direct')+(phoneOnly?'-phone':'')} products={products} suppliers={data.suppliers} methods={data.methods} order={receivingOrder} receiving phoneOnly={phoneOnly} posting={posting} online={online} onDone={()=>{setOrder(undefined);setParams({tab:'history'});}}/></section>}
 {tab === 'history' && <><section className="card"><h3>Purchase receipts</h3><div className="table-wrap"><table className="purchase-receipts-table"><thead><tr><th>Receipt</th><th>Supplier / invoice</th><th>Total</th><th>Due</th><th /></tr></thead><tbody>{data.receipts.map(r => <tr key={r.id}><td>{r.number}<small>{r.business_date}</small></td><td>{r.supplier_name}<small>{r.supplier_invoice}</small></td><td className="amount">{money(r.total)}</td><td className="amount">{money(r.due)}</td><td><div className={r.kind==='used_phone'?'row-actions used-phone-row-actions':'row-actions'}><Button variant="outline" onClick={() => { setReceipt(r); setDialog('receipt'); }}>View / print</Button>{r.kind !== 'used_phone' && <Button variant="outline" onClick={() => { setReceipt(r); setDialog('return'); }}>Return</Button>}{r.kind === 'used_phone' && <><Button variant="outline" onClick={() => void usedReceipt(r.id)}>Used receipt</Button></>}</div></td></tr>)}</tbody></table>{data.receipts.length === 0 && <p className="empty">No purchases received yet.</p>}</div></section><section className="card"><h3>Supplier returns</h3>{data.returns.map(r => <div className="purchase-order supplier-return-slip" key={r.id}><div className="card-heading"><strong>{r.number}</strong><span className="badge">{r.reversed ? 'Reversed' : 'Posted'}</span></div><p>{r.reason}</p><div className="account-tiles"><div><span>Return value</span><strong>{money(r.total)}</strong></div><div><span>Applied to purchase</span><strong>{money(r.applied)}</strong></div><div><span>Available supplier credit</span><strong>{money(r.available)}</strong></div></div>{!r.reversed && <div className="row-actions">{r.source_id && paisa(r.available) > 0n && <Button disabled={posting.busy || !online} onClick={() => setRefund(r)}>Receive supplier refund</Button>}<Button variant="outline" disabled={posting.busy || !online} onClick={() => { const reason = prompt('Reason for reversing ' + r.number); if (reason)
            void posting.post('reverse_purchase_return', { p_return: r.id, p_reason: reason }, 'Supplier return reversed'); }}>Reverse return</Button></div>}</div>)}{!data.returns.length && <p className="empty">No supplier returns yet.</p>}</section></>}
 {tab === 'history' && <div className="inventory-pagination"><span>Page {page + 1} · 50 documents per page</span><Button variant="outline" disabled={page === 0} onClick={() => setPage(page - 1)}>Previous</Button><Button variant="outline" disabled={Math.max(data.receipts.length, data.returns.length) < 50} onClick={() => setPage(page + 1)}>Next</Button></div>}
 </>}
 {tab === 'used' && owner && <details className="private-upload-maintenance"><summary>Private upload maintenance</summary><p className="muted">Remove only unlinked seller photos older than 24 hours. Linked purchase photos are kept.</p><Button variant="outline" disabled={!online || posting.busy} onClick={async () => { if (!confirm('Permanently remove abandoned seller photos older than 24 hours? Linked purchase photos are kept.'))
        return; const { data, error } = await client().functions.invoke('cleanup-seller-uploads', { body: {} }); if (error)
        posting.setError(friendly(error));
    else
        alert('Removed ' + data.removed + ' abandoned photo(s).'); }}>Clean abandoned uploads</Button></details>}{tab === 'used' && usedBuy && inv.data && <>{showUsedForm&&<section className="card"><div className="card-heading"><h3>Add Used Mobile</h3><Button type="button" variant="outline" disabled={posting.busy} onClick={()=>setShowUsedForm(false)}>Close</Button></div><p className="muted">Record the seller, inspect the device and agree the purchase value. Received phones start quarantined.</p><UsedPhoneForm products={products} brands={inv.data.brands} models={inv.data.models} methods={data?.methods ?? methods.data ?? []} posting={posting} online={online} canManageCatalog={owner} done={id=>{setShowUsedForm(false);void usedReceipt(id);}}/></section>}<section className="card"><h3>Used Mobiles Added</h3>{owner?q.isPending?<Notice>Loading used mobiles…</Notice>:<div className="table-wrap"><table><thead><tr><th>Purchase</th><th>Date</th><th>Mobile & identifier</th><th>Quantity</th><th>Purchase price</th><th>Remaining payable</th><th>Status</th><th>Receipt</th></tr></thead><tbody>{(data?.receipts??[]).filter(r=>r.kind==='used_phone').flatMap(r=>r.lines.flatMap(line=>(line.units??[]).map((unit,index)=><tr key={unit.id}><td>{r.number}</td><td>{r.business_date}</td><td>{line.product?.name??name(line.product_id)}<small>{unit.identifiers.join(' / ')||'IMEI not recorded'}</small></td><td>1</td><td>{money(line.unit_cost)}</td><td>{index===0?money(r.due):money('0')}</td><td><span className={'badge '+(unit.status==='available'?'active':'inactive')}>{unit.status==='available'?'In Stock':unit.status.replaceAll('_',' ')}</span></td><td><Button type="button" variant="outline" onClick={()=>void usedReceipt(r.id)}>Details / Print</Button></td></tr>)))}</tbody></table>{!(data?.receipts??[]).some(r=>r.kind==='used_phone')&&<p className="empty">No used mobiles have been added yet.</p>}</div>:<Notice>Used mobile purchase history is available to the Owner.</Notice>}</section></>}
 {dialog === 'supplier' && <Modal title="Add supplier" onClose={() => setDialog('')} busy={posting.busy}><SupplierForm posting={posting} close={() => setDialog('')}/></Modal>}
 {dialog === 'return' && receipt && <Modal title={'Return · ' + receipt.number} onClose={() => setDialog('')} busy={posting.busy}><ReturnForm receipt={receipt} name={name} posting={posting} close={() => setDialog('')}/></Modal>}
 {dialog === 'receipt' && receipt && <Modal title="Purchase receipt" onClose={() => setDialog('')}><Button onClick={() => window.print()}><Printer size={17}/>Print receipt</Button><ReceiptPage title="Purchase receipt" reference={{label:'Receipt',value:receipt.number}} date={{label:'Date',value:receipt.business_date}} fields={[{label:'Supplier',value:receipt.supplier_name},{label:'Supplier invoice',value:receipt.supplier_invoice||'—'}]} items={receipt.lines.map(line=>({id:line.id,name:line.product?.name??name(line.product_id),detail:line.units?.map(unit=>unit.identifiers.join(' / ')).filter(Boolean).join(' · '),qty:line.qty,unitPrice:money(line.unit_cost),amount:money(line.line_total??'0')}))} totals={[{label:'Total',value:money(receipt.total),emphasis:true},{label:'Current due',value:money(receipt.due)}]} footerText="Internal purchase record · MobileDesk"/></Modal>}
 {printUsed && <Modal title="Used-phone purchase receipt" onClose={() => setPrintUsed(null)}><Button onClick={() => window.print()}><Printer size={17}/>Print</Button><ReceiptPage title="Used-phone purchase receipt" reference={{label:'Receipt',value:printUsed.number}} date={{label:'Date',value:printUsed.date}} fields={[{label:'Seller',value:printUsed.seller_name},{label:'Mobile',value:printUsed.mobile},{label:'CNIC',value:printUsed.masked_cnic},{label:'Device',value:printUsed.product_name},{label:'Identifiers',value:printUsed.identifiers.join(' / ')||'Not recorded'}]} totals={[{label:'Agreed price',value:money(printUsed.total),emphasis:true},{label:'Paid',value:money(printUsed.paid)},{label:'Remaining payable',value:money(printUsed.due)}]} notes={['Ownership declaration recorded. Device received for inspection.']} signatures={['Seller signature']} footerText="Internal purchase record · MobileDesk"/></Modal>}

 {refund && data && <Modal title="Receive supplier refund" onClose={() => setRefund(null)} busy={posting.busy}><RefundForm item={refund} methods={data.methods} posting={posting} close={() => setRefund(null)}/></Modal>}
 </div>;
}
function SupplierForm({ posting, close }: {
    posting: Posting;
    close: () => void;
}) { const [name, setName] = useState(''), [mobile, setMobile] = useState(''), [address, setAddress] = useState(''); return <form onSubmit={async (e) => { e.preventDefault(); if (await posting.post('save_party', { p_party: { name, mobile, address, roles: ['supplier'] } }, 'Supplier added'))
    close(); }}><Feedback posting={posting}/><fieldset disabled={posting.busy}><Field label="Supplier name" name="supplier-name" value={name} onChange={setName} required/><Field label="Mobile (03xx-xxxxxxx)" name="supplier-mobile" value={mobile} onChange={setMobile}/><Textarea label="Address" name="supplier-address" value={address} onChange={setAddress}/><Button>Save supplier</Button></fieldset></form>; }
type PhoneDraft = { imei1: string; imei2: string; serial: string; ram: string; rom: string };
const blankPhone = (): PhoneDraft => ({ imei1: '', imei2: '', serial: '', ram: '', rom: '' });
type DraftLine = {
    key: string;
    product_id: string;
    qty: string;
    unit_cost: string;
    units: PhoneDraft[];
    condition: string;
    pta_status: string;
    repurchase: boolean;
    exception_reason: string;
    order_line_id?: string;
};
function PurchaseEditor({ products, suppliers, methods, order, receiving, phoneOnly=false, posting, online, onDone }: {
    products: Product[];
    suppliers: {
        id: string;
        name: string;
    }[];
    methods: PurchaseData['methods'];
    order?: Order;
    receiving: boolean;
    phoneOnly?: boolean;
    posting: Posting;
    online: boolean;
    onDone: () => void;
}) {
    const [supplier, setSupplier] = useState(order?.supplier_id ?? ''), [invoice, setInvoice] = useState(''), [notes, setNotes] = useState(order?.notes ?? ''), [due, setDue] = useState(''), [paid, setPaid] = useState('0'), [method, setMethod] = useState('');
    const blank = (): DraftLine => ({ key: crypto.randomUUID(), product_id: '', qty: '1', unit_cost: '', units: [blankPhone()], condition: 'new', pta_status: 'not_verified', repurchase: false, exception_reason: '' });
    const [lines, setLines] = useState<DraftLine[]>(order ? order.lines.filter(l => !receiving || l.qty > (l.received ?? 0)).map(l => ({ ...blank(), product_id: l.product_id, qty: String(receiving ? l.qty - (l.received ?? 0) : l.qty), unit_cost: l.unit_cost, order_line_id: l.id })) : [blank()]);
    const all = [...new Map([...products, ...(typeof order !== 'undefined' ? order.lines.flatMap(l => l.product ? [l.product] : []) : [])].map(p => [p.id, p])).values()].filter(p=>!phoneOnly||p.type==='phone');
    const set = (key: string, k: keyof DraftLine, v: string | boolean) => setLines(lines.map(l => l.key === key ? { ...l, [k]: v } : l));
    const setPhone = (key: string, index: number, k: keyof PhoneDraft, v: string) => setLines(current => current.map(l => { if (l.key !== key) return l; const units = [...l.units]; units[index] = { ...(units[index] ?? blankPhone()), [k]: v }; return { ...l, units }; }));
    function addLineAndFocus(){const next=blank();setLines(current=>[...current,next]);window.requestAnimationFrame(()=>document.getElementById('line-product-'+next.key)?.focus());}
    let total = '';
    try {
        const cents = lines.reduce((sum, l) => sum + paisa(lineTotal(Number(l.qty), l.unit_cost)), 0n);
        total = `${cents / 100n}.${(cents % 100n).toString().padStart(2, '0')}`;
        paisa(total);
    }
    catch {
        total = '';
    }
    const priceConflicts = receiving ? lines.filter(l => {
        const product = all.find(p => p.id === l.product_id);
        return Boolean(product && l.unit_cost.trim() && Number(l.unit_cost) > Number(product.retail_price));
    }) : [];
    async function submit(e: FormEvent) { e.preventDefault(); try {
        if (lines.some(l => !all.some(p => p.id === l.product_id))) throw new Error('Choose a product from the search list.');
        if (priceConflicts.length) throw new Error('PURCHASE_COST_EXCEEDS_RETAIL');
        const payload = lines.map(l => { const p = all.find(p => p.id === l.product_id); if (!p)
            throw new Error('Choose a product on every line.'); const unitCount = Number(l.qty);
            if (receiving && p.type === 'phone' && (!Number.isInteger(unitCount) || unitCount < 1)) throw new Error('Enter a whole quantity of at least one phone.');
            const units = receiving && p.type === 'phone' ? Array.from({ length: unitCount }, (_, unitIndex) => {
                const phone = l.units[unitIndex] ?? blankPhone();
                const hasIdentifier = Boolean(phone.imei1.trim() || phone.imei2.trim() || phone.serial.trim());
                if (!hasIdentifier && !l.exception_reason.trim()) throw new Error(`Enter IMEI 1 or a serial number for phone ${unitIndex + 1}, or record an Owner exception.`);
                const identifiers = hasIdentifier ? parseUnits([phone.imei1, phone.imei2, phone.serial].join(','))[0] : { imei1: '', imei2: '', serial: '' };
                return { ...identifiers, ram: phone.ram.trim(), storage: phone.rom.trim(), condition: l.condition, pta_status: l.pta_status, repurchase: l.repurchase, exception_reason: l.exception_reason };
            }) : undefined; if (units && units.length !== Number(l.qty))
            throw new Error('Enter exactly one identifier row per phone received.'); return { product_id: l.product_id, qty: Number(l.qty), unit_cost: l.unit_cost, order_line_id: l.order_line_id, units }; });
        const request = { supplier_id: supplier, supplier_invoice: invoice, notes, expected_date: due, due_date: due, paid, method_id: method, expected_total: total, order_id: order?.id, lines: payload };
        if (await posting.post(receiving ? 'receive_purchase' : 'save_purchase_order', receiving ? { p_data: request } : { p_data: request, p_id: order?.id ?? null }, receiving ? 'Purchase received' : 'Order saved'))
            onDone();
    }
    catch (e) {
        posting.setError(friendly(e));
    } }
    return <form className="purchase-editor" onSubmit={submit}><fieldset className="purchase-editor-grid" disabled={!online || posting.busy}>
      <div className="purchase-lines-panel"><div className="purchase-metadata"><Select label="Supplier" name="purchase-supplier" value={supplier} onChange={setSupplier} options={suppliers} required/>{receiving?<Field label="Supplier invoice no." name="supplier-invoice" value={invoice} onChange={setInvoice} required/>:<Field label="Expected receipt date" name="order-date" value={due} onChange={setDue} type="date"/>}</div>
        {order&&receiving&&<Notice>Receiving {order.number}. Enter the quantities received now.</Notice>}
        <div className="purchase-line-labels"><span>Item / receive details</span><span>Qty {receiving?'to receive':'ordered'}</span><span>Unit cost (Rs)</span></div>
        {lines.map((l,index)=>{const product=all.find(p=>p.id===l.product_id),costAboveRetail=Boolean(receiving&&product&&l.unit_cost.trim()&&Number(l.unit_cost)>Number(product.retail_price));return <section className="purchase-line" key={l.key} onKeyDown={event=>{if(order||event.defaultPrevented||event.key!=='Enter')return;const target=event.target;if(!(target instanceof HTMLInputElement)||![`line-product-${l.key}`,`line-qty-${l.key}`,`line-cost-${l.key}`].includes(target.id))return;event.preventDefault();if(!l.product_id||!all.some(p=>p.id===l.product_id)){document.getElementById(`line-product-${l.key}`)?.focus();return;}const qtyInput=document.getElementById(`line-qty-${l.key}`) as HTMLInputElement|null;if(qtyInput&&!qtyInput.checkValidity()){qtyInput.reportValidity();return;}const costInput=document.getElementById(`line-cost-${l.key}`) as HTMLInputElement|null;if(costInput&&!costInput.checkValidity()){costInput.reportValidity();return;}addLineAndFocus();}}><div className="purchase-line-main"><div className="purchase-line-product"><span className="line-number">{index+1}</span><PurchaseProductPicker name={'line-product-'+l.key} value={l.product_id} products={all.filter(p=>p.is_active&&p.type!=='service')} onChange={v=>set(l.key,'product_id',v)}/></div><Field label="Quantity" name={'line-qty-'+l.key} value={l.qty} onChange={v=>set(l.key,'qty',v)} type="number" min={1} step="1" required/><div className="purchase-cost-cell"><Field label="Unit cost (Rs)" name={'line-cost-'+l.key} value={l.unit_cost} onChange={v=>set(l.key,'unit_cost',v)} type="number" min={0} step="0.0001" required/><button className="purchase-line-delete" type="button" aria-label={'Remove item '+(index+1)} title="Remove line" disabled={lines.length===1} onClick={()=>setLines(current=>current.filter(x=>x.key!==l.key))}><X size={15}/></button></div></div>
          {costAboveRetail&&product&&<Notice error>Unit cost is above this product’s sale price of {money(product.retail_price)}. Raise the sale price in Products to at least {previewMoney(minSalePrice(l.unit_cost))} before receiving.</Notice>}
          {receiving&&all.find(p=>p.id===l.product_id)?.type==='phone'&&<div className="purchase-phone-details"><p className="hint">Enter details for each physical phone received.</p><div className="purchase-phone-unit-list">{Array.from({length:Math.max(1,Math.floor(Number(l.qty)||1))},(_,unitIndex)=>{const unit=l.units[unitIndex]??blankPhone();return <section className="purchase-phone-unit" key={unitIndex}><h4>Phone {unitIndex+1}</h4><div className="purchase-phone-unit-fields"><Field label="IMEI 1" name={'line-imei1-'+l.key+'-'+unitIndex} value={unit.imei1} onChange={v=>setPhone(l.key,unitIndex,'imei1',v)}/><Field label="IMEI 2 (Optional)" name={'line-imei2-'+l.key+'-'+unitIndex} value={unit.imei2} onChange={v=>setPhone(l.key,unitIndex,'imei2',v)}/><Field label="Serial Number" name={'line-serial-'+l.key+'-'+unitIndex} value={unit.serial} onChange={v=>setPhone(l.key,unitIndex,'serial',v)}/><Field label="RAM" name={'line-ram-'+l.key+'-'+unitIndex} value={unit.ram} onChange={v=>setPhone(l.key,unitIndex,'ram',v)}/><Field label="ROM / Storage" name={'line-rom-'+l.key+'-'+unitIndex} value={unit.rom} onChange={v=>setPhone(l.key,unitIndex,'rom',v)}/></div></section>;})}</div><div className="two-cols"><Select label="Condition" name={'condition-'+l.key} value={l.condition} onChange={v=>set(l.key,'condition',v)} options={[{id:'new',name:'New'},{id:'used',name:'Used'}]} required/><Select label="PTA status" name={'pta-'+l.key} value={l.pta_status} onChange={v=>set(l.key,'pta_status',v)} options={['approved','non_pta','not_verified'].map(id=>({id,name:id.replaceAll('_',' ')}))} required/></div><Field label="Owner exception reason if IMEI and serial are missing" name={'line-exception-'+l.key} value={l.exception_reason} onChange={v=>set(l.key,'exception_reason',v)}/><label className="checkbox"><input type="checkbox" checked={l.repurchase} onChange={e=>set(l.key,'repurchase',e.target.checked)}/>Explicit repurchase of a previously sold / supplier-returned unit</label></div>}
          
        </section>;})}
      </div>
      <aside className="purchase-receipt-summary"><h3>{receiving?'Receipt summary':'Order summary'}</h3><div className="commerce-summary-row"><span>Items total</span><strong>{total?money(total):'—'}</strong></div><div className="commerce-summary-row commerce-summary-total"><span>Total</span><strong>{total?money(total):'—'}</strong></div>
        {receiving&&<><h4>Payment</h4><Field label="Paid now (Rs)" name="purchase-paid" value={paid} onChange={setPaid} type="number" min={0} step="0.01" required/><Select label="Payment method" name="purchase-method" value={method} onChange={setMethod} options={methods} required={Number(paid)>0}/><Field label="Due date (optional)" name="purchase-due" value={due} onChange={setDue} type="date"/><div className="commerce-summary-row commerce-summary-due"><span>Payable</span><strong>{total?previewMoney(Math.max(0,Number(total)-(Number(paid)||0)).toFixed(2)):'—'}</strong></div></>}
        <p className="hint">{receiving?'Stock, payable and payment are posted together. Cash payments need an open cash session.':'Stock and payable begin when items are received.'}</p><Button className="wide" disabled={!total||priceConflicts.length>0}>{receiving?'Receive stock':'Save draft order'}</Button>
      </aside>
    </fieldset></form>;
}
function PurchaseProductPicker({name,value,products,onChange}:{name:string;value:string;products:Pick<Product,'id'|'name'|'sku'|'barcode'>[];onChange:(value:string)=>void}){
    const [query,setQuery]=useState(''),[open,setOpen]=useState(false),[activeIndex,setActiveIndex]=useState(-1);
    const selected=products.find(product=>product.id===value);
    const label=(product:Pick<Product,'id'|'name'|'sku'|'barcode'>)=>`${product.name} · ${product.sku}`;
    const matches=products.filter(product=>`${product.name} ${product.sku} ${product.barcode??''}`.toLowerCase().includes(query.trim().toLowerCase()));
    function choose(product:Pick<Product,'id'|'name'|'sku'|'barcode'>){onChange(product.id);setQuery(label(product));setOpen(false);}
    return <div className="purchase-product-picker">
      <label htmlFor={name}>Product</label>
      <div className="search-input purchase-product-search"><input id={name} name={name} role="combobox" aria-label="Search product by name or SKU" aria-autocomplete="list" aria-expanded={open} aria-controls={open?`${name}-options`:undefined} aria-activedescendant={open&&matches[activeIndex]?`${name}-option-${matches[activeIndex].id}`:undefined} aria-required="true" required={!value} autoComplete="off" placeholder="Search product or SKU…" value={open?query:(selected?label(selected):query)} onFocus={event=>{setQuery(selected?label(selected):query);setActiveIndex(-1);event.currentTarget.select();}} onBlur={()=>setOpen(false)} onChange={event=>{const next=event.target.value;setQuery(next);setActiveIndex(-1);setOpen(Boolean(next.trim()));if(value)onChange('');}} onKeyDown={event=>{if(event.key==='Escape'){setOpen(false);}else if(event.key==='ArrowDown'){event.preventDefault();setActiveIndex(index=>Math.min(index+1,matches.length-1));}else if(event.key==='ArrowUp'){event.preventDefault();setActiveIndex(index=>Math.max(0,index-1));}else if(event.key==='Enter'&&open&&matches[activeIndex]){event.preventDefault();choose(matches[activeIndex]);}}}/></div>
      {open&&<div className="purchase-product-options" id={`${name}-options`} role="listbox">{matches.length?matches.map((product,index)=><button type="button" role="option" id={`${name}-option-${product.id}`} aria-selected={product.id===value} className={activeIndex===index?'active':''} key={product.id} onMouseDown={event=>event.preventDefault()} onMouseEnter={()=>setActiveIndex(index)} onClick={()=>choose(product)}><span>{product.name}</span><small>{product.sku}</small></button>):<p>No products found.</p>}</div>}
    </div>;
}
function UsedPhoneForm({ products, brands, models, methods, posting, online, canManageCatalog, done }: {
    products: Product[];
    brands: InventoryData['brands'];
    models: InventoryData['models'];
    methods: PurchaseData['methods'];
    posting: Posting;
    online: boolean;
    canManageCatalog: boolean;
    done: (id: string) => void;
}) {
    const empty = { seller_name: '', mobile: '', cnic: '', brand_id: '', model_name: '', price: '', resale_price: '', paid: '0', method_id: '', imei1: '', imei2: '', serial: '', color: '', ram: '', storage: '', battery_health: '', accessories: '', notes: '', pta_status: 'not_verified', exception_reason: '' };
    const [v, setV] = useState(empty), [ownership, setOwnership] = useState(false), [check, setCheck] = useState<Record<string, boolean>>({ powers_on: false, display: false, buttons: false, camera: false, charging: false }), [front, setFront] = useState<File | null>(null), [back, setBack] = useState<File | null>(null), [uploading, setUploading] = useState(false), [uploadPaths, setUploadPaths] = useState<Record<string, string>>({}), [inputKey, setInputKey] = useState(0), [repurchase, setRepurchase] = useState(false);
    const set = (k: string, s: string) => setV(old => ({ ...old, [k]: s }));
    const normalized = (value: string) => value.trim().toLocaleLowerCase();
    const findModel = (brandId: string, value: string) => models.find(item => item.brand_id === brandId && normalized(item.name) === normalized(value));
    const findProduct = (brandId: string, modelName: string) => {
        const model = brandId ? findModel(brandId, modelName) : undefined;
        return brandId && model ? products.find(item => item.type === 'phone' && item.is_active && item.brand_id === brandId && item.model_id === model.id) : undefined;
    };
    const setBrand = (value: string) => setV(old => ({ ...old, brand_id: value, resale_price: findProduct(value, old.model_name)?.retail_price ?? '' }));
    const setModel = (value: string) => setV(old => ({ ...old, model_name: value, resale_price: findProduct(old.brand_id, value)?.retail_price ?? '' }));
    const brandModels = v.brand_id ? models.filter(item => item.brand_id === v.brand_id) : models;
    function clear() { setV(empty); setOwnership(false); setCheck({ powers_on: false, display: false, buttons: false, camera: false, charging: false }); setFront(null); setBack(null); setUploadPaths({}); setInputKey(x => x + 1); setRepurchase(false); }
    async function resolvePhoneProduct(): Promise<string | null> {
        const typedModel = v.model_name.trim();
        if (!v.brand_id || !typedModel) throw new Error('Choose a catalog brand and enter the phone model.');
        if (typedModel.length > 100) throw new Error('Model name must be 100 characters or fewer.');
        const selectedBrand = brands.find(item => item.id === v.brand_id);
        if (!selectedBrand) throw new Error('Choose a valid brand from Catalog Data.');
        const brandId = selectedBrand.id, brandName = selectedBrand.name;
        const existingModel = findModel(brandId, typedModel);
        const modelName = existingModel?.name ?? typedModel;
        const productName = (brandName + ' ' + modelName).trim();
        if (productName.length > 150) throw new Error('The combined brand and model name is too long.');
        let modelId = existingModel?.id ?? '';
        if (!modelId) {
            if (!canManageCatalog) throw new Error('This model is not in the catalog yet. Ask the Owner to add it first.');
            const saved = await posting.post('save_catalog', { p_kind: 'model', p_data: { name: modelName, brand_id: brandId } }, 'Phone model added');
            if (!saved?.id) return null;
            modelId = String(saved.id);
        }
        const product = products.find(item => item.type === 'phone' && item.is_active && item.brand_id === brandId && item.model_id === modelId);
        if (product) return product.id;
        if (!canManageCatalog) throw new Error('This phone is not in the catalog yet. Ask the Owner to add it first.');
        const slug = (brandName + '-' + modelName).toUpperCase().replace(/[^A-Z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 38) || 'MOBILE';
        const sku = 'PHN-' + slug + '-' + crypto.randomUUID().slice(0, 8).toUpperCase();
        const saved = await posting.post('save_catalog', { p_kind: 'product', p_data: { name: productName, type: 'phone', category_id: null, brand_id: brandId, model_id: modelId, sku, barcode: '', retail_price: v.resale_price, wholesale_price: v.price, reorder_level: 0, warranty_days: 0, warranty_terms: '', description: '', is_active: true, compatibility: [] } }, 'Phone added to product catalog');
        return saved?.id ? String(saved.id) : null;
    }
    async function submit(e: FormEvent) {
        e.preventDefault();
        setUploading(true);
        try {
            amount(v.price);
            amount(v.resale_price);
            amount(v.paid, true);
            if (Number(v.resale_price) < Number(v.price))
                throw new Error('PURCHASE_COST_EXCEEDS_RETAIL');
            if (v.imei1 || v.serial)
                parseUnits([v.imei1, v.imei2, v.serial].join(','));
            if (!v.imei1 && !v.exception_reason)
                throw new Error('Missing or unreadable IMEI requires an Owner exception reason.');
            const productId = await resolvePhoneProduct();
            if (!productId) return;
            const { data: auth, error } = await client().auth.getUser();
            if (error || !auth.user)
                throw new Error('Sign in again.');
            const paths = { ...uploadPaths };
            for (const [side, file] of [['front', front], ['back', back]] as const) {
                if (file && !paths[side]) {
                    if (file.size > 5 * 1024 * 1024 || !['image/jpeg', 'image/png', 'image/webp'].includes(file.type))
                        throw new Error('Use a JPG, PNG or WebP photo under 5 MB.');
                    const path = 'pending/' + auth.user.id + '/' + crypto.randomUUID() + '.' + file.type.split('/')[1];
                    await uploadPrivatePhoto('seller-documents', path, file);
                    paths[side] = path;
                    setUploadPaths({ ...paths });
                }
            }
            const result = await posting.post('buy_used_phone', { p_data: { seller_name: v.seller_name, mobile: v.mobile.replaceAll('-', ''), cnic: v.cnic, ownership_declared: ownership, checklist: check, product_id: productId, price: v.price, paid: v.paid, method_id: v.method_id, ...paths, unit: { imei1: v.imei1, imei2: v.imei2, serial: v.serial, color: v.color, ram: v.ram, storage: v.storage, battery_health: v.battery_health, accessories: v.accessories, notes: v.notes, pta_status: v.pta_status, exception_reason: v.exception_reason, asking_price: v.resale_price, repurchase } } }, 'Used phone purchased');
            if (result) {
                clear();
                done(String(result.id));
            }
        }
        catch (e) {
            posting.setError(friendly(e));
        }
        finally {
            setUploading(false);
        }
    }
    return <form className="used-purchase-form" onSubmit={submit} autoComplete="off"><fieldset disabled={posting.busy||uploading||!online}><div className="used-purchase-columns">
      <section className="used-purchase-card"><h3>Seller information <small>(write only)</small></h3><div className="two-cols"><Field label="Seller name" name="seller-name" value={v.seller_name} onChange={s=>set('seller_name',s)} required/><Field label="Phone" name="seller-mobile" value={v.mobile} onChange={s=>set('mobile',s)} required/></div><Notice>CNIC is private and is cleared after submission. Receipts show a masked number.</Notice><Field label="CNIC (13 digits)" name="seller-cnic" value={v.cnic} onChange={s=>set('cnic',s)} required/><div className="used-photo-upload"><h4>Private photos <small>(seller verification)</small></h4><p>Photos are securely stored and visible only to the Owner.</p>{(['front','back']).map(side=><div key={side}><label htmlFor={'seller-photo-'+side}>Choose {side} photo</label><input key={inputKey+side} id={'seller-photo-'+side} type="file" accept="image/jpeg,image/png,image/webp" onChange={e=>{if(side==='front')setFront(e.target.files?.[0]??null);else setBack(e.target.files?.[0]??null);setUploadPaths(old=>{const next={...old};delete next[side];return next;});}}/></div>)}</div></section>
      <section className="used-purchase-card"><h3>Functional checklist</h3><div className="used-functional-checks">{Object.keys(check).map(k=><label className="checkbox" key={k}><input type="checkbox" checked={check[k]} onChange={e=>setCheck({...check,[k]:e.target.checked})}/>{k.replaceAll('_',' ')} working</label>)}</div><div className="two-cols used-inspection-row"><Select label="PTA status" name="used-pta" value={v.pta_status} onChange={s=>set('pta_status',s)} options={['approved','non_pta','not_verified'].map(id=>({id,name:id.replaceAll('_',' ')}))} required/><div className="used-inspection-notes"><Textarea label="Inspection notes / faults" name="used-notes" value={v.notes} onChange={s=>set('notes',s)}/></div></div><h4>Ownership declaration</h4><label className="checkbox used-ownership"><input type="checkbox" checked={ownership} required onChange={e=>setOwnership(e.target.checked)}/>I confirm that the seller legally owns this phone and it is not stolen or disputed.</label><label className="checkbox"><input type="checkbox" checked={repurchase} onChange={e=>setRepurchase(e.target.checked)}/>Explicit repurchase of a previously sold / supplier-returned phone</label></section>
      <section className="used-purchase-card"><h3>Purchase details</h3><div className="two-cols"><div><label htmlFor="used-model">Phone model *</label><input id="used-model" list="used-model-options" value={v.model_name} onChange={e=>setModel(e.target.value)} maxLength={100} placeholder="Write or choose a model" required/><datalist id="used-model-options">{brandModels.map(item=><option key={item.id} value={item.name}/>)}</datalist></div><Select label="Brand *" name="used-brand" value={v.brand_id} onChange={setBrand} options={brands} required/></div><div className="two-cols"><Field label="IMEI 1" name="used-imei1" value={v.imei1} onChange={s=>set('imei1',s)}/><Field label="IMEI 2 (optional)" name="used-imei2" value={v.imei2} onChange={s=>set('imei2',s)}/></div><div className="used-device-extras"><h4>Storage, condition & additional device details</h4><div className="two-cols"><Field label="Owner exception reason if IMEI is missing" name="used-exception" value={v.exception_reason} onChange={s=>set('exception_reason',s)}/><Field label="Serial" name="used-serial" value={v.serial} onChange={s=>set('serial',s)}/><Field label="Color" name="used-color" value={v.color} onChange={s=>set('color',s)}/><Field label="RAM" name="used-ram" value={v.ram} onChange={s=>set('ram',s)}/><Field label="Storage" name="used-storage" value={v.storage} onChange={s=>set('storage',s)}/><Field label="Battery health (%)" name="used-battery_health" value={v.battery_health} onChange={s=>set('battery_health',s)} type="number" min={0} step="1"/><Field label="Accessories" name="used-accessories" value={v.accessories} onChange={s=>set('accessories',s)}/></div></div><div className="two-cols"><Field label="Agreed purchase price (Rs)" name="used-price" value={v.price} onChange={s=>set('price',s)} required type="number" min={0} step="0.01"/><Field label="Sale price for this phone (Rs)" name="used-resale-price" value={v.resale_price} onChange={s=>set('resale_price',s)} required type="number" min={0} step="0.01"/></div>{v.price&&v.resale_price&&Number(v.resale_price)<Number(v.price)&&<Notice error>Sale price must be at least the purchase price to avoid a loss.</Notice>}<div className="two-cols"><Field label="Paid now (Rs)" name="used-paid" value={v.paid} onChange={s=>set('paid',s)} required type="number" min={0} step="0.01"/><Select label="Payment method" name="used-method" value={v.method_id} onChange={s=>set('method_id',s)} options={methods} required={Number(v.paid)>0}/></div><div className="commerce-summary-row commerce-summary-due"><span>Due</span><strong>{previewMoney(Math.max(0,(Number(v.price)||0)-(Number(v.paid)||0)).toFixed(2))}</strong></div><div className="used-purchase-actions"><Button className="wide">{uploading?'Saving private photos…':'Save & print'}</Button><Button type="button" variant="outline" onClick={clear}>Clear / cancel</Button></div></section>
    </div></fieldset></form>;
}function ReturnForm({ receipt, name, posting, close }: {
    receipt: Receipt;
    name: (id: string) => string;
    posting: Posting;
    close: () => void;
}) { const [reason, setReason] = useState(''), [qty, setQty] = useState<Record<string, string>>({}), [units, setUnits] = useState<Record<string, string[]>>({}), [bucket, setBucket] = useState<Record<string, string>>({}); return <form onSubmit={async (e) => { e.preventDefault(); const lines = receipt.lines.filter(l => Number(qty[l.id]) > 0).map(l => ({ line_id: l.id, qty: Number(qty[l.id]), units: units[l.id] ?? [], bucket: bucket[l.id] ?? 'sellable' })); if (!lines.length) {
    posting.setError('Select at least one return quantity.');
    return;
} if (await posting.post('return_purchase', { p_receipt: receipt.id, p_lines: lines, p_reason: reason }, 'Supplier return recorded'))
    close(); }}><Feedback posting={posting}/><fieldset disabled={posting.busy}><Notice>The return clears the original purchase balance first. Paid excess becomes supplier credit; record a supplier refund only when received.</Notice>{receipt.lines.map(l => <section className="financial-subform" key={l.id}><h3>{l.product?.name ?? name(l.product_id)}</h3><p>Received {l.qty} · Already returned {l.returned ?? 0} · Remaining {l.qty - (l.returned ?? 0)}</p><Field label="Return quantity" name={'return-qty-' + l.id} type="number" min={0} step="1" value={qty[l.id] ?? '0'} onChange={v => setQty({ ...qty, [l.id]: v })}/>{!l.units?.length && <Select label="Return from bucket" name={'return-bucket-' + l.id} value={bucket[l.id] ?? 'sellable'} onChange={v => setBucket({ ...bucket, [l.id]: v })} options={buckets} required/>}{l.units?.map(u => <label className="checkbox" key={u.id}><input type="checkbox" disabled={!['available', 'quarantined', 'damaged'].includes(u.status)} checked={(units[l.id] ?? []).includes(u.id)} onChange={e => { const ids = e.target.checked ? [...(units[l.id] ?? []), u.id] : (units[l.id] ?? []).filter(id => id !== u.id); setUnits({ ...units, [l.id]: ids }); setQty({ ...qty, [l.id]: String(ids.length) }); }}/>{u.identifiers.join(' / ')} · {u.status}</label>)}</section>)}<Textarea label="Return reason" name="return-reason" value={reason} onChange={setReason} required/><Button>Record supplier return</Button></fieldset></form>; }
function RefundForm({ item, methods, posting, close }: {
    item: Return;
    methods: PurchaseData['methods'];
    posting: Posting;
    close: () => void;
}) { const [value, setValue] = useState(item.available), [method, setMethod] = useState(''), [reason, setReason] = useState(''); return <form onSubmit={async (e) => { e.preventDefault(); if (await posting.post('post_refund', { p_source: item.source_id, p_amount: value, p_method: method, p_reason: reason }, 'Supplier refund received'))
    close(); }}><Feedback posting={posting}/><fieldset disabled={posting.busy}><p>Available funded credit: {money(item.available)}</p><Field label="Amount received (Rs)" name="supplier-refund-value" value={value} onChange={setValue} type="number" min={0} step="0.01" required/><Select label="Received into" name="supplier-refund-method" value={method} onChange={setMethod} options={methods} required/><Textarea label="Reason / reference" name="supplier-refund-reason" value={reason} onChange={setReason} required/><Button>Record received refund</Button></fieldset></form>; }









