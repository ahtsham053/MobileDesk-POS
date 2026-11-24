import { useEffect, useRef, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Download, Printer, ReceiptText, RotateCcw } from 'lucide-react';
import { client, friendly } from './lib/supabase';
import { accountMoney, money } from './lib/money';
import { Button, Label, Notice } from './components/ui';
import './commerce-board.css';
import { ReceiptPage } from './components/ReceiptPage';
type Party = {
    id: string;
    name: string;
    business_name: string;
    mobile: string;
    address: string;
};
type Allocation = {
    id: string;
    document_number: string;
    allocation_type: string;
    amount: string;
    effective: string;
};
type Receipt = {
    kind: string;
    number: string;
    amount: string;
    method?: string;
    context?: string;
    reference?: string;
    notes?: string;
    reason?: string;
    original_payment_number?: string;
    business_date: string;
    created_at: string;
    cash_tendered?: string | null;
    change_given?: string;
};
type Detail = {
    type: string;
    payment_id?: string;
    refund_id?: string;
    settlement_id?: string;
    number?: string;
    amount?: string;
    kind?: string;
    method?: string;
    context?: string;
    reference?: string;
    notes?: string;
    reason?: string;
    original_payment_number?: string;
    reversed?: boolean;
    has_active_refunds?: boolean;
    receipt?: Receipt;
    allocations?: Allocation[];
};
type Entry = {
    id: number;
    document_type: string;
    reference: string;
    description: string;
    debit: string;
    credit: string;
    running_balance: string;
    business_date: string;
    detail: Detail | null;
};
type Statement = {
    party: Party;
    side: 'receivable' | 'payable';
    from: string | null;
    to: string | null;
    opening_balance: string;
    closing_balance: string;
    entry_count: number;
    offset: number;
    page_size: number;
    entries: Entry[];
};
type Post = (fn: string, args: Record<string, unknown>, message: string) => Promise<boolean>;
type Correction = {
    title: string;
    description: string;
    fn: string;
    args: Record<string, unknown>;
    amount?: string;
};
export default function PartyStatement({ party, owner, canLedger, canPayables, online, post, busy, error }: {
    party: Party;
    owner: boolean;
    canLedger: boolean;
    canPayables: boolean;
    online: boolean;
    post: Post;
    busy: boolean;
    error: string;
}) {
    const [side, setSide] = useState<'receivable' | 'payable'>('receivable'), [from, setFrom] = useState(''), [to, setTo] = useState(''), [page, setPage] = useState(0);
    const [receipt, setReceipt] = useState<Detail | null>(null), [correction, setCorrection] = useState<Correction | null>(null);
    const q = useQuery({ queryKey: ['party-statement', party.id, side, from, to, page], queryFn: async () => { const { data, error } = await client().rpc('get_party_statement', { p_party: party.id, p_side: side, p_from: from || null, p_to: to || null, p_offset: page * 50 }); if (error)
            throw error; return data as Statement; }, enabled: canLedger && (side === 'receivable' || canPayables) });
    const data = q.data;
    const exportPage = () => { if (!data)
        return; const rows = [['Date', 'Reference', 'Details', 'Debit (Rs)', 'Credit (Rs)', 'Balance (Rs)'], ...data.entries.map(e => [e.business_date, e.reference, e.description, e.debit, e.credit, e.running_balance])]; const csv = rows.map(row => row.map(v => '"' + String(v ?? '').replaceAll('"', '""') + '"').join(',')).join('\r\n'); const url = URL.createObjectURL(new Blob(['\ufeff' + csv], { type: 'text/csv;charset=utf-8' })); const a = document.createElement('a'); a.href = url; a.download = `${party.name.replace(/[^a-z0-9-_]+/gi, '-')}-${side}-statement.csv`; a.click(); URL.revokeObjectURL(url); };
    const correctionFor = (detail: Detail) => {
        if (detail.type === 'payment' && detail.payment_id && !detail.reversed && !detail.has_active_refunds)
            setCorrection({ title: 'Reverse payment', description: 'This adds a linked correction and reverses the payment allocations. If the payment has a refund, reverse that refund first.', fn: 'reverse_customer_payment', args: { p_payment: detail.payment_id } });
        else if (detail.type === 'refund' && detail.refund_id && !detail.reversed)
            setCorrection({ title: 'Reverse refund', description: 'This adds a linked correction and restores the refunded amount to its original source.', fn: 'reverse_refund', args: { p_refund: detail.refund_id } });
        else if (detail.type === 'settlement' && detail.settlement_id && detail.kind === 'account' && !detail.reversed)
            setCorrection({ title: 'Reverse account settlement', description: 'Both party accounts will be corrected together. Trade-in settlements must be reversed from the linked sale.', fn: 'reverse_account_settlement', args: { p_settlement: detail.settlement_id } });
    };
    return <section className="card party-statement statement-board">
  <div className="card-heading"><div><h3>Account statement</h3></div>{canPayables && <select aria-label="Statement account" value={side} onChange={e => { setSide(e.target.value as 'receivable' | 'payable'); setPage(0); }}><option value="receivable">Customer account</option><option value="payable">Supplier account</option></select>}</div>
  {!canLedger ? <Notice>You do not have permission to read this ledger.</Notice> : <>
   <div className="statement-filters"><div><Label htmlFor="statement-from">From</Label><input id="statement-from" type="date" value={from} onChange={e => { setFrom(e.target.value); setPage(0); }}/></div><div><Label htmlFor="statement-to">To</Label><input id="statement-to" type="date" value={to} onChange={e => { setTo(e.target.value); setPage(0); }}/></div><Button variant="outline" onClick={() => { setFrom(''); setTo(''); setPage(0); }}>All dates</Button><span className="statement-spacer"/><Button variant="outline" onClick={()=>window.print()}><Printer size={15}/>Print</Button><Button variant="outline" disabled={!data?.entries.length} onClick={exportPage}><Download size={15}/>Export page</Button></div>
   {q.error && <Notice error>{friendly(q.error)}</Notice>}{q.isPending ? <Notice>Loading statement…</Notice> : data && <>
    <div className="statement-balances"><div><span>Opening balance</span><strong>{accountMoney(data.opening_balance, side)}</strong></div><div><span>Closing balance</span><strong>{accountMoney(data.closing_balance, side)}</strong></div><div><span>Entries</span><strong>{data.entry_count}</strong></div></div>
    <div className="table-wrap"><table><thead><tr><th>Date</th><th>Reference / details</th><th className="amount">Debit</th><th className="amount">Credit</th><th className="amount">Balance</th><th>Receipt / correction</th></tr></thead><tbody>{data.entries.map(entry => { const detail = entry.detail; return <tr key={entry.id}><td>{entry.business_date}</td><td><strong>{entry.reference}</strong><small>{entry.description}</small>{detail?.type === 'payment' && <small>{detail.method} · {detail.context?.replaceAll('_', ' ')}</small>}{detail?.type === 'refund' && <small>Refund · {detail.method} · {detail.original_payment_number}</small>}{detail?.type === 'settlement' && <small>{detail.kind?.replaceAll('_', ' ')} settlement</small>}</td><td className="amount">{money(entry.debit)}</td><td className="amount">{money(entry.credit)}</td><td className="amount">{accountMoney(entry.running_balance, side)}</td><td><div className="statement-row-actions">{detail?.receipt && <Button variant="outline" onClick={() => setReceipt(detail)}><ReceiptText size={14}/>View receipt</Button>}{owner && detail && <>{detail.type === 'payment' && detail.payment_id && <Button variant="outline" disabled={detail.reversed || detail.has_active_refunds || !online || busy} title={detail.has_active_refunds ? 'Reverse the linked refund first' : ''} onClick={() => correctionFor(detail)}><RotateCcw size={14}/>Reverse payment</Button>}{detail.type === 'refund' && detail.refund_id && <Button variant="outline" disabled={detail.reversed || !online || busy} onClick={() => correctionFor(detail)}><RotateCcw size={14}/>Reverse refund</Button>}{detail.type === 'settlement' && detail.settlement_id && detail.kind === 'account' && <Button variant="outline" disabled={detail.reversed || !online || busy} onClick={() => correctionFor(detail)}><RotateCcw size={14}/>Reverse settlement</Button>}{detail.allocations?.filter(a => a.allocation_type !== 'settlement' && Number(a.effective) > 0).map(a => <Button key={a.id} variant="outline" disabled={!online || busy} onClick={() => setCorrection({ title: 'Reverse allocation', description: `This reopens ${a.document_number} and restores the amount to its original payment or advance. It does not reverse the payment itself.`, fn: 'reverse_allocation', args: { p_allocation: a.id }, amount: a.effective })}>Unapply {money(a.effective)} from {a.document_number}</Button>)}</>}</div></td></tr>; })}</tbody></table>{data.entries.length === 0 && <div className="empty">No ledger entries match these dates.</div>}</div>
    <div className="form-actions statement-pagination"><span>Showing {data.entry_count ? data.offset + 1 : 0}–{Math.min(data.offset + data.entries.length, data.entry_count)} of {data.entry_count}</span><Button variant="outline" disabled={page === 0} onClick={() => setPage(page - 1)}>Previous</Button><Button variant="outline" disabled={data.offset + data.entries.length >= data.entry_count} onClick={() => setPage(page + 1)}>Next</Button></div>
   </>}
  </>}
  {receipt?.receipt && <ReceiptDialog party={party} detail={receipt} onClose={() => setReceipt(null)}/>}
  {correction && <CorrectionDialog target={correction} busy={busy} online={online} post={post} error={error} onClose={() => setCorrection(null)}/>}
 </section>;
}
function ReceiptDialog({ party, detail, onClose }: {
    party: Party;
    detail: Detail;
    onClose: () => void;
}) {
    const ref = useRef<HTMLDialogElement>(null), receipt = detail.receipt!;
    useEffect(() => { const d = ref.current; d?.showModal(); return () => d?.close(); }, []);
    return <dialog ref={ref} className="card finance-modal receipt-dialog" aria-label={receipt.kind} onCancel={e => { e.preventDefault(); onClose(); }}><div className="card-heading receipt-actions"><div><span className="eyebrow">{receipt.kind}</span><h2>{receipt.number}</h2></div><div><Button variant="outline" onClick={() => window.print()}><Printer size={15}/>Print</Button> <Button variant="outline" onClick={onClose}>Close</Button></div></div><ReceiptPage title={receipt.kind} reference={{label:'Receipt',value:receipt.number}} date={{label:'Date',value:receipt.business_date}} fields={[{label:'Party',value:`${party.business_name||party.name}${party.mobile?` · ${party.mobile}`:''}`},...(receipt.method?[{label:'Method',value:receipt.method}]:[]),...(receipt.context?[{label:'For',value:receipt.context.replaceAll('_',' ')}]:[]),...(receipt.reference?[{label:'Reference',value:receipt.reference}]:[]),...(receipt.original_payment_number?[{label:'Original payment',value:receipt.original_payment_number}]:[])]} totals={[{label:'Amount',value:money(receipt.amount),emphasis:true}]} payments={[...(receipt.cash_tendered?[{label:'Cash tendered',value:money(receipt.cash_tendered)}]:[]),...(receipt.change_given&&Number(receipt.change_given)>0?[{label:'Change',value:money(receipt.change_given)}]:[]),...(detail.allocations??[]).map(a=>({label:`${a.document_number} · ${a.allocation_type}`,value:money(a.effective)}))]} notes={[...(receipt.notes?[`Notes: ${receipt.notes}`]:[]),...(receipt.reason?[`Reason: ${receipt.reason}`]:[])]} footerText={`Printed from MobileDesk POS · ${new Date(receipt.created_at).toLocaleString()}`}/></dialog>;
}
function CorrectionDialog({ target, busy, online, post, error, onClose }: {
    target: Correction;
    busy: boolean;
    online: boolean;
    post: Post;
    error: string;
    onClose: () => void;
}) {
    const [reason, setReason] = useState(''), [amount, setAmount] = useState(target.amount ?? ''), ref = useRef<HTMLDialogElement>(null);
    useEffect(() => { const d = ref.current; d?.showModal(); return () => d?.close(); }, []);
    async function submit(e: React.FormEvent) { e.preventDefault(); const args: Record<string, unknown> = { ...target.args, p_reason: reason.trim() }; if (target.amount !== undefined)
        args.p_amount = amount; const ok = await post(target.fn, args, 'Correction recorded'); if (ok)
        onClose(); }
    return <dialog ref={ref} className="card finance-modal correction-dialog" aria-label={target.title} onCancel={e => { e.preventDefault(); if (!busy)
        onClose(); }}><div className="card-heading"><h2>{target.title}</h2><Button type="button" variant="outline" disabled={busy} onClick={onClose}>Close</Button></div><p>{target.description}</p>{error && <Notice error>{error}</Notice>}<form onSubmit={e => void submit(e)}><fieldset disabled={!online || busy}>{target.amount !== undefined && <><Label htmlFor="correction-amount">Amount to reverse (Rs)</Label><input id="correction-amount" type="number" inputMode="decimal" min="0.01" max={target.amount} step="0.01" required value={amount} onChange={e => setAmount(e.target.value)}/><p className="hint">Maximum remaining allocation: Rs {target.amount}</p></>}<Label htmlFor="correction-reason">Reason</Label><textarea id="correction-reason" required minLength={3} maxLength={500} value={reason} onChange={e => setReason(e.target.value)}/><p className="hint">This creates an immutable correction record in the activity trail.</p><div className="form-actions"><Button type="button" variant="outline" disabled={busy} onClick={onClose}>Cancel</Button><Button disabled={!online || busy || reason.trim().length < 3}>{busy ? 'Recording…' : 'Record correction'}</Button></div></fieldset></form></dialog>;
}
