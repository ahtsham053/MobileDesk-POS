import { useMemo, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Download, FileText, Printer, ReceiptText, Search } from 'lucide-react';
import { Link } from 'react-router-dom';
import { Button, Notice } from './components/ui';
import { client, friendly } from './lib/supabase';
import { money } from './lib/money';
import type { PurchaseData, Receipt as PurchaseReceipt } from './lib/inventory';
import { SalesReceipt } from './components/SalesReceipt';
import { ReceiptPage, type ReceiptItem } from './components/ReceiptPage';
import PageHeadingIcon from './components/PageHeadingIcon';
import './workshop-board.css';

type SaleLine = { id: string; product_name: string; sku: string; qty: number; unit_price: string; discount: string; line_total: string; identifiers: string[] };
type SalePayment = { number: string; business_date: string; method: string; amount: string; tendered: string | null; change: string; reference: string };
type Sale = { id: string; number: string; customer: string | null; mobile: string | null; business_date: string; created_at?: string; created_by?: string; subtotal: string; discount: string; tax_amount: string; round_off: string; total: string; paid: string; due: string; trade_in_purchase_id?: string | null; settlement?: string; lines: SaleLine[]; payments?: SalePayment[]; advances?: { amount: string }[] };
type Shop = { shop_name: string; address: string; phone: string; receipt_footer: string; return_policy: string; tax_name?: string };
type SalesData = { settings: Shop; sales: Sale[] };
type RepairJob = { id: string; number: string; customer_name: string; customer_mobile: string; device_brand: string; device_model: string; device_imei: string | null; device_condition: string; issue_tags: string[]; issue_description: string; estimate: string; promised_date: string; technician_name: string; status: string; created_at: string; accessories?: string[] };
type RepairData = { jobs: RepairJob[] };
type UsedPurchaseDetails = { id: string; number: string; date: string; total: string; paid: string; due: string; seller_name: string; mobile: string; masked_cnic: string; product_name: string; identifiers: string[] };
type Selection = { kind: 'sale'; sale: Sale } | { kind: 'payment'; sale: Sale; payment: SalePayment } | { kind: 'purchase'; receipt: PurchaseReceipt } | { kind: 'used_purchase'; receipt: PurchaseReceipt; details: UsedPurchaseDetails | null; loading: boolean; error: string } | { kind: 'repair'; job: RepairJob };
type Filter = 'all' | 'sales' | 'payments' | 'purchases' | 'repairs';
type Row = { usedPurchase?: boolean; delivered?: boolean; id: string; kind: Exclude<Filter, 'all'>; reference: string; date: string; party: string; detail: string; open: () => void };

const filterLabels: { id: Filter; label: string }[] = [
  { id: 'all', label: 'All documents' }, { id: 'sales', label: 'Sales invoices' }, { id: 'payments', label: 'Payment receipts' },
  { id: 'purchases', label: 'Purchase receipts' }, { id: 'repairs', label: 'Repair slips' },
];

export default function PrintCenter({ salesAccess, purchaseAccess, repairAccess, ledgerAccess, embedded=false }: { salesAccess: boolean; purchaseAccess: boolean; repairAccess: boolean; ledgerAccess: boolean; embedded?: boolean }) {
  const [search, setSearch] = useState(''), [filter, setFilter] = useState<Filter>('all'), [selection, setSelection] = useState<Selection | null>(null);
  const [documentType,setDocumentType]=useState('all'),[paper,setPaper]=useState<'80mm'|'A4'>('80mm');
  const chooseType=(type:string,category:Filter,format?:'80mm'|'A4')=>{setDocumentType(type);setFilter(category);setSelection(null);if(format)setPaper(format);};
  const term = search.trim().slice(0, 100);
  const sales = useQuery({ queryKey: ['print-center', 'sales', term], enabled: salesAccess, queryFn: async () => { const { data, error } = await client().rpc('get_sales_data', { p_search: term }); if (error) throw error; return data as SalesData; } });
  const purchases = useQuery({ queryKey: ['print-center', 'purchases'], enabled: purchaseAccess, queryFn: async () => { const { data, error } = await client().rpc('get_purchases', { p_offset: 0 }); if (error) throw error; return data as PurchaseData; } });
  const repairs = useQuery({ queryKey: ['print-center', 'repairs', term], enabled: repairAccess, queryFn: async () => { const { data, error } = await client().rpc('get_repair_data', { p_search: term, p_offset: 0 }); if (error) throw error; return data as RepairData; } });
  const shop = sales.data?.settings;
  async function openPurchase(receipt: PurchaseReceipt) {
    if (receipt.kind !== 'used_phone') { setSelection({ kind: 'purchase', receipt }); return; }
    setSelection({ kind: 'used_purchase', receipt, details: null, loading: true, error: '' });
    try {
      const { data, error } = await client().rpc('get_used_purchase', { p_receipt: receipt.id });
      if (error) throw error;
      setSelection(current => current?.kind === 'used_purchase' && current.receipt.id === receipt.id ? { ...current, details: data as UsedPurchaseDetails, loading: false } : current);
    } catch (error) {
      setSelection(current => current?.kind === 'used_purchase' && current.receipt.id === receipt.id ? { ...current, loading: false, error: friendly(error) } : current);
    }
  }
  const rows = useMemo(() => {
    const list: Row[] = [];
    if (sales.data) for (const sale of sales.data.sales) {
      list.push({ id: `sale:${sale.id}`, kind: 'sales', reference: sale.number, date: sale.business_date, party: sale.customer ?? 'Walk-in customer', detail: `${sale.lines.length} item${sale.lines.length === 1 ? '' : 's'} · ${money(sale.total)}`, open: () => setSelection({ kind: 'sale', sale }) });
      for (const payment of sale.payments ?? []) list.push({ id: `payment:${payment.number}`, kind: 'payments', reference: payment.number, date: payment.business_date, party: sale.customer ?? 'Walk-in customer', detail: `${payment.method} · ${money(payment.amount)}`, open: () => setSelection({ kind: 'payment', sale, payment }) });
    }
    if (purchases.data) for (const receipt of purchases.data.receipts) list.push({ id: `purchase:${receipt.id}`, kind: 'purchases', usedPurchase: receipt.kind === 'used_phone', reference: receipt.number, date: receipt.business_date, party: receipt.supplier_name, detail: `${receipt.kind === 'used_phone' ? 'Used-phone purchase' : 'Stock receipt'} · ${money(receipt.total)}`, open: () => void openPurchase(receipt) });
    if (repairs.data) for (const job of repairs.data.jobs) list.push({ id: `repair:${job.id}`, kind: 'repairs', delivered: job.status === 'delivered', reference: job.number, date: job.created_at.slice(0, 10), party: job.customer_name, detail: `${job.device_brand} ${job.device_model} · ${job.status.replaceAll('_', ' ')}`, open: () => setSelection({ kind: 'repair', job }) });
    return list.filter(row => (filter === 'all' || row.kind === filter) && (documentType !== 'used_purchase' || row.usedPurchase) && (documentType !== 'purchase' || !row.usedPurchase) && (documentType !== 'repair_intake' || !row.delivered) && (documentType !== 'delivery' || row.delivered) && (!term || `${row.reference} ${row.party} ${row.detail}`.toLowerCase().includes(term.toLowerCase()))).sort((a, b) => b.date.localeCompare(a.date) || b.reference.localeCompare(a.reference));
  }, [sales.data, purchases.data, repairs.data, filter, term, documentType, openPurchase]);
  const errors = [sales.error, purchases.error, repairs.error].filter(Boolean);
  const loading = (salesAccess && sales.isPending) || (purchaseAccess && purchases.isPending) || (repairAccess && repairs.isPending);

  return <div className="print-board-ui">
    {!embedded&&<div className="page-title print-board-title"><h1><PageHeadingIcon><Printer size={22}/></PageHeadingIcon>Print Center</h1><p>Preview and print saved documents used in daily operations.</p></div>}
    {errors.map((error, index) => <Notice key={index} error>{friendly(error)}</Notice>)}
    <div className="print-board-layout">
      <aside className="card print-board-sidebar"><h3>Document Type</h3><div className="print-board-options">
        <label><input type="radio" name="document-type" checked={documentType==='all'} onChange={()=>chooseType('all','all')}/>All saved documents</label>
        {salesAccess&&<><label><input type="radio" name="document-type" checked={documentType==='sales_receipt'} onChange={()=>chooseType('sales_receipt','sales','80mm')}/>Sales Receipt (80mm)</label><label><input type="radio" name="document-type" checked={documentType==='invoice'} onChange={()=>chooseType('invoice','sales','A4')}/>Invoice (A4)</label><label><input type="radio" name="document-type" checked={documentType==='payment'} onChange={()=>chooseType('payment','payments')}/>Payment Receipt</label></>}
        {repairAccess&&<><label><input type="radio" name="document-type" checked={documentType==='repair_intake'} onChange={()=>chooseType('repair_intake','repairs')}/>Repair Intake</label><label><input type="radio" name="document-type" checked={documentType==='delivery'} onChange={()=>chooseType('delivery','repairs')}/>Delivery Note</label></>}
        {purchaseAccess&&<><label><input type="radio" name="document-type" checked={documentType==='purchase'} onChange={()=>chooseType('purchase','purchases')}/>Purchase Receipt</label><label><input type="radio" name="document-type" checked={documentType==='used_purchase'} onChange={()=>chooseType('used_purchase','purchases')}/>Used-Phone Purchase</label></>}
        {ledgerAccess&&<Link className="print-statement-link" to="/ledger">Account Statement</Link>}
      </div><Button disabled={!selection} onClick={()=>window.print()}><Printer size={15}/>Print</Button><Button variant="outline" disabled={!selection} onClick={()=>window.print()} title="Choose Save as PDF in the browser print dialog"><Download size={15}/>Save as PDF</Button><p className="hint">Choose a saved document to open its preview.</p></aside>
      <section className="card print-main-card"><div className="card-heading"><h3>Previews</h3><span className="badge">{rows.length} saved documents</span></div><div className="search-input print-search"><Search size={17}/><input aria-label="Search documents" placeholder="Search by document number, customer or supplier" value={search} onChange={event=>setSearch(event.target.value)}/></div>
        {loading?<Notice>Loading saved documents…</Notice>:rows.length?<div className="print-record-grid">{rows.map(row=><button type="button" className="print-record-card" key={row.id} onClick={row.open}><FileText size={23}/><strong>{filterLabels.find(item=>item.id===row.kind)?.label}</strong><small>{shop?.shop_name||'MobileDesk'}</small><small><b>{row.reference}</b><br/>{row.date}<br/>{row.party}</small><small>{row.detail}</small><span>Open preview</span></button>)}</div>:<div className="print-empty-preview"><ReceiptText size={43}/><h3>{term?'No matching documents':'No saved documents yet'}</h3><p>{term?'Try a different document number, customer or supplier.':'Receipts and slips from completed shop transactions will appear here for preview and printing.'}</p></div>}
      </section>
    </div>
    {ledgerAccess&&<section className="card print-ledger-link"><div><h3><ReceiptText size={18}/>Account Statements & Ledger Receipts</h3><p className="muted">Open a party account to print its statement and payment receipts.</p></div><Button asChild variant="outline"><Link to="/ledger">Open ledger</Link></Button></section>}
    {selection && <div className="sales-modal-backdrop print-center-backdrop" onMouseDown={event => { if (event.target === event.currentTarget) setSelection(null); }}><section className="card print-center-preview" role="dialog" aria-modal="true" aria-label="Document preview"><div className="card-heading preview-actions"><div><span className="eyebrow">{selection.kind === 'sale' ? 'LIVE PREVIEW' : 'DOCUMENT PREVIEW'}</span><h2>{selection.kind === 'sale' ? selection.sale.number : selection.kind === 'payment' ? selection.payment.number : selection.kind === 'purchase' || selection.kind === 'used_purchase' ? selection.receipt.number : selection.job.number}</h2></div><div><label className="print-format-control">Paper<select aria-label="Receipt paper size" value={paper} onChange={event=>setPaper(event.target.value as '80mm'|'A4')}><option value="80mm">80 mm</option><option value="A4">A4</option></select></label><Button variant="outline" onClick={() => window.print()} disabled={selection.kind === 'used_purchase' && (selection.loading || !selection.details)}><Printer size={15}/>Print</Button><Button variant="outline" onClick={() => setSelection(null)}>Close</Button></div></div>
      {selection.kind === 'sale' && <SaleDocument sale={selection.sale} shop={shop} paper={paper} />}
      {selection.kind === 'payment' && <PaymentDocument sale={selection.sale} payment={selection.payment} shop={shop} paper={paper} />}
      {selection.kind === 'purchase' && <PurchaseDocument receipt={selection.receipt} shop={shop} paper={paper} />}
      {selection.kind === 'used_purchase' && (selection.loading ? <Notice>Loading the saved used-phone receipt…</Notice> : selection.error ? <Notice error>{selection.error}</Notice> : selection.details && <UsedPurchaseDocument receipt={selection.details} shop={shop} paper={paper} />)}
      {selection.kind === 'repair' && <RepairDocument job={selection.job} shop={shop} paper={paper} />}
    </section></div>}
  </div>;
}

function SaleDocument({ sale, shop, paper }: { sale: Sale; shop?: Shop; paper: '80mm'|'A4' }) { return <SalesReceipt sale={sale} shop={shop} paper={paper}/>; }
function PaymentDocument({ sale, payment, shop, paper }: { sale: Sale; payment: SalePayment; shop?: Shop; paper: '80mm'|'A4' }) { return <ReceiptPage shop={shop} paper={paper} title="Payment receipt" reference={{label:'Receipt',value:payment.number}} date={{label:'Date',value:payment.business_date}} fields={[{label:'Received from',value:sale.customer || 'Walk-in customer'},{label:'Invoice',value:sale.number},{label:'Payment method',value:payment.method},...(payment.reference?[{label:'Reference',value:payment.reference}]:[])]} totals={[{label:'Amount received',value:money(payment.amount),emphasis:true}]} payments={[...(payment.tendered?[{label:'Cash tendered',value:money(payment.tendered)}]:[]),...(Number(payment.change)>0?[{label:'Change',value:money(payment.change)}]:[])]} footerText={shop?.receipt_footer || 'Printed from MobileDesk POS'}/>; }
function PurchaseDocument({ receipt, shop, paper }: { receipt: PurchaseReceipt; shop?: Shop; paper: '80mm'|'A4' }) { const items: ReceiptItem[] = receipt.lines.map(line => ({id:line.id,name:line.product?.name ?? line.product_id,detail:line.units?.map(unit=>unit.identifiers.join(' / ')).filter(Boolean).join(' · '),qty:line.qty,unitPrice:money(line.unit_cost),amount:money(line.line_total ?? '0')})); return <ReceiptPage shop={shop} paper={paper} title={receipt.kind === 'used_phone' ? 'Used-phone purchase receipt' : 'Purchase receipt'} reference={{label:'Receipt',value:receipt.number}} date={{label:'Date',value:receipt.business_date}} fields={[{label:'Supplier',value:receipt.supplier_name},{label:'Supplier invoice',value:receipt.supplier_invoice || '—'}]} items={items} totals={[{label:'Total',value:money(receipt.total),emphasis:true},{label:'Payable balance',value:money(receipt.due)}]} footerText={`Internal purchase record · ${shop?.shop_name || 'MobileDesk'}`}/>; }
function RepairDocument({ job, shop, paper }: { job: RepairJob; shop?: Shop; paper: '80mm'|'A4' }) { const delivered = job.status === 'delivered'; return <ReceiptPage shop={shop} paper={paper} title={delivered ? 'Repair delivery note' : 'Repair intake slip'} reference={{label:'Job number',value:job.number}} date={{label:'Received',value:new Date(job.created_at).toLocaleString('en-PK', { timeZone: 'Asia/Karachi' })}} fields={[{label:'Customer',value:`${job.customer_name} · ${job.customer_mobile}`},{label:'Device',value:`${job.device_brand} ${job.device_model}`},...(job.device_imei?[{label:'IMEI',value:job.device_imei}]:[]),{label:'Condition',value:job.device_condition.replaceAll('_',' ')},{label:'Accessories',value:job.accessories?.join(', ') || 'None recorded'},{label:'Issue',value:job.issue_description},{label:'Assigned technician',value:job.technician_name},{label:'Promised date',value:job.promised_date},{label:'Current status',value:job.status.replaceAll('_',' ')}]} totals={[{label:'Estimate recorded',value:money(job.estimate),emphasis:true}]} notes={['Customer acknowledges the device and accessories listed above.']} signatures={['Customer signature']} footerText={shop?.receipt_footer || 'Printed from MobileDesk POS'}/>; }
function UsedPurchaseDocument({ receipt, shop, paper }: { receipt: UsedPurchaseDetails; shop?: Shop; paper: '80mm'|'A4' }) { return <ReceiptPage shop={shop} paper={paper} title="Used-phone purchase receipt" reference={{label:'Receipt',value:receipt.number}} date={{label:'Date',value:receipt.date}} fields={[{label:'Seller',value:receipt.seller_name},{label:'Mobile',value:receipt.mobile},{label:'CNIC',value:receipt.masked_cnic},{label:'Device',value:receipt.product_name},{label:'Identifiers',value:receipt.identifiers.join(' / ') || 'Not recorded'}]} totals={[{label:'Agreed purchase value',value:money(receipt.total),emphasis:true},{label:'Paid',value:money(receipt.paid)},{label:'Payable balance',value:money(receipt.due)}]} notes={['Seller declaration and device inspection are recorded in MobileDesk.']} signatures={['Seller signature']} footerText={`Internal purchase record · ${shop?.shop_name || 'MobileDesk'}`}/>; }
