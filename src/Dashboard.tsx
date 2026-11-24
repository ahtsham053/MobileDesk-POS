import { useState } from 'react';
import { NavLink } from 'react-router-dom';
import { useQuery } from '@tanstack/react-query';
import { Banknote, BookOpen, CalendarDays, ChartNoAxesCombined, CreditCard, Package, ShoppingCart, Truck, Users, Wrench } from 'lucide-react';
import { client, friendly } from './lib/supabase';
import { money, paisa } from './lib/money';
import { Button, Notice } from './components/ui';
import PageHeadingIcon from './components/PageHeadingIcon';

type Summary = {net_sales:string;cash_received:string;credit_collections:string;receivables:string;payables:string;gross_profit:string};
type Category = {category:string;sales:string;cost:string;gross_profit:string};
type Reports = {summary:Summary;sales_by_category:Category[]};
function cents(value: unknown): string | null {
  if (typeof value !== 'string' && typeof value !== 'number') return null;
  const match = String(value).trim().match(/^(-?)(\d+)(?:\.(\d+))?$/);
  if (!match) return null;
  const negative = match[1] === '-', fraction = match[3] ?? '';
  let whole = BigInt(match[2]), minor = BigInt((fraction + '00').slice(0, 2));
  if ((fraction[2] ?? '0') >= '5') minor += 1n;
  if (minor === 100n) { whole += 1n; minor = 0n; }
  return `${negative ? '-' : ''}${whole}.${minor.toString().padStart(2, '0')}`;
}
function safeMoney(value: unknown): string {
  const normalized = cents(value);
  if (normalized === null) return '—';
  try { return money(normalized); } catch { return '—'; }
}
const sum = (rows:Category[], key:'sales'|'cost'|'gross_profit') => {
  let value=0n;for(const row of rows){const normalized=cents(row[key]);if(normalized===null)return null;value+=paisa(normalized);}const negative=value<0n,absolute=negative?-value:value;
  return `${negative?'-':''}${absolute/100n}.${(absolute%100n).toString().padStart(2,'0')}`;
};
export default function Dashboard(){
 const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Karachi'}).format(new Date());
 const [from,setFrom]=useState(`${today.slice(0,7)}-01`),[to,setTo]=useState(today);
 const query=useQuery({queryKey:['dashboard',from,to],queryFn:async()=>{const{data,error}=await client().rpc('get_business_reports',{p_from:from,p_to:to,p_staff:null,p_party:null});if(error)throw error;return data as Reports;},refetchInterval:60000});
 const data=query.data,summary=data?.summary,categories=Array.isArray(data?.sales_by_category)?data.sales_by_category:[],invalidReport=!!data&&(!summary||!Array.isArray(data.sales_by_category)),productRows=categories.filter(row=>row.category!=='Repair Services'),repairRows=categories.filter(row=>row.category==='Repair Services');
 const metrics=[{key:'net_sales',label:'Net Sales',icon:ShoppingCart},{key:'cash_received',label:'Cash Received',icon:Banknote},{key:'credit_collections',label:'Credit Collections',icon:CreditCard},{key:'receivables',label:'Receivables',detail:'Customer Dues',icon:Users},{key:'payables',label:'Payables',detail:'Supplier Dues',icon:Truck},{key:'gross_profit',label:'Gross Profit',detail:'Owner Only',icon:ChartNoAxesCombined}] as const;
 return <div className="owner-dashboard"><div className="dashboard-heading"><div className="dashboard-title"><PageHeadingIcon><Users size={22}/></PageHeadingIcon><div><h1>Owner Dashboard</h1><p>Store Overview & Performance</p></div></div><div className="dashboard-date"><label htmlFor="dashboard-from">Date Range</label><div><CalendarDays size={16}/><input aria-label="Date range start" id="dashboard-from" type="date" max={to} value={from} onChange={event=>setFrom(event.target.value)}/><span>–</span><input aria-label="Date range end" type="date" min={from} max={today} value={to} onChange={event=>setTo(event.target.value)}/></div></div></div>
 {query.error&&<Notice error>{friendly(query.error)}</Notice>}{invalidReport&&<Notice error>The report returned incomplete data. Refresh the dashboard to try again.</Notice>}
 <div className="dashboard-metrics">{metrics.map(({key,label,icon:Icon,...rest})=><section className={`card dashboard-metric ${key==='gross_profit'?'profit':''}`} key={key}><Icon size={27}/><div><span>{label}</span>{'detail'in rest&&<small>({rest.detail})</small>}<strong>{query.isPending?'…':safeMoney(summary?.[key])}</strong></div></section>)}</div>
 <div className="dashboard-lower"><section className="card"><h3>Sales Summary</h3><div className="table-wrap"><table><thead><tr><th>Channel</th><th className="amount">Sales (Rs)</th><th className="amount">Cost (Rs)</th><th className="amount">Gross Profit (Rs)</th></tr></thead><tbody>{[{name:'Product Sales',rows:productRows},{name:'Repair Services',rows:repairRows}].map(group=><tr key={group.name}><td>{group.name}</td>{(['sales','cost','gross_profit']as const).map(key=><td className="amount" key={key}>{query.isPending?'…':safeMoney(sum(group.rows,key))}</td>)}</tr>)}<tr className="dashboard-total"><th>Total</th><th className="amount">{safeMoney(summary?.net_sales)}</th><th className="amount">{query.isPending?'…':safeMoney(sum(categories,'cost'))}</th><th className="amount">{safeMoney(summary?.gross_profit)}</th></tr></tbody></table></div></section><section className="card dashboard-quick"><h3>Quick Actions</h3><div>{[{to:'/sales',name:'New Sale',icon:ShoppingCart},{to:'/repairs?tab=intake',name:'Repair Intake',icon:Wrench},{to:'/ledger?tab=payment',name:'Record Payment',icon:CreditCard},{to:'/products?new=product',name:'Add Product',icon:Package}].map(({to,name,icon:Icon})=><Button asChild key={name}><NavLink to={to}><Icon size={19}/>{name}</NavLink></Button>)}</div><NavLink className="dashboard-ledger-link" to="/ledger"><BookOpen size={15}/>View customer and supplier accounts</NavLink></section></div></div>;
}
