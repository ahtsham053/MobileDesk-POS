import { useEffect, useRef, useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useSearchParams } from 'react-router-dom';
import { useForm } from 'react-hook-form';
import { zodResolver } from '@hookform/resolvers/zod';
import { z } from 'zod';
import { Plus, Users, Wallet, ArrowRightLeft, CreditCard, HandCoins, LockKeyhole, RefreshCw, Settings2 } from 'lucide-react';
import { client, friendly } from './lib/supabase';
import { amount, money, paisa, accountMoney } from './lib/money';
import { Button, Label, Notice, SuccessNotice } from './components/ui';
import PartyStatement from './PartyStatement';
import PageHeadingIcon from './components/PageHeadingIcon';
import './reports.css';
import './commerce-board.css';
type Party = {
    id: string;
    name: string;
    business_name: string;
    mobile: string;
    address: string;
    notes: string;
    credit_limit: string | null;
    payment_terms_days: number;
    roles: string[];
    receivable: string | null;
    payable: string | null;
};
type Doc = {
    id: string;
    number: string;
    kind: string;
    side: string;
    total: string;
    open: string;
    due_date: string;
};
type Source = {
    id: string;
    number: string;
    side: string;
    amount: string;
    available: string;
    kind: string;
    reversed: boolean;
};
type Method = {
    id: string;
    name: string;
    is_active: boolean;
    affects_cash_drawer: boolean;
};
type Cash = {
    id: string;
    number: string;
    opening_cash: string;
    expected_cash: string;
    business_date: string;
    cash_sales?: string;
    credit_collections?: string;
    repair_deposits?: string;
    supplier_cash_paid?: string;
    expenses_paid?: string;
    refunds_paid?: string;
};
type FinanceData = {
    parties: Party[];
    party_count: number;
    accounts: {
        id: string;
        side: string;
        balance: string;
    }[];
    documents: Doc[];
    sources: Source[];
    methods: Method[];
    cash_session: Cash | null;
    settlements: {
        id: string;
        number: string;
        amount: string;
        reversed: boolean;
    }[];
};
type Props = {
    owner: boolean;
    canPayables: boolean;
    canLedger: boolean;
    online: boolean;
    canCash: boolean;
    canPost: boolean;
};
const schema = z.object({ name: z.string().trim().min(1).max(100), business_name: z.string().max(100), mobile: z.string().regex(/^(03\d{2}-?\d{7})?$/, 'Use a Pakistani mobile number, e.g. 0300-1234567.'), address: z.string().max(500), notes: z.string().max(2000), credit_limit: z.string().refine(v => { try {
        return !v || paisa(v) >= 0n;
    }
    catch {
        return false;
    } }, 'Enter a valid credit limit.'), payment_terms_days: z.string().regex(/^\d+$/).refine(v => Number(v) <= 3650), roles: z.array(z.enum(['shopkeeper', 'supplier'])).length(1, 'Select Shopkeeper or Supplier.') });
type PartyForm = z.infer<typeof schema>;
function usePosting(online: boolean) {
    const cache = useQueryClient(), [busy, setBusy] = useState(false), [error, setError] = useState(''), [success, setSuccess] = useState(''), pending = useRef<{
        signature: string;
        id: string;
    } | null>(null);
    async function post(fn: string, args: Record<string, unknown>, message: string) {
        if (busy)
            return false;
        setError('');
        setSuccess('');
        try {
            if (!online)
                throw new Error('Reconnect before posting.');
            const signature = JSON.stringify({ fn, args });
            if (pending.current?.signature !== signature)
                pending.current = { signature, id: crypto.randomUUID() };
            setBusy(true);
            const { data, error } = await client().rpc(fn, { ...args, p_idempotency_key: pending.current.id });
            if (error)
                throw error;
            pending.current = null;
            setSuccess(`${message}${data?.number ? ' · ' + data.number : ''}`);
            await cache.invalidateQueries({ queryKey: ['finance'] });
            await cache.invalidateQueries({ queryKey: ['party-statement'] });
            return true;
        }
        catch (e) {
            setError(friendly(e));
            return false;
        }
        finally {
            setBusy(false);
        }
    }
    return { post, busy, error, success, setError, setSuccess };
}
export default function FinanceWorkspace({ owner, canPayables, canLedger, online, canCash, canPost }: Props) {
    const [params, setParams] = useSearchParams(), tab = params.get('tab') ?? 'parties';
    const [editorReset,setEditorReset]=useState(0);
    const [selected, setSelected] = useState(params.get('party') ?? ''), [search, setSearch] = useState(''), [page, setPage] = useState(0), [editing, setEditing] = useState<Party | null | undefined>(undefined);
    const posting = usePosting(online);
    const q = useQuery({ queryKey: ['finance', selected, search, page], queryFn: async () => { const { data, error } = await client().rpc('get_finance_data', { p_party: selected || null, p_search: search, p_offset: page * 50 }); if (error)
            throw error; return data as FinanceData; }, refetchInterval: 30000 });
    const data = q.data, party = data?.parties.find(p => p.id === selected);
    const nav = (name: string) => setParams({ tab: name });
    const editorParty=editing??null;
    async function saveParty(values:PartyForm){const saved=await posting.post('save_party',{p_id:editorParty?.id??null,p_party:{...values,credit_limit:owner?values.credit_limit||null:editorParty?.credit_limit??null,payment_terms_days:Number(values.payment_terms_days)}},'Party saved');if(saved){setEditing(undefined);setEditorReset(x=>x+1);}}
    function clearPartyEditor(){setEditing(undefined);setEditorReset(x=>x+1);}
    return <div className={'commerce-board finance-board finance-'+tab}>
      <div className="page-title finance-title"><div><span className="eyebrow">LEDGER · PARTY ACCOUNTS</span><h1><PageHeadingIcon>{tab==='parties'?<Users size={22}/>:tab==='payment'?<CreditCard size={22}/>:tab==='advances'?<HandCoins size={22}/>:tab==='cash'?<Wallet size={22}/>:<Settings2 size={22}/>}</PageHeadingIcon>{tab==='parties'?(party?'Party ledger — '+party.name:'Parties directory — Add / edit'):tab==='payment'?'Record payment':tab==='advances'?'Customer advances & Owner settlement':tab==='cash'?'Cash closing':'Payment methods'}</h1></div><div className="row-actions">{party&&tab==='parties'&&<Button variant="outline" onClick={()=>{setSelected('');setEditing(undefined);}}>Back to parties</Button>}<Button variant="outline" disabled={q.isFetching} onClick={()=>void q.refetch()}><RefreshCw size={15}/>Refresh</Button></div></div>
      <div className="tabs finance-tabs">{[['parties','Parties'],...(canPost?[['payment','Record payment'],['advances','Advances & refunds']]:[]),...(canCash?[['cash','Cash session']]:[]),...(owner?[['methods','Payment methods']]:[])].map(([key,label])=><button key={key} className={tab===key?'selected':''} onClick={()=>nav(key)}>{label}</button>)}</div>
      {posting.error&&<Notice error>{posting.error}</Notice>}{posting.success&&<SuccessNotice onDismiss={()=>posting.setSuccess('')}>{posting.success}</SuccessNotice>}{q.error&&<Notice error>{friendly(q.error)}</Notice>}{!online&&<Notice error>You are offline. Unsaved forms stay in this window; posting is disabled.</Notice>}
      {q.isPending?<Notice>Loading accounts…</Notice>:data&&<>
        {tab==='parties'&&!party&&<div className="party-directory-grid"><section className="card party-directory-card"><div className="card-heading"><h3>Parties ({data.party_count})</h3><Button onClick={()=>{setEditing(null);setEditorReset(x=>x+1);}}><Plus size={15}/>Add party</Button></div><div className="search-input"><input aria-label="Search parties" placeholder="Search party by name or phone…" value={search} onChange={e=>{setSearch(e.target.value);setPage(0);setSelected('');}}/></div><div className="table-wrap"><table><thead><tr><th>Party name</th><th>Role(s)</th><th className="amount">Receivable</th>{canPayables&&<th className="amount">Payable</th>}<th/></tr></thead><tbody>{data.parties.map(p=><tr key={p.id} className={editing?.id===p.id?'selected-row':''}><td><button className="text-button" onClick={()=>{setSelected(p.id);setEditing(undefined);}}>{p.business_name||p.name}</button>{p.business_name&&<small>{p.name}</small>}</td><td>{p.roles?.join(', ')}</td><td className="amount">{accountMoney(p.receivable)}</td>{canPayables&&<td className="amount">{accountMoney(p.payable,'payable')}</td>}<td><div className="row-actions"><Button variant="outline" onClick={()=>{setSelected(p.id);setEditing(undefined);}}>Ledger</Button>{(owner||!p.roles.includes('supplier'))&&<Button variant="outline" onClick={()=>setEditing(p)}>Edit</Button>}</div></td></tr>)}</tbody></table>{!data.parties.length&&<div className="empty"><Users size={28}/><p>No parties yet. Add your first party.</p></div>}</div><div className="form-actions party-pagination"><span>Showing page {page+1}</span><Button variant="outline" disabled={!page} onClick={()=>setPage(page-1)}>Previous</Button><Button variant="outline" disabled={(page+1)*50>=data.party_count} onClick={()=>setPage(page+1)}>Next</Button></div></section><section className="card party-editor-card"><PartyEditor key={(editorParty?.id??'new')+'-'+editorReset} owner={owner} party={editorParty} online={online} busy={posting.busy} onClose={clearPartyEditor} onSave={saveParty}/></section></div>}
        {tab==='parties'&&party&&<section className="card party-ledger-board"><div className="party-ledger-heading"><div className="supplier-store-icon"><Users size={28}/></div><div><h2>{party.business_name||party.name}</h2><p>Role: {party.roles?.join(', ')} <span>·</span> Credit limit: {party.credit_limit?money(party.credit_limit):'Not set'} <span>·</span> Terms: {party.payment_terms_days} days</p></div><div className="row-actions"><Button variant="outline" onClick={()=>{setSelected('');setEditing(party);}}>Edit party</Button>{canPost&&<Button onClick={()=>nav('payment')}>Record payment</Button>}</div></div><div className="account-tiles ledger-account-tiles">{data.accounts.map(a=><div key={a.id}><span>{a.side==='receivable'?'Customer account':'Supplier account'}</span><strong>{accountMoney(a.balance,a.side)}</strong><small>{paisa(a.balance)<0n?(a.side==='receivable'?'Available customer advance':'Supplier credit'):'Outstanding balance'}</small></div>)}</div><PartyStatement party={party} owner={owner} canLedger={canLedger} canPayables={canPayables} online={online} post={posting.post} busy={posting.busy} error={posting.error}/><details className="ledger-owner-tools"><summary>Open documents & account actions</summary><DocumentTable docs={data.documents}/>{owner&&<div className="two-cols"><OpeningForm party={party.id} post={posting.post} busy={posting.busy} online={online}/><SettlementForm party={party.id} post={posting.post} busy={posting.busy} online={online}/></div>}{owner&&data.settlements.length>0&&<><h3>Account settlements</h3>{data.settlements.map(s=><div className="finance-row" key={s.id}><span>{s.number} · {money(s.amount)}</span>{s.reversed?<span className="badge inactive">Reversed</span>:<Button variant="outline" disabled={!online||posting.busy} onClick={()=>{const reason=prompt('Reason for reversing this account settlement');if(reason)void posting.post('reverse_account_settlement',{p_settlement:s.id,p_reason:reason},'Settlement reversed');}}>Reverse</Button>}</div>)}</>}</details></section>}
        {canPost&&['payment','advances'].includes(tab)&&<section className="card finance-payment-page"><div className="finance-party-picker"><Label htmlFor="select-party">Party</Label><select id="select-party" value={selected} onChange={e=>setSelected(e.target.value)}><option value="" disabled hidden>Choose a party</option>{data.parties.map(p=><option key={p.id} value={p.id}>{p.name}</option>)}</select></div>{!selected&&<p className="empty">Choose a party to view balances and record a payment.</p>}{selected&&(tab==='payment'?<PaymentForm key={selected} data={data} party={selected} canPayables={canPayables} post={posting.post} busy={posting.busy} online={online}/>:<div className="advance-settlement-grid"><section className="advance-history-card"><h3>Customer advances & supplier credit</h3><AdvanceForm key={selected} data={data} post={posting.post} busy={posting.busy} online={online}/><h4>Source & history</h4><div className="table-wrap"><table><thead><tr><th>Reference</th><th>Type</th><th className="amount">Amount</th><th className="amount">Available</th></tr></thead><tbody>{data.sources.map(source=><tr key={source.id}><td>{source.number}</td><td>{source.kind.replaceAll('_',' ')}{source.reversed&&<small>Reversed</small>}</td><td className="amount">{money(source.amount)}</td><td className="amount">{money(source.available)}</td></tr>)}</tbody></table>{!data.sources.length&&<p className="empty">No funded credit sources have been recorded.</p>}</div></section>{owner&&<section className="advance-offset-card"><h3>Owner-authorized account offset</h3><div className="account-tiles">{data.accounts.map(account=><div key={account.id}><span>{account.side==='receivable'?'Receivable before offset':'Payable before offset'}</span><strong>{accountMoney(account.balance,account.side)}</strong></div>)}</div><SettlementForm party={selected} post={posting.post} busy={posting.busy} online={online}/></section>}</div>)}{selected&&tab==='advances'&&<DocumentTable docs={data.documents}/>}</section>}
        {tab==='cash'&&canCash&&<CashForm session={data.cash_session} post={posting.post} busy={posting.busy} online={online}/>}
        {tab==='methods'&&owner&&<MethodsForm methods={data.methods} post={posting.post} busy={posting.busy} online={online}/>}
      </>}
    </div>;
}
type Post = (fn: string, args: Record<string, unknown>, message: string) => Promise<boolean>;
type ActionProps = {
    post: Post;
    busy: boolean;
    online: boolean;
};
function PartyEditor({ party, owner, online, busy, onClose, onSave }: {
    party: Party | null;
    owner: boolean;
    online: boolean;
    busy: boolean;
    onClose: () => void;
    onSave: (values: PartyForm) => Promise<void>;
}) {
    const initialRoles = (party?.roles ?? []).filter((role): role is PartyForm['roles'][number] => role === 'shopkeeper' || role === 'supplier').slice(0, 1);
    const f = useForm<PartyForm>({ resolver: zodResolver(schema), defaultValues: { name: party?.name ?? '', business_name: party?.business_name ?? '', mobile: party?.mobile ?? '', address: party?.address ?? '', notes: party?.notes ?? '', credit_limit: party?.credit_limit ?? '', payment_terms_days: String(party?.payment_terms_days ?? 0), roles: initialRoles } });
    const selectedRole = f.watch('roles')[0];
    const availableRoles: PartyForm['roles'][number][] = owner ? ['shopkeeper', 'supplier'] : ['shopkeeper'];
    return <><div className="card-heading"><h2>{party ? 'Edit party' : 'Add party'}</h2><Button variant="outline" onClick={onClose} disabled={busy}>Clear</Button></div><form onSubmit={f.handleSubmit(onSave)}><fieldset disabled={!online || busy}><div className="two-cols">{[['name', 'Name'], ['business_name', 'Business / shop name'], ['mobile', 'Mobile'], ['payment_terms_days', 'Payment terms (days)']].map(([key, label]) => <div key={key}><Label htmlFor={'party-' + key}>{label}</Label><input id={'party-' + key} {...f.register(key as 'name' | 'business_name' | 'mobile' | 'payment_terms_days')}/>{f.formState.errors[key as keyof PartyForm] && <p className="field-error">{f.formState.errors[key as keyof PartyForm]?.message}</p>}</div>)}</div><div className="role-checks" role="radiogroup" aria-label="Party role">{availableRoles.map((role, index) => <label className="checkbox" key={role}><input type="radio" name="party-role" value={role} checked={selectedRole === role} required={index === 0} onChange={() => f.setValue('roles', [role], { shouldDirty: true, shouldValidate: true })}/>{role[0].toUpperCase() + role.slice(1)}</label>)}</div>{f.formState.errors.roles && <p className="field-error">{f.formState.errors.roles.message}</p>}<Label htmlFor="party-address">Address</Label><textarea id="party-address" {...f.register('address')}/>{owner && <><Label htmlFor="party-limit">Credit limit (optional)</Label><input id="party-limit" inputMode="decimal" {...f.register('credit_limit')}/>{f.formState.errors.credit_limit && <p className="field-error">{f.formState.errors.credit_limit.message}</p>}</>}<Label htmlFor="party-notes">Notes</Label><textarea id="party-notes" {...f.register('notes')}/><Button className="wide" disabled={!online || busy}>{busy ? 'Saving…' : 'Save party'}</Button></fieldset></form></>;
}
function MoneyField({ id, label, value, onChange, zero = false }: {
    id: string;
    label: string;
    value: string;
    onChange: (v: string) => void;
    zero?: boolean;
}) { return <><Label htmlFor={id}>{label}</Label><input id={id} inputMode="decimal" required pattern="[0-9]+([.][0-9]{1,2})?" placeholder={zero ? '0.00' : 'Enter amount'} value={value} onChange={e => onChange(e.target.value)}/></>; }
function DocumentTable({ docs }: {
    docs: Doc[];
}) { return <div className="table-wrap"><table><thead><tr><th>Document</th><th>Account</th><th>Due date</th><th className="amount">Total</th><th className="amount">Open balance</th></tr></thead><tbody>{docs.filter(d => paisa(d.open) > 0n).map(d => <tr key={d.id}><td>{d.number}<small>{d.kind.replaceAll('_', ' ')}</small></td><td>{d.side}</td><td>{d.due_date}</td><td className="amount">{money(d.total)}</td><td className="amount">{money(d.open)}</td></tr>)}</tbody></table>{!docs.some(d => paisa(d.open) > 0n) && <p className="empty">No open documents.</p>}</div>; }
function PaymentForm({ data, party, canPayables, post, busy, online }: ActionProps & {
    data: FinanceData;
    party: string;
    canPayables: boolean;
}) {
    const [side, setSide] = useState(canPayables && new URLSearchParams(window.location.search).get('side') === 'payable' ? 'payable' : 'receivable'), [value, setValue] = useState(''), [method, setMethod] = useState(''), [mode, setMode] = useState('auto'), [manual, setManual] = useState<Record<string, string>>({}), [reference, setReference] = useState(''), [notes, setNotes] = useState(''), [error, setError] = useState('');
    const methods = data.methods.filter(m => m.is_active), methodId = method || methods.find(m => m.affects_cash_drawer)?.id || methods[0]?.id, chosen = methods.find(m => m.id === methodId);
    async function submit(e: React.FormEvent) { e.preventDefault(); setError(''); try {
        amount(value);
        const allocations = mode === 'auto' ? null : mode === 'advance' ? [] : Object.entries(manual).filter(([, v]) => v && paisa(v) > 0n).map(([document_id, v]) => ({ document_id, amount: amount(v) }));
        if (allocations && allocations.reduce((sum, a) => sum + paisa(a.amount), 0n) > paisa(value))
            throw new Error('Allocated amounts exceed the payment.');
        if (await post('post_party_payment', { p_party: party, p_side: side, p_amount: value, p_method: methodId, p_allocations: allocations, p_reference: reference, p_notes: notes, p_context: mode === 'advance' ? 'advance' : 'collection' }, 'Payment posted')) {
            setValue('');
            setManual({});
            setReference('');
            setNotes('');
        }
    }
    catch (e) {
        setError(friendly(e));
    } }
    const outstanding=data.accounts.find(a=>a.side===side)?.balance??'0';
    let nextBalance:string|null,enteredPayment='—';try{const entered=paisa(value||'0');if(entered<0n)throw new Error('Negative preview');enteredPayment=money(value||'0');const cents=paisa(outstanding)-entered;const abs=cents<0n?-cents:cents;nextBalance=(cents<0n?'-':'')+String(abs/100n)+'.'+String(abs%100n).padStart(2,'0');paisa(nextBalance);}catch{nextBalance=null;}
    const dueDocs=data.documents.filter(d=>d.side===side&&paisa(d.open)>0n);
    return <form className="payment-editor" onSubmit={submit}><fieldset disabled={!online||busy}><div className="payment-editor-grid"><section className="payment-details-card"><h3>Payment details</h3><Label htmlFor="payment-side">Account</Label><select id="payment-side" value={side} onChange={e=>{setSide(e.target.value);setManual({});}}><option value="receivable">Receive from shopkeeper</option>{canPayables&&<option value="payable">Pay supplier</option>}</select><div className="commerce-summary-row"><span>{side==='receivable'?'Outstanding receivable':'Current payable'}</span><strong>{accountMoney(outstanding,side)}</strong></div><MoneyField id="payment-amount" label={side==='receivable'?'Receive amount (Rs)':'Payment amount (Rs)'} value={value} onChange={setValue}/><Label htmlFor="payment-method">Payment method</Label><select id="payment-method" value={methodId??''} required onChange={e=>setMethod(e.target.value)}>{methods.map(m=><option key={m.id} value={m.id}>{m.name}</option>)}</select><div className="payment-method-buttons">{methods.map(m=><button type="button" key={m.id} className={methodId===m.id?'selected':''} onClick={()=>setMethod(m.id)}>{m.name}</button>)}</div>{chosen?.affects_cash_drawer&&!data.cash_session&&<Notice error>Open a cash session before recording a cash payment.</Notice>}<Label htmlFor="payment-reference">Reference</Label><input id="payment-reference" value={reference} onChange={e=>setReference(e.target.value)}/><Label htmlFor="payment-notes">Notes</Label><textarea id="payment-notes" value={notes} onChange={e=>setNotes(e.target.value)}/></section><section className="payment-allocation-card"><h3>Invoice allocation</h3><div className="payment-allocation-options">{[['auto','Oldest due first'],['manual','Manual selection'],['advance','Keep as advance / credit']].map(([id,label])=><label className="checkbox" key={id}><input type="radio" name="payment-allocation-mode" value={id} checked={mode===id} onChange={()=>setMode(id)}/>{label}</label>)}</div>{mode==='advance'?<Notice>The payment remains available for a later invoice.</Notice>:<div className="table-wrap"><table><thead><tr><th>Invoice</th><th>Due date</th><th className="amount">Due (Rs)</th>{mode==='manual'&&<th className="amount">Allocate (Rs)</th>}</tr></thead><tbody>{dueDocs.map(d=><tr key={d.id}><td>{d.number}</td><td>{d.due_date||'—'}</td><td className="amount">{money(d.open)}</td>{mode==='manual'&&<td><input aria-label={'Allocate to '+d.number} inputMode="decimal" placeholder="0.00" value={manual[d.id]??''} onChange={e=>setManual({...manual,[d.id]:e.target.value})}/></td>}</tr>)}</tbody></table>{!dueDocs.length&&<p className="empty">No due invoices. The payment will remain available credit.</p>}</div>}<div className="payment-balance-preview"><div><span>Current balance</span><strong>{accountMoney(outstanding,side)}</strong></div><div><span>Payment entered</span><strong>{enteredPayment}</strong></div><div><span>New account balance</span><strong>{nextBalance===null?'—':accountMoney(nextBalance,side)}</strong></div></div><p className="hint">Collections settle balances. Unallocated funds remain available credit.</p><div className="form-actions"><Button disabled={!online||busy||!methodId||(!!chosen?.affects_cash_drawer&&!data.cash_session)}>{busy?'Posting…':side==='receivable'?'Record payment':'Record supplier payment'}</Button></div></section></div>{error&&<Notice error>{error}</Notice>}</fieldset></form>;
}
function AdvanceForm({ data, post, busy, online }: ActionProps & {
    data: FinanceData;
}) {
    const [source, setSource] = useState(''), [action, setAction] = useState('allocate'), [document, setDocument] = useState(''), [value, setValue] = useState(''), [method, setMethod] = useState(''), [reason, setReason] = useState(''), [error, setError] = useState('');
    const sources = data.sources.filter(s => paisa(s.available) > 0n), selected = sources.find(s => s.id === source), docs = data.documents.filter(d => d.side === selected?.side && paisa(d.open) > 0n);
    async function submit(e: React.FormEvent) { e.preventDefault(); setError(''); try {
        amount(value);
        if (!selected || paisa(value) > paisa(selected.available))
            throw new Error('Choose a funded source with enough available credit.');
        const saved = action === 'allocate' ? await post('allocate_funds', { p_source: source, p_document: document, p_amount: value, p_type: 'advance' }, 'Advance applied') : await post('post_refund', { p_source: source, p_amount: value, p_method: method, p_reason: reason }, 'Refund posted');
        if (saved) {
            setValue('');
            setReason('');
        }
    }
    catch (e) {
        setError(friendly(e));
    } }
    return <>{!sources.length ? <p className="empty">This party has no available advances or supplier credit.</p> : <form className="advance-editor" onSubmit={submit}><fieldset disabled={!online || busy}><div className="two-cols"><div><Label htmlFor="advance-source">Available funded credit</Label><select id="advance-source" required value={source} onChange={e => { setSource(e.target.value); setDocument(''); }}><option value="" disabled hidden>Choose credit source</option>{sources.map(s => <option key={s.id} value={s.id}>{s.number} · {s.side} · {money(s.available)} available</option>)}</select><MoneyField id="advance-amount" label="Amount (Rs)" value={value} onChange={setValue}/></div><div><Label htmlFor="advance-action">Action</Label><select id="advance-action" value={action} onChange={e => setAction(e.target.value)}><option value="allocate">Apply to an open document</option><option value="refund">Refund / receive supplier refund</option></select>{action === 'allocate' ? <><Label htmlFor="advance-document">Document</Label><select id="advance-document" value={document} required onChange={e => setDocument(e.target.value)}><option value="" disabled hidden>Choose an open document</option>{docs.map(d => <option key={d.id} value={d.id}>{d.number} · {money(d.open)} due</option>)}</select></> : <><Label htmlFor="refund-method">Refund method</Label><select id="refund-method" required value={method} onChange={e => setMethod(e.target.value)}><option value="" disabled hidden>Choose method</option>{data.methods.filter(m => m.is_active).map(m => <option key={m.id} value={m.id}>{m.name}</option>)}</select><Label htmlFor="refund-reason">Reason</Label><input id="refund-reason" required value={reason} onChange={e => setReason(e.target.value)}/></>}</div></div>{error && <Notice error>{error}</Notice>}<div className="form-actions"><Button disabled={!online || busy}>{busy ? 'Posting…' : action === 'allocate' ? 'Apply advance' : 'Post refund'}</Button></div></fieldset></form>}</>;
}
function CashForm({ session, post, busy, online }: ActionProps & {
    session: Cash | null;
}) {
    const denominations = [5000, 1000, 500, 100, 50, 20, 10], closingDenominations = [5000, 1000, 500, 100, 50, 20, 10, 5, 2, 1], [value, setValue] = useState(''), [notes, setNotes] = useState(''), [error, setError] = useState(''), [counts, setCounts] = useState<Record<number, string>>(() => Object.fromEntries(denominations.map(d => [d, '0'])));
    useEffect(() => { setValue(''); setNotes(''); setCounts(Object.fromEntries(denominations.map(d => [d, '0']))); }, [session?.id]);
    const counted = denominations.reduce((sum, d) => sum + d * (Number(counts[d]) || 0), 0), difference = session ? BigInt(counted) * 100n - paisa(session.expected_cash) : 0n, absDifference = difference < 0n ? -difference : difference, differenceText = `${difference < 0n ? '-' : ''}${absDifference / 100n}.${(absDifference % 100n).toString().padStart(2, '0')}`;
    async function submit(e: React.FormEvent) { e.preventDefault(); setError(''); try {
        if (session) {
            if (!confirm('Close this cash session? Its movements will be locked.'))
                return;
            await post('close_cash_session_counted', { p_session: session.id, p_denominations: closingDenominations.map(denomination => ({ denomination, count: Number(counts[denomination] || 0) })), p_notes: notes }, 'Cash session closed');
        }
        else {
            amount(value, true);
            await post('open_cash_session', { p_opening_cash: value }, 'Cash session opened');
        }
    }
    catch (e) {
        setError(friendly(e));
    } }
    return <section className="card cash-card"><h3><Wallet size={20}/>{session ? 'Cash closing' : 'Open cash session'}</h3><p className="muted">One cash session is shared by the shop. Bank and digital payments do not change the drawer.</p>{session && <><div className="account-tiles"><div><span>Session</span><strong>{session.number}</strong><small>{session.business_date}</small></div><div><span>Opening cash</span><strong>{money(session.opening_cash)}</strong></div><div><span>Expected cash</span><strong>{money(session.expected_cash)}</strong></div></div><div className="account-tiles cash-breakdown">{[['Cash sales', session.cash_sales], ['Credit collections', session.credit_collections], ['Repair deposits', session.repair_deposits], ['Supplier cash paid', session.supplier_cash_paid], ['Expenses paid', session.expenses_paid], ['Refunds paid', session.refunds_paid]].map(([label, amountValue]) => <div key={label as string}><span>{label}</span><strong>{money(amountValue as string | undefined)}</strong></div>)}</div><div className="cash-count-total"><span>Counted cash</span><strong>{money(String(counted))}</strong></div><div className={`reconciliation-difference ${difference === 0n ? 'balanced' : 'variance'}`}><span>Difference</span><strong>{money(differenceText)}</strong></div></>}
 <form onSubmit={submit}><fieldset disabled={!online || busy}>{session ? <><div className="denomination-list"><div className="denomination-head"><span>Denomination</span><span>Count</span><span>Amount</span></div>{denominations.map(d => <div className="denomination-row" key={d}><strong>Rs. {d.toLocaleString('en-PK')}</strong><input aria-label={`Count of Rs. ${d}`} type="number" min="0" max="100000" step="1" value={counts[d] ?? '0'} onChange={e => setCounts({ ...counts, [d]: e.target.value })}/><span>{money(String(d * (Number(counts[d]) || 0)))}</span></div>)}</div><Label htmlFor="cash-notes">Closing notes</Label><textarea id="cash-notes" value={notes} onChange={e => setNotes(e.target.value)}/><div className="mini-note"><LockKeyhole size={18}/>Closed sessions cannot be edited. Later corrections are linked to the next open session.</div></> : <MoneyField id="cash-value" label="Opening cash (Rs)" value={value} onChange={setValue} zero/>}{error && <Notice error>{error}</Notice>}<Button className="wide" disabled={!online || busy}>{busy ? 'Posting…' : session ? 'Close cash session' : 'Open cash session'}</Button></fieldset></form></section>;
}
function OpeningForm({ party, post, busy, online }: ActionProps & {
    party: string;
}) {
    const [side, setSide] = useState('receivable'), [value, setValue] = useState(''), [date, setDate] = useState(''), [description, setDescription] = useState('Opening balance'), [error, setError] = useState('');
    return <form className="financial-subform" onSubmit={async (e) => { e.preventDefault(); setError(''); try {
        amount(value);
        if (confirm('Post this opening balance? It cannot be edited afterwards.')) {
            if (await post('post_opening_balance', { p_party: party, p_side: side, p_amount: value, p_date: date, p_description: description }, 'Opening balance posted'))
                setValue('');
        }
    }
    catch (e) {
        setError(friendly(e));
    } }}><h3>Post opening balance</h3><fieldset disabled={!online || busy}><Label htmlFor="opening-side">Account</Label><select id="opening-side" value={side} onChange={e => setSide(e.target.value)}><option value="receivable">Customer owes us</option><option value="payable">We owe supplier</option></select><MoneyField id="opening-amount" label="Opening amount (Rs)" value={value} onChange={setValue}/><Label htmlFor="opening-date">Date before go-live</Label><input id="opening-date" type="date" required value={date} onChange={e => setDate(e.target.value)}/><Label htmlFor="opening-description">Description</Label><input id="opening-description" required value={description} onChange={e => setDescription(e.target.value)}/>{error && <Notice error>{error}</Notice>}<Button className="wide" disabled={!online || busy}>Post opening balance</Button></fieldset></form>;
}
function SettlementForm({ party, post, busy, online }: ActionProps & {
    party: string;
}) {
    const [value, setValue] = useState(''), [reason, setReason] = useState(''), [error, setError] = useState('');
    return <form className="financial-subform" onSubmit={async (e) => { e.preventDefault(); setError(''); try {
        amount(value);
        if (confirm('Offset this amount between this party’s customer and supplier accounts?')) {
            if (await post('post_account_settlement', { p_party: party, p_amount: value, p_reason: reason }, 'Account settlement posted')) {
                setValue('');
                setReason('');
            }
        }
    }
    catch (e) {
        setError(friendly(e));
    } }}><h3><ArrowRightLeft size={17}/>Owner account settlement</h3><p className="hint">An explicit, non-cash offset between the same party’s two accounts. Both must have an outstanding balance.</p><fieldset disabled={!online || busy}><MoneyField id="settlement-amount" label="Offset amount (Rs)" value={value} onChange={setValue}/><Label htmlFor="settlement-reason">Reason</Label><textarea id="settlement-reason" required value={reason} onChange={e => setReason(e.target.value)}/>{error && <Notice error>{error}</Notice>}<Button className="wide" disabled={!online || busy}>Post account settlement</Button></fieldset></form>;
}
function MethodsForm({ methods, post, busy, online }: ActionProps & {
    methods: Method[];
}) {
    const [editing, setEditing] = useState<Method | null>(null), [name, setName] = useState(''), [cash, setCash] = useState(false), [active, setActive] = useState(true);
    return <section className="card"><h3>Payment methods</h3><div className="table-wrap"><table><thead><tr><th>Method</th><th>Affects drawer</th><th>Status</th><th /></tr></thead><tbody>{methods.map(m => <tr key={m.id}><td>{m.name}</td><td>{m.affects_cash_drawer ? 'Yes' : 'No'}</td><td>{m.is_active ? 'Active' : 'Inactive'}</td><td><Button variant="outline" onClick={() => { setEditing(m); setName(m.name); setCash(m.affects_cash_drawer); setActive(m.is_active); }}>Edit</Button></td></tr>)}</tbody></table></div><form onSubmit={async (e) => { e.preventDefault(); if (await post('save_payment_method', { p_id: editing?.id ?? null, p_name: name, p_cash: cash, p_active: active }, 'Payment method saved')) {
        setEditing(null);
        setName('');
        setCash(false);
        setActive(true);
    } }}><fieldset disabled={!online || busy}><h3 style={{ marginTop: 25 }}>{editing ? 'Edit payment method' : 'Add payment method'}</h3><Label htmlFor="method-name">Name</Label><input id="method-name" required maxLength={60} value={name} onChange={e => setName(e.target.value)}/><label className="checkbox"><input type="checkbox" checked={cash} onChange={e => setCash(e.target.checked)}/>Affects cash drawer</label><label className="checkbox"><input type="checkbox" checked={active} onChange={e => setActive(e.target.checked)}/>Active</label><p className="hint">Drawer behavior cannot change after a method has transaction history.</p><div className="form-actions">{editing && <Button type="button" variant="outline" onClick={() => { setEditing(null); setName(''); }}>Cancel edit</Button>}<Button disabled={!online || busy}>Save payment method</Button></div></fieldset></form></section>;
}
