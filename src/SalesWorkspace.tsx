import { useEffect, useMemo, useRef, useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { Check, Minus, Plus, Printer, ReceiptText, RotateCcw, Search, ShoppingCart, Smartphone, X } from 'lucide-react';
import { Button, Label, Notice, SuccessNotice } from './components/ui';
import PageHeadingIcon from './components/PageHeadingIcon';
import { SalesReceipt } from './components/SalesReceipt';
import { client, friendly } from './lib/supabase';
import { money, paisa } from './lib/money';
import './commerce-board.css';
type Product = {
    id: string;
    name: string;
    sku: string;
    barcode: string | null;
    type: 'phone' | 'accessory' | 'repair_part' | 'service';
    retail_price: string;
    wholesale_price: string | null;
    average_cost: string | null;
    stock: number;
    brand: string | null;
    model: string | null;
};
type Unit = {
    id: string;
    product_id: string;
    product_name: string;
    sku: string;
    asking_price: string;
    condition: string;
    storage: string;
    pta_status: string;
    identifiers: {
        kind: string;
        slot: number;
        value: string;
    }[];
};
type Advance = {
    source_id: string;
    available: string;
    created_at: string;
};
type Customer = {
    id: string;
    name: string;
    mobile: string;
    credit_limit: string | null;
    terms: number;
    balance: string;
    advances: Advance[];
};
type SaleParty = {
    id: string;
    name: string;
    mobile: string;
    roles: ('shopkeeper' | 'supplier')[];
    credit_limit: string | null;
    terms: number;
    balance: string;
};
type Method = {
    id: string;
    name: string;
    affects_cash_drawer: boolean;
};
type SaleLine = {
    id: string;
    product_id: string;
    product_name: string;
    sku: string;
    product_type: string;
    phone_unit_id: string | null;
    qty: number;
    returned_qty?: number;
    unit_price: string;
    discount: string;
    invoice_discount: string;
    tax_amount: string;
    round_off: string;
    line_total: string;
    cost_amount: string | null;
    identifiers: string[];
};
type Sale = {
    id: string;
    number: string;
    party_id: string | null;
    customer: string | null;
    mobile: string | null;
    business_date: string;
    created_at: string;
    created_by: string;
    subtotal: string;
    discount: string;
    tax_amount: string;
    round_off: string;
    total: string;
    paid: string;
    due: string;
    trade_in_purchase_id: string | null;
    lines: SaleLine[];
    payments?: {
        number: string;
        method: string;
        amount: string;
        tendered: string | null;
        change: string;
        reference: string;
    }[];
    advances?: {
        amount: string;
    }[];
    settlement?: string;
    trade_in?: {
        unit_id: string;
        model: string;
        agreed_value: string;
        masked_cnic: string;
        reversed: boolean;
    };
};
type Parked = {
    id: string;
    label: string;
    payload: SalePayload;
    created_at: string;
    updated_at: string;
};
type ReturnLine = {
    sale_line_id: string;
    qty: number;
    amount: string;
    disposition: string;
};
type SaleReturn = {
    id: string;
    sale_id: string;
    number: string;
    total: string;
    reason: string;
    created_at: string;
    source_id: string | null;
    applied: string;
    released: string;
    available: string;
    lines: ReturnLine[];
};
type Settings = {
    shop_name: string;
    address: string;
    phone: string;
    receipt_footer: string;
    return_policy: string;
    tax_enabled: boolean;
    tax_name: string;
    tax_rate: string;
    tax_inclusive: boolean;
    round_to_rupee: boolean;
};
type SalesData = {
    products: Product[];
    units: Unit[];
    customers: Customer[];
    methods: Method[];
    settings: Settings;
    discount_limit: string;
    cash_session: unknown;
    parked: Parked[];
    sales: Sale[];
    returns: SaleReturn[];
};
type CartLine = {
    key: string;
    product_id: string;
    phone_unit_id?: string;
    qty: number;
    unit_price: string;
    discount: string;
};
type SalePayload = {
    party_id: string | null;
    lines: {
        product_id: string;
        phone_unit_id?: string;
        qty: number;
        unit_price: string;
        discount: string;
    }[];
    invoice_discount: string;
    apply_tax: boolean;
    expected_total?: string;
    payments?: {
        method_id: string;
        amount: string;
        cash_tendered?: string;
        reference?: string;
    }[];
    advance_allocations?: {
        source_id: string;
        amount: string;
    }[];
};
type PaymentRow = {
    method_id: string;
    amount: string;
    tender: string;
    reference: string;
};
type Quote = {
    subtotal: string;
    line_discount: string;
    invoice_discount: string;
    discount: string;
    tax_amount: string;
    tax_name: string;
    tax_inclusive: boolean;
    round_off: string;
    total: string;
    lines: {
        product_name: string;
        sku: string;
        qty: number;
        unit_price: string;
        unit_cost?: string;
        net: string;
        line_discount: string;
        invoice_discount: string;
        tax_amount: string;
        round_off: string;
        line_total: string;
    }[];
};
function previewMoney(value:string){try{return money(value);}catch{const numeric=Number(value);return Number.isFinite(numeric)?money(numeric.toFixed(2)):'—';}}
function centsOrZero(value:string){try{return Number(paisa(value));}catch{return 0;}}
export default function SalesWorkspace({ online, owner }: {
    online: boolean;
    owner: boolean;
}) {
    const cache = useQueryClient();
    const [partySearch, setPartySearch] = useState(''), [partySearchOpen, setPartySearchOpen] = useState(false), [partyOptionIndex, setPartyOptionIndex] = useState(0);
    const [tab, setTab] = useState<'pos' | 'parked' | 'history' | 'returns'>('pos');
    const [category, setCategory] = useState('all');
    const [printingSale, setPrintingSale] = useState<Sale | null>(null);
    const [search, setSearch] = useState(''), [partyId, setPartyId] = useState(''), [cart, setCart] = useState<CartLine[]>([]), [invoiceDiscount, setInvoiceDiscount] = useState(''), [discountPercent, setDiscountPercent] = useState(''), [discountMode, setDiscountMode] = useState<'amount' | 'percent'>('amount'), [applyTax, setApplyTax] = useState(false), [priceMode, setPriceMode] = useState<'retail' | 'wholesale'>('retail');
    const [paymentRow, setPaymentRow] = useState<PaymentRow | null>(null), [paymentMode, setPaymentMode] = useState<'cash' | 'bank' | 'credit'>('cash'), [advanceAmounts, setAdvanceAmounts] = useState<Record<string, string>>({});
    const [posting, setPosting] = useState(false), [error, setError] = useState(''), [message, setMessage] = useState(''), [selectedSale, setSelectedSale] = useState<Sale | null>(null), [returning, setReturning] = useState(false), [reversing, setReversing] = useState(false), [returnReason, setReturnReason] = useState(''), [returnQty, setReturnQty] = useState<Record<string, string>>({}), [returnDisposition, setReturnDisposition] = useState<Record<string, string>>({}), [refundAmount, setRefundAmount] = useState(''), [refundMethod, setRefundMethod] = useState(''), [tradeReason, setTradeReason] = useState(''), [tradeRecovery, setTradeRecovery] = useState(''), [tradeRecoveryMethod, setTradeRecoveryMethod] = useState(''), [allowTradeCredit, setAllowTradeCredit] = useState(false), [paper, setPaper] = useState<'80mm' | 'A4'>('80mm');
    const opKey = useRef<{
        signature: string;
        id: string;
    } | null>(null), locked = useRef(false);
    const query = useQuery({ queryKey: ['sales'], queryFn: async () => { const { data, error } = await client().rpc('get_sales_data', { p_search: '' }); if (error)
            throw error; return data as SalesData; } });
    const partiesQuery = useQuery({ queryKey: ['sale-party-options'], queryFn: async () => { const { data, error } = await client().rpc('get_sale_parties'); if (error) throw error; return data as SaleParty[]; } });
    const data = query.data, saleParties = partiesQuery.data ?? [], saleParty = saleParties.find(x => x.id === partyId), customer = data?.customers.find(x => x.id === partyId), cashMethod = data?.methods.find(x => x.affects_cash_drawer), bankMethod = data?.methods.find(x => /bank|transfer/i.test(x.name));
    const partySearchTerm = partySearch.trim().toLowerCase(), filteredSaleParties = saleParties.filter(p => (p.name + ' ' + p.mobile).toLowerCase().includes(partySearchTerm));
    const shopkeeperOptions = filteredSaleParties.filter(p => p.roles.includes('shopkeeper')), supplierOptions = filteredSaleParties.filter(p => p.roles.includes('supplier')), keyboardSaleParties = [...shopkeeperOptions, ...supplierOptions];
    const selectedPartyLabel = saleParty ? saleParty.name + (saleParty.mobile ? ' · ' + saleParty.mobile : '') : 'Walk-in customer';
    const fixedDiscountValid = discountMode !== 'amount' || invoiceDiscount.trim() === '' || (Number.isFinite(Number(invoiceDiscount)) && Number(invoiceDiscount) >= 0);
    const percentValue = discountMode === 'percent' && discountPercent.trim() !== '' ? Number(discountPercent) : 0;
    const discountPercentValid = discountMode !== 'percent' || (Number.isFinite(percentValue) && percentValue >= 0 && percentValue <= 100);
    const discountInputsValid = fixedDiscountValid && discountPercentValid;
    const percentBaseCents = cart.reduce((sum, line) => sum + Math.max(0, centsOrZero(line.unit_price) * line.qty - centsOrZero(line.discount)), 0);
    const percentDiscountCents = discountPercentValid ? Math.round(percentBaseCents * percentValue / 100) : 0;
    const combinedInvoiceDiscount = (((discountMode === 'amount' ? Math.max(0, centsOrZero(invoiceDiscount)) : 0) + (discountMode === 'percent' ? percentDiscountCents : 0)) / 100).toFixed(2);
    const quotePayload = useMemo(() => ({ party_id: partyId || null, lines: cart.map(({ product_id, phone_unit_id, qty, unit_price, discount }) => ({ product_id, phone_unit_id, qty, unit_price, discount })), invoice_discount: combinedInvoiceDiscount, apply_tax: applyTax }), [partyId, cart, combinedInvoiceDiscount, applyTax]);
    const [quote, setQuote] = useState<Quote | null>(null), [quoteError, setQuoteError] = useState(''), [quotePending, setQuotePending] = useState(false);
    useEffect(() => { let current = true; if (!cart.length) {
        setQuote(null);
        setQuoteError('');
        setQuotePending(false);
        return;
    } if (!discountInputsValid) {
        setQuote(null);
        setQuoteError('Enter a valid discount amount and a percentage between 0 and 100.');
        setQuotePending(false);
        return;
    } setQuotePending(true); const timer = window.setTimeout(async () => { const { data, error } = await client().rpc('quote_sale', { p_data: quotePayload }); if (!current)
        return; setQuotePending(false); if (error) {
        setQuote(null);
        setQuoteError(friendly(error));
    }
    else {
        setQuote(data as Quote);
        setQuoteError('');
    } }, 250); return () => { current = false; window.clearTimeout(timer); }; }, [cart.length, quotePayload, discountInputsValid]);
    useEffect(() => { if (!data)
        return; setApplyTax(data.settings.tax_enabled); setRefundMethod(data.methods[0]?.id ?? ''); setTradeRecoveryMethod(data.methods[0]?.id ?? ''); }, [data]);
    async function runRpc(fn: string, args: Record<string, unknown>, success: string): Promise<Record<string, unknown> | null> {
        if (locked.current)
            return null;
        locked.current = true;
        setPosting(true);
        setError('');
        setMessage('');
        try {
            if (!online)
                throw new Error('Reconnect before posting.');
            const signature = JSON.stringify({ fn, args });
            if (opKey.current?.signature !== signature)
                opKey.current = { signature, id: crypto.randomUUID() };
            const { data, error } = await client().rpc(fn, { ...args, p_idempotency_key: opKey.current.id });
            if (error)
                throw error;
            opKey.current = null;
            setMessage(success + (data?.number ? ' · ' + data.number : ''));
            await Promise.all(['sales', 'inventory', 'purchases', 'finance'].map(key => cache.invalidateQueries({ queryKey: [key] })));
            return (data ?? {}) as Record<string, unknown>;
        }
        catch (e) {
            setError(friendly(e));
            return null;
        }
        finally {
            locked.current = false;
            setPosting(false);
        }
    }
    function chooseSaleParty(nextPartyId: string) {
        setPartyId(nextPartyId);
        setAdvanceAmounts({});
        setPartySearch('');
        setPartySearchOpen(false);
        setPartyOptionIndex(0);
        if (!nextPartyId && paymentMode === 'credit')
            selectPaymentType('cash');
    }
    function addProduct(product: Product) { const unit_price = priceMode === 'wholesale' ? (product.wholesale_price ?? product.retail_price) : product.retail_price; setCart(lines => { const old = lines.find(x => x.product_id === product.id && !x.phone_unit_id); if (old)
        return lines.map(x => x.key === old.key ? { ...x, qty: x.qty + 1 } : x); return [...lines, { key: crypto.randomUUID(), product_id: product.id, qty: 1, unit_price, discount: '0' }]; }); }
    function addUnit(unit: Unit) { setCart(lines => lines.some(x => x.phone_unit_id === unit.id) ? lines : [...lines, { key: crypto.randomUUID(), product_id: unit.product_id, phone_unit_id: unit.id, qty: 1, unit_price: unit.asking_price, discount: '0' }]); }
    function updateLine(key: string, patch: Partial<CartLine>) { setCart(lines => lines.map(line => line.key === key ? { ...line, ...patch } : line)); }
    function clearCart() { setCart([]); setInvoiceDiscount(''); setDiscountPercent(''); setAdvanceAmounts({}); setPaymentRow(cashMethod ? { method_id: cashMethod.id, amount: '', tender: '', reference: '' } : null); setPaymentMode('cash'); }
    function selectPaymentType(mode: 'cash' | 'bank' | 'credit') {
        if (mode === 'credit') {
            setPaymentMode(mode);
            setPaymentRow(null);
            return;
        }
        const method = mode === 'cash' ? cashMethod : bankMethod;
        if (!method)
            return;
        setPaymentMode(mode);
        setPaymentRow(row => ({ method_id: method.id, amount: row?.amount ?? '', tender: method.affects_cash_drawer ? (row?.tender.trim() ? row.tender : row?.amount ?? '') : '', reference: row?.reference ?? '' }));
    }
    function changePaymentReceived(value:string) {
        const methods = data?.methods ?? [];
        const targetMethod = methods.find(method => method.id === paymentRow?.method_id) ?? cashMethod ?? methods[0];
        const requested = value.trim() === '' ? 0 : Number(value);
        if (!Number.isFinite(requested) || requested < 0)
            return;
        if (!targetMethod)
            return;
        if (!quote || quotePending)
            return;
        const available = Math.max(0, (Number(quote?.total) || 0) - settlementApplied);
        const appliedAmount = value.trim() === '' ? '' : (requested <= available ? value : available.toFixed(2));
        setPaymentRow(row => ({ method_id: targetMethod.id, amount: appliedAmount, tender: targetMethod.affects_cash_drawer ? value : appliedAmount, reference: row?.reference ?? '' }));
    }
    async function completeSale() {
        if (!quote || !cart.length)
            return;
        if (partyId && !saleParty) {
            setError('Choose a Shopkeeper or Supplier account, or use Walk-in customer.');
            return;
        }
        if (paymentMode === 'credit' && !saleParty) {
            setError('Select a Shopkeeper or Supplier before completing a credit sale.');
            return;
        }
        const payments = paymentMode !== 'credit' && paymentRow?.amount.trim() ? [{ method_id: paymentRow.method_id, amount: paymentRow.amount.trim(), cash_tendered: paymentRow.tender.trim() || paymentRow.amount.trim(), reference: paymentRow.reference.trim() }] : [];
        const advance_allocations = Object.entries(advanceAmounts).filter(([, amount]) => amount.trim()).map(([source_id, amount]) => ({ source_id, amount: amount.trim() }));
        const sale: SalePayload = { ...quotePayload, expected_total: quote.total, payments, advance_allocations };
        const result = await runRpc('post_sale', { p_data: sale }, 'Sale posted');
        if (result) {
            setSelectedSale(null);
            clearCart();
            setTab('history');
            await query.refetch();
        }
    }
    async function parkCart() { if (!cart.length)
        return; const payload: SalePayload = { ...quotePayload }; const label = saleParty?.name ?? ''; const result = await runRpc('park_sale', { p_payload: payload, p_label: label }, 'Sale parked'); if (result) {
        clearCart();
        setTab('parked');
        await query.refetch();
    } }
    async function removeParked(id: string) { setError(''); const { error } = await client().rpc('delete_parked_sale', { p_id: id }); if (error)
        setError(friendly(error));
    else {
        setMessage('Parked sale removed.');
        await query.refetch();
    } }
    function resumeParked(draft: Parked) { const p = draft.payload; const eligiblePartyId = p.party_id && saleParties.some(x => x.id === p.party_id) ? p.party_id : ''; setCart((p.lines ?? []).map(line => ({ ...line, key: crypto.randomUUID() }))); setPartyId(eligiblePartyId); setAdvanceAmounts({}); if (!eligiblePartyId && paymentMode === 'credit') selectPaymentType('cash'); setInvoiceDiscount(p.invoice_discount ?? '0'); setApplyTax(p.apply_tax ?? false); setTab('pos'); setMessage('Parked cart resumed. Check stock and prices before completing sale.'); }
    function beginReturn(sale: Sale) { setSelectedSale(sale); setReturning(true); setReversing(false); setReturnQty({}); setReturnDisposition(Object.fromEntries(sale.lines.map(l => [l.id, l.product_type === 'phone' ? 'quarantined' : 'sellable']))); setReturnReason(''); setRefundAmount(''); setTab('history'); }
    async function submitReturn() { if (!selectedSale)
        return; const lines = selectedSale.lines.filter(l => Number(returnQty[l.id] ?? 0) > 0).map(l => ({ sale_line_id: l.id, qty: Number(returnQty[l.id]), disposition: returnDisposition[l.id] ?? 'sellable' })); if (!lines.length) {
        setError('Enter a return quantity for at least one item.');
        return;
    } const result = await runRpc('post_sale_return', { p_data: { sale_id: selectedSale.id, reason: returnReason, lines } }, 'Return posted'); if (result) {
        setMessage(`Return posted · ${String(result.number ?? '')} · available credit ${money(String(result.released ?? '0'))}`);
        setReturning(false);
        setSelectedSale(null);
        await query.refetch();
        setTab('returns');
    } }
    async function refundCredit(sourceId: string, amount: string) { const method = refundMethod; if (!method) {
        setError('Choose a refund method.');
        return;
    } await runRpc('refund_sale_return_credit', { p_source: sourceId, p_amount: refundAmount || amount, p_method: method, p_reason: 'Customer sale return refund' }, 'Return refund recorded'); setRefundAmount(''); await query.refetch(); }
    async function reverseTradein(sale: Sale) { if (!sale.trade_in_purchase_id)
        return; const payments = tradeRecovery.trim() ? [{ method_id: tradeRecoveryMethod, amount: tradeRecovery.trim(), cash_tendered: tradeRecovery.trim() }] : []; const result = await runRpc('reverse_trade_in', { p_data: { sale_id: sale.id, reason: tradeReason, payments, allow_credit: allowTradeCredit } }, 'Trade-in reversed'); if (result) {
        setTradeReason('');
        setTradeRecovery('');
        setAllowTradeCredit(false);
        setReversing(false);
        setSelectedSale(null);
        await query.refetch();
    } }
    function printSale(sale: Sale) { setPrintingSale(sale); window.setTimeout(() => window.print(), 50); }
    if (query.isPending || partiesQuery.isPending)
        return <Notice>Loading checkout and sales…</Notice>;
    if (query.error || partiesQuery.error)
        return <Notice error>{friendly(query.error ?? partiesQuery.error)}</Notice>;
    if (!data)
        return null;
    const term = search.trim().toLowerCase();
    const matchesSearch = (...values: (string | null | undefined)[]) => !term || values.some(value => value?.toLowerCase().includes(term));
    const filteredUnits = ['all','phone'].includes(category) ? data.units.filter(unit => matchesSearch(unit.product_name, unit.sku, ...unit.identifiers.map(identifier => identifier.value))) : [];
    const visibleProducts = data.products.filter(p => p.type !== 'phone' && (category === 'all' || p.type === category) && matchesSearch(p.name, p.sku, p.barcode, p.brand, p.model));
    const advanceApplied = Object.values(advanceAmounts).reduce((sum,value)=>sum+(Number(value)||0),0);
    const settlementApplied = advanceApplied;
    const paymentEntryMethod = data.methods.find(method => method.id === paymentRow?.method_id) ?? cashMethod ?? data.methods[0];
    const paymentEntryValue = paymentRow ? (paymentEntryMethod?.affects_cash_drawer ? (paymentRow.tender.trim() || paymentRow.amount) : paymentRow.amount) : '';
    const paymentReceivedTotal = paymentRow ? Number(paymentEntryMethod?.affects_cash_drawer ? (paymentRow.tender.trim() === '' ? paymentRow.amount : paymentRow.tender) : paymentRow.amount) || 0 : 0;
    const hasReceivedAmount = !!paymentRow && (paymentRow.amount.trim() !== '' || paymentRow.tender.trim() !== '') || settlementApplied > 0;
    const remainingReturn = hasReceivedAmount ? paymentReceivedTotal + settlementApplied - (Number(quote?.total) || 0) : 0;
    const filteredSales = data.sales.filter(s => !term || [s.number, s.customer, s.mobile, ...s.lines.flatMap(l => [l.product_name, l.sku, ...l.identifiers])].some(v => v?.toLowerCase().includes(term)));
    const cartSection = <section className="sales-cart sales-cart-inline" aria-labelledby="sales-cart-title">
     <div className="card-heading"><h4 id="sales-cart-title">Cart ({cart.length} {cart.length===1?'item':'items'})</h4><button type="button" className="sales-cart-clear" disabled={!cart.length || posting} onClick={clearCart}>Clear</button></div>
     {cart.length === 0 ? <div className="empty sales-empty"><ShoppingCart size={30}/><p>Search or scan a product to start a sale.</p></div> : <div className="sales-cart-lines">{cart.map(line => {
      const p = data.products.find(x => x.id === line.product_id), u = data.units.find(x => x.id === line.phone_unit_id), itemName = u?.product_name ?? p?.name ?? 'Product';
      const itemNumber = line.phone_unit_id ? u?.identifiers.map(i => i.value).join(' / ') : p?.sku;
      return <article className="sales-cart-line" key={line.key}>
       <div className="sales-cart-line-head">
        <div className="sales-cart-item-info"><strong>{itemName}</strong>{itemNumber && <small>{itemNumber}</small>}</div>
        <div className="sales-cart-quantity"><span>Qty</span>{line.phone_unit_id ? <strong>1</strong> : <div className="sales-qty"><button type="button" aria-label={`Decrease ${itemName} quantity`} onClick={() => line.qty === 1 ? setCart(c => c.filter(x => x.key !== line.key)) : updateLine(line.key, { qty: line.qty - 1 })}><Minus size={13}/></button><strong>{line.qty}</strong><button type="button" aria-label={`Increase ${itemName} quantity`} onClick={() => updateLine(line.key, { qty: line.qty + 1 })}><Plus size={13}/></button></div>}</div>
        <button className="icon-button" type="button" aria-label={`Remove ${itemName}`} onClick={() => setCart(c => c.filter(x => x.key !== line.key))}><X size={16}/></button>
       </div>
      </article>;
     })}</div>}
    </section>;
    const salesHeadingIcon = tab === 'pos' || tab === 'parked' ? <ShoppingCart size={22}/> : tab === 'history' ? <ReceiptText size={22}/> : <RotateCcw size={22}/>;
    const salesHeadingLabel = tab === 'pos' ? 'SALE' : tab === 'parked' ? 'Parked carts' : tab === 'history' ? 'Sales History' : 'Returns, refunds & credit';
    const salesTitle = tab === 'pos' ? null : <div className="page-title finance-title"><div><span className="eyebrow">SALES & CHECKOUT</span><h1><PageHeadingIcon>{salesHeadingIcon}</PageHeadingIcon><span>{salesHeadingLabel}</span></h1><p>Scan items, take payments, track returns and print receipts.</p></div></div>;
    const salesTabs = <div className="tabs finance-tabs sales-tabs">{([['pos', 'POS'], ['parked', `Parked (${data.parked.length})`], ['history', 'Sales history'], ['returns', 'Returns & credits']] as const).map(([id, label]) => <button key={id} className={tab === id ? 'selected' : ''} onClick={() => setTab(id)}>{label}</button>)}</div>;
    return <div className={`commerce-board sales-workspace sales-board ${tab === 'pos' ? 'sales-pos-screen' : ''}`}>
  {salesTitle}{salesTabs}
   {error && <Notice error>{error}</Notice>}{message && <SuccessNotice onDismiss={()=>setMessage('')}>{message}</SuccessNotice>}{!online && tab === 'pos' && cart.length > 0 && <Notice>Your unsent sale stays on this screen while offline. Reconnecting will not submit it automatically.</Notice>}
  {tab === 'pos' && <div className="sales-pos-grid">
    <section className="card sales-catalog"><div className="card-heading"><h3><ShoppingCart size={18}/>Product search</h3><div className="sales-catalog-head-actions"><span className="badge">Scan SKU, barcode, model or IMEI</span>{owner && <button type="button" className="sales-price-mode" onClick={() => setPriceMode(p => p === 'retail' ? 'wholesale' : 'retail')}>{priceMode === 'retail' ? 'Retail price' : 'Wholesale price'} · change</button>}</div></div><div className="search-input sales-search"><Search size={17}/><input autoFocus aria-label="Search product, model, barcode or IMEI" placeholder="Scan barcode or search product…" value={search} onChange={e => setSearch(e.target.value)}/></div>
    <div className="sales-category-tabs">{[['all','All'],['phone','Phones'],['accessory','Accessories'],['repair_part','Repair parts'],['service','Services']].map(([id,label])=><button type="button" key={id} className={category===id?'selected':''} onClick={()=>setCategory(id)}>{label}</button>)}</div>
    <div className="sales-product-grid">
     {visibleProducts.map(product => {
      const price = priceMode === 'wholesale' ? (product.wholesale_price ?? product.retail_price) : product.retail_price;
      const unavailable = !online || (product.stock < 1 && product.type !== 'service');
      return <button type="button" className="sales-product-card" key={product.id} disabled={unavailable} aria-label={`Add ${product.name} to cart for ${money(price)}`} onClick={() => addProduct(product)}>
       <span className="sales-product-image" aria-hidden="true" />
       <span className="sales-product-name">{product.name}</span>
       <span className="sales-product-card-footer"><span className="sales-product-qty">Qty {Math.max(0, product.stock)}</span><span className="sales-product-price">{money(price)}</span></span>
      </button>;
     })}
     {filteredUnits.map(unit => {
      const imei = unit.identifiers.find(identifier => identifier.kind === 'imei')?.value;
      return <button type="button" className="sales-product-card" key={unit.id} disabled={!online} aria-label={`Add ${unit.product_name}, IMEI ${imei ?? 'not recorded'}, to cart for ${money(unit.asking_price)}`} onClick={() => addUnit(unit)}>
       <span className="sales-product-image" aria-hidden="true" />
       <span className="sales-product-name">{unit.product_name}</span>
       {imei && <span className="sales-product-meta">IMEI · {imei.slice(-4).padStart(imei.length, '•')}</span>}
       <span className="sales-product-card-footer"><span className="sales-product-qty">Qty 1</span><span className="sales-product-price">{money(unit.asking_price)}</span></span>
      </button>;
     })}
     {!visibleProducts.length && !filteredUnits.length && <p className="empty sales-product-empty">No sellable stock matches this search.</p>}
    </div>
   </section>
   <section className="card sales-checkout-form"><h3>Sale summary</h3><div className="sales-checkout-scroll">
     <div className="sales-summary-top">
      <div className="sales-customer-field"><Label htmlFor="sale-customer">Sale to</Label><div className="sales-party-picker"><div className="sales-party-search"><input id="sale-customer" type="text" role="combobox" aria-autocomplete="list" aria-expanded={partySearchOpen} aria-controls="sale-party-options" aria-activedescendant={partySearchOpen ? 'sale-party-option-' + partyOptionIndex : undefined} autoComplete="off" placeholder="Search shopkeeper or supplier" value={partySearchOpen ? partySearch : selectedPartyLabel} onFocus={event => { setPartySearch(''); setPartySearchOpen(false); setPartyOptionIndex(0); event.currentTarget.select(); }} onBlur={() => window.setTimeout(() => setPartySearchOpen(false), 120)} onChange={e => { setPartySearch(e.target.value); setPartySearchOpen(true); setPartyOptionIndex(0); }} onKeyDown={event => { if (event.key === 'ArrowDown') { event.preventDefault(); setPartySearchOpen(true); setPartyOptionIndex(i => Math.min(i + 1, keyboardSaleParties.length)); } else if (event.key === 'ArrowUp') { event.preventDefault(); setPartySearchOpen(true); setPartyOptionIndex(i => Math.max(0, i - 1)); } else if (event.key === 'Enter') { event.preventDefault(); if (!partySearchOpen) { setPartySearchOpen(true); return; } if (partyOptionIndex === 0) chooseSaleParty(''); else if (keyboardSaleParties[partyOptionIndex - 1]) chooseSaleParty(keyboardSaleParties[partyOptionIndex - 1].id); } else if (event.key === 'Escape') { setPartySearch(''); setPartySearchOpen(false); setPartyOptionIndex(0); } }}/></div>{partySearchOpen && partySearchTerm.length > 0 && <div className="sales-party-options" id="sale-party-options" role="listbox"><button type="button" role="option" id="sale-party-option-0" aria-selected={!partyId} className={'sales-party-option' + (partyOptionIndex === 0 ? ' active' : '') + (!partyId ? ' selected' : '')} onMouseDown={event => event.preventDefault()} onClick={() => chooseSaleParty('')}><span>Walk-in customer</span></button>{shopkeeperOptions.length > 0 && <><div className="sales-party-group-label">Shopkeepers</div>{shopkeeperOptions.map((p, index) => <button type="button" role="option" key={'shopkeeper-' + p.id} id={'sale-party-option-' + (index + 1)} aria-selected={partyId === p.id} className={'sales-party-option' + (partyOptionIndex === index + 1 ? ' active' : '') + (partyId === p.id ? ' selected' : '')} onMouseDown={event => event.preventDefault()} onClick={() => chooseSaleParty(p.id)}><span>{p.name}</span>{p.mobile && <small>{p.mobile}</small>}</button>)}</>}{supplierOptions.length > 0 && <><div className="sales-party-group-label">Suppliers</div>{supplierOptions.map((p, index) => { const optionIndex = shopkeeperOptions.length + index + 1; return <button type="button" role="option" key={'supplier-' + p.id} id={'sale-party-option-' + optionIndex} aria-selected={partyId === p.id} className={'sales-party-option' + (partyOptionIndex === optionIndex ? ' active' : '') + (partyId === p.id ? ' selected' : '')} onMouseDown={event => event.preventDefault()} onClick={() => chooseSaleParty(p.id)}><span>{p.name}</span>{p.mobile && <small>{p.mobile}</small>}</button>; })}</>}{keyboardSaleParties.length === 0 && <div className="sales-party-no-results">No matching Shopkeepers or Suppliers.</div>}</div>}</div></div>
      <div className="sales-mode-field"><span>Payment type</span><div className="sales-mode-options" role="group" aria-label="Payment type"><button type="button" className={paymentMode === 'cash' ? 'selected' : ''} aria-pressed={paymentMode === 'cash'} disabled={!cashMethod || posting} onClick={() => selectPaymentType('cash')}>Cash</button><button type="button" className={paymentMode === 'bank' ? 'selected' : ''} aria-pressed={paymentMode === 'bank'} disabled={!bankMethod || posting} title={!bankMethod ? 'Add an active Bank Transfer payment method in Settings' : undefined} onClick={() => selectPaymentType('bank')}>Bank</button><button type="button" className={paymentMode === 'credit' ? 'selected' : ''} aria-pressed={paymentMode === 'credit'} disabled={!saleParty || posting} title={!saleParty ? 'Select a Shopkeeper or Supplier to use credit' : undefined} onClick={() => selectPaymentType('credit')}>Credit</button></div></div>
     </div>
     {cartSection}
     {!data.settings.tax_enabled&&<div className="sales-tax-state"><span>Tax</span><span className="disabled-tax-switch"/><small>Disabled</small><strong>{money('0')}</strong></div>}{data.settings.tax_enabled && <label className="sales-checkbox"><input type="checkbox" checked={applyTax} onChange={e => setApplyTax(e.target.checked)}/> Apply {data.settings.tax_name} ({data.settings.tax_rate}%)</label>}
     {customer && !saleParty && customer.advances.length > 0 && <details className="sales-fold"><summary>Apply customer advance</summary>{customer.advances.map(a => <div className="sales-advance-row" key={a.source_id}><span>Available {money(a.available)}</span><input aria-label="Advance amount to apply" inputMode="decimal" placeholder="0" value={advanceAmounts[a.source_id] ?? ''} onChange={e => setAdvanceAmounts(x => ({ ...x, [a.source_id]: e.target.value }))}/></div>)}</details>}
     <div className="sales-summary">
      <div className="sales-summary-input-row sales-discount-row"><label htmlFor="invoice-discount">Discount</label><div className="sales-discount-control"><input id="invoice-discount" type="number" min="0" max={discountMode === 'percent' ? '100' : undefined} step="0.01" inputMode="decimal" aria-invalid={discountMode === 'percent' ? !discountPercentValid : !fixedDiscountValid} value={discountMode === 'amount' ? invoiceDiscount : discountPercent} onChange={e => { const value=e.target.value; if (discountMode === 'amount') { setInvoiceDiscount(value); setDiscountPercent(''); } else { setDiscountPercent(value); setInvoiceDiscount(''); } }}/><div className="sales-discount-units" role="group" aria-label="Discount unit"><button type="button" className={discountMode === 'amount' ? 'selected' : ''} aria-pressed={discountMode === 'amount'} onClick={() => { if (discountMode !== 'amount') { setInvoiceDiscount(discountPercent); setDiscountPercent(''); setDiscountMode('amount'); } }}>Rs</button><button type="button" className={discountMode === 'percent' ? 'selected' : ''} aria-pressed={discountMode === 'percent'} onClick={() => { if (discountMode !== 'percent') { setDiscountPercent(invoiceDiscount); setInvoiceDiscount(''); setDiscountMode('percent'); } }}>%</button></div></div></div>
      {applyTax && quote && <div><span>{quote.tax_name}</span><strong>{previewMoney(quote.tax_amount)}</strong></div>}
      <div className="sales-total"><span>Total payable</span><strong>{quote ? previewMoney(quote.total) : '—'}</strong></div>
      {paymentMode !== 'credit' ? <>
       <div className="sales-summary-input-row"><label htmlFor="sales-payment-received">{paymentEntryMethod?.affects_cash_drawer ? 'Cash received' : 'Payment received'}</label><input id="sales-payment-received" type="number" min="0" step="0.01" inputMode="decimal" value={paymentEntryValue} disabled={!quote || quotePending || posting} onChange={e => changePaymentReceived(e.target.value)}/></div>
      </> : null}
       {settlementApplied>0&&<div><span>Advance applied</span><strong>{previewMoney(settlementApplied.toFixed(2))}</strong></div>}
      {paymentMode !== 'credit' ? <div className={`sales-return-preview ${remainingReturn < 0 ? 'sales-return-negative' : 'sales-balance-paid'}`} aria-live="polite"><span>Remaining return</span><strong>{previewMoney(remainingReturn.toFixed(2))}</strong></div> : <div className="sales-credit-preview" aria-live="polite"><span>Due to selected account</span><strong>{quote ? previewMoney(Math.max(0, Number(quote.total) - settlementApplied).toFixed(2)) : '—'}</strong></div>}
     </div>
     {quoteError && <Notice error>{quoteError}</Notice>}{owner && quote?.lines.some(l => l.unit_cost && Number(l.net) - (quote.tax_inclusive ? Number(l.tax_amount) : 0) < Number(l.unit_cost) * l.qty) && <Notice error>One or more items are priced below recorded cost. Confirm the price before posting.</Notice>}
    </div><div className="sales-actions"><Button type="button" variant="outline" disabled={!cart.length || posting || !online || quotePending} onClick={() => void parkCart()}>Park sale</Button><Button disabled={!cart.length || !quote || posting || !online || !!quoteError || quotePending} onClick={() => void completeSale()}><Check size={17}/>{posting ? 'Posting…' : quotePending ? 'Updating total…' : 'Complete sale'}</Button></div>
   </section>
  </div>}
  {tab === 'parked' && <section className="card"><div className="card-heading"><h3>Parked carts</h3><span className="badge">Stock is not reserved</span></div><div className="table-wrap"><table><thead><tr><th>Customer / label</th><th>Items</th><th>Saved</th><th>Actions</th></tr></thead><tbody>{data.parked.map(d => <tr key={d.id}><td>{d.label || 'Walk-in customer'}</td><td>{d.payload.lines?.length ?? 0}</td><td>{new Date(d.updated_at).toLocaleString('en-PK', { timeZone: 'Asia/Karachi' })}</td><td><div className="row-actions"><Button variant="outline" onClick={() => resumeParked(d)}>Resume</Button><Button variant="danger" onClick={() => void removeParked(d.id)}>Remove</Button></div></td></tr>)}</tbody></table>{!data.parked.length && <p className="empty">No parked carts.</p>}</div></section>}
  {tab === 'history' && <section className="card"><div className="card-heading"><h3>Sales history</h3><div className="search-input sales-history-search"><Search size={16}/><input aria-label="Search sales" placeholder="Search customer, invoice or item" value={search} onChange={e => setSearch(e.target.value)}/></div></div><div className="table-wrap"><table className="sales-history-table"><thead><tr><th>Invoice</th><th>Date</th><th>Customer</th><th>Items</th><th>Total</th><th>Paid</th><th>Due</th><th /></tr></thead><tbody>{filteredSales.map(s => <tr key={s.id}><td><button className="text-button" onClick={() => setSelectedSale(s)}>{s.number}</button></td><td>{s.business_date}</td><td>{s.customer ?? 'Walk-in'}<small>{s.mobile}</small></td><td>{s.lines.length}</td><td>{money(s.total)}</td><td>{money(s.paid)}</td><td>{money(s.due)}</td><td><div className="row-actions sales-history-actions"><Button type="button" variant="outline" disabled={!online} onClick={() => beginReturn(s)}><RotateCcw size={13}/> Return</Button><Button type="button" variant="outline" onClick={() => setSelectedSale(s)}>Details</Button><Button type="button" className="sales-history-print-btn" variant="outline" aria-label="Print invoice" title="Print invoice" onClick={() => printSale(s)}><Printer size={14}/></Button></div></td></tr>)}</tbody></table>{!filteredSales.length && <p className="empty">{data.sales.length ? 'No sales match this search.' : 'No sales recorded yet.'}</p>}</div></section>}
  {tab === 'returns' && <section className="card"><div className="card-heading"><h3>Returns & available credit</h3><select aria-label="Refund method" value={refundMethod} onChange={e => setRefundMethod(e.target.value)}>{data.methods.map(m => <option key={m.id} value={m.id}>{m.name}</option>)}</select></div><div className="table-wrap"><table><thead><tr><th>Return</th><th>Invoice</th><th>Date</th><th>Value</th><th>Applied to due</th><th>Released</th><th>Available</th><th>Refund</th></tr></thead><tbody>{data.returns.map(r => <tr key={r.id}><td>{r.number}<small>{r.reason}</small></td><td>{data.sales.find(s => s.id === r.sale_id)?.number ?? '—'}</td><td>{new Date(r.created_at).toLocaleDateString('en-PK')}</td><td>{money(r.total)}</td><td>{money(r.applied)}</td><td>{money(r.released)}</td><td>{money(r.available)}</td><td>{r.source_id && Number(r.available) > 0 ? <div className="sales-refund-control"><input aria-label="Refund amount" inputMode="decimal" placeholder={r.available} value={refundAmount} onChange={e => setRefundAmount(e.target.value)}/><Button type="button" variant="outline" disabled={!online || posting} onClick={() => void refundCredit(r.source_id!, r.available)}>Refund</Button></div> : <span className="badge active">Settled</span>}</td></tr>)}</tbody></table>{!data.returns.length && <p className="empty">No returns recorded.</p>}</div></section>}
  {selectedSale && <div className="sales-modal-backdrop" onClick={() => { setSelectedSale(null); setReturning(false); setReversing(false); }}><section className="card sales-detail-modal" role="dialog" aria-modal="true" aria-label={`Invoice ${selectedSale.number}`} onClick={e => e.stopPropagation()}><div className="card-heading"><div><span className="eyebrow">SALES INVOICE</span><h2>{selectedSale.number}</h2></div><Button type="button" variant="outline" onClick={() => { setSelectedSale(null); setReturning(false); setReversing(false); }}><X size={16}/> Close</Button></div><div className="sales-invoice-meta"><span>Customer<strong>{selectedSale.customer ?? 'Walk-in customer'}</strong></span><span>Sold by<strong>{selectedSale.created_by}</strong></span><span>Date<strong>{selectedSale.business_date}</strong></span></div><div className="table-wrap"><table><thead><tr><th>Item / IMEI</th><th>Qty</th><th>Price</th><th>Discount</th><th>Total</th></tr></thead><tbody>{selectedSale.lines.map(l => <tr key={l.id}><td>{l.product_name}<small>{l.sku}{l.identifiers.length ? ' · ' + l.identifiers.join(' / ') : ''}</small></td><td>{l.qty}</td><td>{money(l.unit_price)}</td><td>{money(l.discount)}</td><td>{money(l.line_total)}</td></tr>)}</tbody></table></div><div className="sales-summary"><div><span>Total</span><strong>{money(selectedSale.total)}</strong></div><div><span>Paid</span><strong>{money(selectedSale.paid)}</strong></div><div><span>Balance due</span><strong>{money(selectedSale.due)}</strong></div></div>{(selectedSale.payments?.length ?? 0) > 0 && <div className="sales-payment-history"><h4>Payment history</h4>{selectedSale.payments?.map(p => <div key={p.number}><span>{p.number} · {p.method} {p.reference && `· ${p.reference}`}</span><strong>{money(p.amount)}{p.change && Number(p.change) > 0 ? ` · Change ${money(p.change)}` : ''}</strong></div>)}</div>}
    <div className="sales-actions"><select aria-label="Receipt size" value={paper} onChange={e => setPaper(e.target.value as '80mm' | 'A4')}><option value="80mm">80 mm receipt</option><option value="A4">A4 invoice</option></select><Button variant="outline" onClick={() => printSale(selectedSale)}><Printer size={16}/> Print</Button><Button variant="outline" disabled={!online} onClick={() => beginReturn(selectedSale)}><RotateCcw size={16}/> Start return</Button>{owner && selectedSale.trade_in_purchase_id && !selectedSale.trade_in?.reversed && <Button variant="danger" onClick={() => { setTradeReason(''); setTradeRecovery(''); setAllowTradeCredit(false); setReversing(true); }}><RotateCcw size={16}/> Reverse trade-in</Button>}{selectedSale.trade_in?.reversed && <span className="badge inactive">Trade-in reversed</span>}</div>
    {returning && <div className="sales-trade-reversal"><h4>Customer return</h4><p>Quantity cannot exceed the unreturned units on the original invoice. The system applies credit to any open balance first.</p><Label htmlFor="return-reason">Return reason</Label><input id="return-reason" value={returnReason} onChange={e => setReturnReason(e.target.value)}/>{selectedSale.lines.map(l => <div className="sales-return-line" key={l.id}><div><strong>{l.product_name}</strong><small>Sold {l.qty} · Previously returned {l.returned_qty ?? 0} · Remaining {(l.qty - (l.returned_qty ?? 0))}</small></div><input type="number" min="0" max={l.qty - (l.returned_qty ?? 0)} aria-label={`Return quantity for ${l.product_name}`} value={returnQty[l.id] ?? ''} onChange={e => setReturnQty(x => ({ ...x, [l.id]: e.target.value }))}/><select aria-label={`Return disposition for ${l.product_name}`} value={returnDisposition[l.id] ?? 'sellable'} onChange={e => setReturnDisposition(x => ({ ...x, [l.id]: e.target.value }))}><option value="sellable">Return to sellable stock</option><option value="quarantined">Quarantine for inspection</option><option value="damaged">Record as damaged</option></select></div>)}<Button disabled={!online || posting || !returnReason.trim()} onClick={() => void submitReturn()}><RotateCcw size={15}/> Process return</Button></div>}
    {reversing && selectedSale.trade_in_purchase_id && owner && <div className="sales-trade-reversal"><h4>Owner trade-in reversal</h4><p>Recover the agreed purchase value using available return credit and customer advances first, then new payment. Any remaining balance stays open only when you approve credit.</p><Label htmlFor="trade-reason">Reason</Label><input id="trade-reason" value={tradeReason} onChange={e => setTradeReason(e.target.value)}/><div className="sales-two"><div><Label htmlFor="trade-recovery">New payment amount</Label><input id="trade-recovery" inputMode="decimal" value={tradeRecovery} onChange={e => setTradeRecovery(e.target.value)}/></div><div><Label htmlFor="trade-method">Payment method</Label><select id="trade-method" value={tradeRecoveryMethod} onChange={e => setTradeRecoveryMethod(e.target.value)}>{data.methods.map(m => <option key={m.id} value={m.id}>{m.name}</option>)}</select></div></div><label className="sales-checkbox"><input type="checkbox" checked={allowTradeCredit} onChange={e => setAllowTradeCredit(e.target.checked)}/> Approve remaining recovery as customer credit</label><Button variant="danger" disabled={!online || posting || !tradeReason.trim()} onClick={() => void reverseTradein(selectedSale)}>Confirm reversal and recovery</Button></div>}
   </section></div>}
  {printingSale && <div className="sales-print-root" aria-hidden="true"><SalesReceipt sale={printingSale} shop={data.settings} paper={paper}/></div>}
 </div>;
}
