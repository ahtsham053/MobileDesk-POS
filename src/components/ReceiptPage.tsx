import type { SalesReceiptShop } from './SalesReceipt';
import './sales-receipt.css';

export type ReceiptField = { label: string; value: string };
export type ReceiptItem = { id: string; name: string; detail?: string; qty: string | number; unitPrice?: string; amount?: string };
export type ReceiptAmount = { label: string; value: string; emphasis?: boolean };

export function ReceiptPage({ shop, title, reference, date, paper = '80mm', fields = [], items = [], totals = [], payments = [], notes = [], signatures = [], footerText }: {
  shop?: SalesReceiptShop;
  title: string;
  reference?: ReceiptField;
  date?: ReceiptField;
  paper?: '80mm' | 'A4';
  fields?: ReceiptField[];
  items?: ReceiptItem[];
  totals?: ReceiptAmount[];
  payments?: ReceiptField[];
  notes?: string[];
  signatures?: string[];
  footerText?: string;
}) {
  const metadata = [date, reference, ...fields].filter((field): field is ReceiptField => Boolean(field?.value));
  return <article className={`mobiledesk-sale-receipt unified-print-receipt print-document ${paper === '80mm' ? 'receipt-paper-80 paper-80' : 'receipt-paper-a4 paper-a4'}`}>
    <header className="sale-receipt-shop" style={{ textAlign: 'center', width: '100%' }}>
      <h1>{shop?.shop_name || 'MobileDesk'}</h1>
      {shop?.address?.trim() ? <p>{shop.address}</p> : <p className="sale-receipt-placeholder-line">Shop address not set</p>}
      {shop?.phone?.trim() ? <p>{shop.phone}</p> : <p className="sale-receipt-placeholder-line">Shop phone number not set</p>}
      <h2>{title}</h2>
    </header>
    <div className="sale-receipt-rule" />
    {metadata.length > 0 && <section className="sale-receipt-meta">{metadata.map((field, index) => <div key={`${field.label}-${index}`}><span>{field.label}</span><strong>{field.value}</strong></div>)}</section>}
    {metadata.length > 0 && <div className="sale-receipt-rule" />}
    {items.length > 0 && <>
      <table className="sale-receipt-items"><thead><tr><th>QTY</th><th>ITEM</th><th>PRICE</th><th>AMT</th></tr></thead>
        <tbody>{items.map(item => <tr key={item.id}><td>{item.qty}</td><td><strong>{item.name}</strong>{item.detail && <small>{item.detail}</small>}</td><td>{item.unitPrice ?? '—'}</td><td>{item.amount ?? '—'}</td></tr>)}</tbody>
      </table>
      <div className="sale-receipt-rule" />
    </>}
    {totals.length > 0 && <section className="sale-receipt-totals">{totals.map((total, index) => <div className={total.emphasis ? 'sale-receipt-grand-total' : undefined} key={`${total.label}-${index}`}><span>{total.label}</span><strong>{total.value}</strong></div>)}</section>}
    {payments.length > 0 && <><div className="sale-receipt-rule"/><section className="sale-receipt-payments">{payments.map((payment, index) => <div key={`${payment.label}-${index}`}><span>{payment.label}</span><strong>{payment.value}</strong></div>)}</section></>}
    {notes.map((note, index) => <p className="sale-receipt-policy" key={index}>{note}</p>)}
    {signatures.map((signature, index) => <p className="receipt-signature" key={index}>{signature}: __________________________</p>)}
    <footer style={{ textAlign: 'center', width: '100%' }}>{footerText || shop?.receipt_footer || 'Thank you for your business!'}</footer>
  </article>;
}
