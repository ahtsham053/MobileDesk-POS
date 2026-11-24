import { money } from '../lib/money';
import './sales-receipt.css';

type ReceiptLine = {
  id: string;
  product_name: string;
  sku?: string;
  qty: number;
  unit_price: string;
  line_total: string;
  identifiers?: string[];
};

type ReceiptPayment = {
  number?: string;
  method: string;
  amount: string;
  tendered?: string | null;
  change?: string;
  reference?: string;
};

export type SalesReceiptData = {
  number: string;
  business_date: string;
  created_at?: string | null;
  created_by?: string | null;
  customer: string | null;
  mobile?: string | null;
  subtotal: string;
  discount: string;
  tax_amount: string;
  round_off: string;
  total: string;
  paid: string;
  due: string;
  lines: ReceiptLine[];
  payments?: ReceiptPayment[];
  advances?: { amount: string }[];
  settlement?: string;
  trade_in_purchase_id?: string | null;
};

export type SalesReceiptShop = {
  shop_name: string;
  address: string;
  phone: string;
  receipt_footer: string;
  return_policy?: string;
  tax_name?: string;
};

export function SalesReceipt({ sale, shop, paper }: {
  sale: SalesReceiptData;
  shop?: SalesReceiptShop;
  paper: '80mm' | 'A4';
}) {
  const payments = sale.payments ?? [];
  const change = payments.reduce((total, payment) => total + Number(payment.change ?? 0), 0);
  const received = payments.reduce((total, payment) => total + Number(payment.tendered ?? payment.amount), 0);
  const advance = (sale.advances ?? []).reduce((total, item) => total + Number(item.amount), 0);
  const hasReceivedExtra = received > Number(sale.paid);
  const saleDate = sale.created_at
    ? new Date(sale.created_at).toLocaleString('en-PK', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' })
    : sale.business_date;

  return <article className={`mobiledesk-sale-receipt unified-print-receipt ${paper === '80mm' ? 'receipt-paper-80 paper-80' : 'receipt-paper-a4 paper-a4'}`}>
    <header className="sale-receipt-shop" style={{ textAlign: 'center', width: '100%' }}>
      <h1>{shop?.shop_name || 'MobileDesk'}</h1>
      {shop?.address?.trim() ? <p>{shop.address}</p> : <p className="sale-receipt-placeholder-line">Shop address not set</p>}
      {shop?.phone?.trim() ? <p>{shop.phone}</p> : <p className="sale-receipt-placeholder-line">Shop phone number not set</p>}
      <h2>{paper === '80mm' ? 'Sales Receipt' : 'Sales Invoice'}</h2>
    </header>

    <div className="sale-receipt-rule" />
    <section className="sale-receipt-meta">
      <div><span>Date</span><strong>{saleDate}</strong></div>
      <div><span>Invoice #</span><strong>{sale.number}</strong></div>
      <div><span>Staff</span><strong>{sale.created_by || '—'}</strong></div>
      <div><span>Customer</span><strong>{sale.customer || 'Walk-in customer'}</strong></div>
      {sale.mobile && <div><span>Mobile</span><strong>{sale.mobile}</strong></div>}
    </section>

    <div className="sale-receipt-rule" />
    <table className="sale-receipt-items">
      <thead><tr><th>QTY</th><th>ITEM</th><th>PRICE</th><th>AMT</th></tr></thead>
      <tbody>{sale.lines.map(line => <tr key={line.id}>
        <td>{line.qty}</td>
        <td><strong>{line.product_name}</strong>{(line.sku || line.identifiers?.length) && <small>{[line.sku, ...(line.identifiers ?? [])].filter(Boolean).join(' · ')}</small>}</td>
        <td>{money(line.unit_price)}</td>
        <td>{money(line.line_total)}</td>
      </tr>)}</tbody>
    </table>

    <div className="sale-receipt-rule" />
    <section className="sale-receipt-totals">
      <div><span>Subtotal</span><strong>{money(sale.subtotal)}</strong></div>
      <div><span>Discount</span><strong>{Number(sale.discount) > 0 ? `− ${money(sale.discount)}` : money('0')}</strong></div>
      {Number(sale.tax_amount) > 0 && <div><span>{shop?.tax_name || 'Tax'}</span><strong>{money(sale.tax_amount)}</strong></div>}
      {Number(sale.round_off) !== 0 && <div><span>Round-off</span><strong>{money(sale.round_off)}</strong></div>}
      {advance > 0 && <div><span>Advance applied</span><strong>{money(advance.toFixed(2))}</strong></div>}
      {sale.trade_in_purchase_id && Number(sale.settlement ?? 0) > 0 && <div><span>Trade-in applied</span><strong>{money(sale.settlement!)}</strong></div>}
      <div className="sale-receipt-grand-total"><span>Total payable</span><strong>{money(sale.total)}</strong></div>
    </section>

    <div className="sale-receipt-rule" />
    <section className="sale-receipt-payments">
      {payments.map((payment, index) => <div key={payment.number ?? `${payment.method}-${index}`}>
        <span>Payment · {payment.method}{payment.reference ? ` · ${payment.reference}` : ''}</span><strong>{money(payment.amount)}</strong>
      </div>)}
      <div><span>Amount paid</span><strong>{money(sale.paid)}</strong></div>
      {hasReceivedExtra && <div><span>Amount received</span><strong>{money(received.toFixed(2))}</strong></div>}
      {change > 0 && <div><span>Change</span><strong>{money(change.toFixed(2))}</strong></div>}
      {Number(sale.due) > 0 && <div className="sale-receipt-due"><span>Balance due</span><strong>{money(sale.due)}</strong></div>}
    </section>

    {shop?.return_policy && <p className="sale-receipt-policy">{shop.return_policy}</p>}
    <footer style={{ textAlign: 'center', width: '100%' }}>{shop?.receipt_footer || 'Thank you for your order!'}</footer>
  </article>;
}
