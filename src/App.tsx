import { Component, useEffect, useLayoutEffect, useRef, useState, lazy, Suspense, type ErrorInfo, type ReactNode } from 'react';
import { NavLink, Navigate, Route, Routes, useLocation } from 'react-router-dom';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useForm } from 'react-hook-form';
import { zodResolver } from '@hookform/resolvers/zod';
import { z } from 'zod';
import { Store, LayoutDashboard, ShoppingCart, Package, Smartphone, Truck, Wrench, BookOpen, ChartNoAxesCombined, Settings as SettingsIcon, Users, ShieldCheck, LogOut, Eye, EyeOff, Menu, LockKeyhole, WifiOff, Tags } from 'lucide-react';
import { client, configured, db, friendly, staffEmail } from './lib/supabase';
import { Button, Label, Notice } from './components/ui';
import { ShopSettings, StaffPage, Audit } from './AdminBoards';
import Dashboard from './Dashboard';
const FinanceWorkspace=lazy(()=>import('./FinanceWorkspace'));
const InventoryWorkspace=lazy(()=>import('./InventoryWorkspace'));
const PurchaseWorkspace=lazy(()=>import('./PurchaseWorkspace'));
const SalesWorkspace=lazy(()=>import('./SalesWorkspace'));
const RepairWorkspace=lazy(()=>import('./RepairWorkspace'));
const ReportsWorkspace=lazy(()=>import('./ReportsWorkspace'));
const CatalogSetup=lazy(()=>import('./CatalogSetup'));
const PrintCenter=lazy(()=>import('./PrintCenter'));
type Staff = { id: string; username: string; full_name: string; role_id: string; is_active: boolean };
type Context = { staff: Staff; permissions: string[]; inactivity_minutes: number };
class WorkspaceErrorBoundary extends Component<{children:ReactNode},{error:Error|null}> {
  state={error:null as Error|null};
  static getDerivedStateFromError(error:unknown){return{error:error instanceof Error?error:new Error(String(error))};}
  componentDidCatch(error:Error,info:ErrorInfo){console.error('MobileDesk page failed to render',error,info);}
  render(){if(!this.state.error)return this.props.children;return <section className="card page-error-boundary"><h1>This page could not load</h1><p>Reload the page and try again.</p>{import.meta.env.DEV&&<pre>{this.state.error.message}</pre>}<Button type="button" onClick={()=>window.location.reload()}>Reload page</Button></section>;}
}
function Brand() { return <div className="brand"><svg className="brand-mark" viewBox="0 0 32 32" aria-hidden="true"><path fill="currentColor" d="M7 3h18l5 8c0 3-2 5-5 5-2 0-3-1-4-2-1 1-3 2-5 2s-4-1-5-2c-1 1-2 2-4 2-3 0-5-2-5-5L7 3Z"/><path fill="currentColor" d="M6 17h20v10a3 3 0 0 1-3 3H9a3 3 0 0 1-3-3V17Zm7 3v7h9v-7h-9Z" fillRule="evenodd"/></svg><span>MobileDesk<small>POS v4</small></span></div>; }
const loginSchema = z.object({ username: z.string().trim().min(3, 'Enter your username.'), password: z.string().min(1, 'Enter your password.') });
export function Login() {
  const [visible, setVisible] = useState(false), [error, setError] = useState('');
  const form = useForm<z.infer<typeof loginSchema>>({ resolver: zodResolver(loginSchema) });
  async function submit(values: z.infer<typeof loginSchema>) {
    setError('');
    try {
      const { error } = await client().auth.signInWithPassword({ email: staffEmail(values.username), password: values.password });
      if (error) throw error;
      const { error: denied } = await client().rpc('get_session_context');
      if (denied) { await client().auth.signOut({ scope: 'local' }); throw denied; }
      await client().rpc('record_login');
    } catch (e) { setError(friendly(e)); }
  }
  return <div className="login"><aside className="login-aside"><Brand/><div className="login-store-title"><Store size={65}/><h1>MobileDesk<br/>POS v4</h1><span/><p>Point of Sale<br/>Sales · Repairs · Inventory</p></div></aside><main className="login-main"><div className="login-mobile"><Brand/></div><div className="login-card"><h2>Sign In to MobileDesk POS</h2><p className="muted">Access your store account</p>{!configured&&<Notice>Supabase is not connected yet. Complete the local setup in the README to enable sign-in.</Notice>}<form onSubmit={form.handleSubmit(submit)}><Label htmlFor="username">Username</Label><div className="login-input"><Users size={17}/><input id="username" autoComplete="username" placeholder="Enter your username or email" {...form.register('username')}/></div>{form.formState.errors.username&&<p className="field-error">{form.formState.errors.username.message}</p>}<Label htmlFor="password">Password</Label><div className="password login-input"><LockKeyhole size={17}/><input id="password" type={visible?'text':'password'} autoComplete="current-password" placeholder="Enter your password" {...form.register('password')}/><button type="button" aria-label={visible?'Hide password':'Show password'} onClick={()=>setVisible(!visible)}>{visible?<EyeOff size={17}/>:<Eye size={17}/>}</button></div>{form.formState.errors.password&&<p className="field-error">{form.formState.errors.password.message}</p>}<label className="checkbox"><input type="checkbox" checked={visible} onChange={event=>setVisible(event.target.checked)}/>Show password</label>{error&&<Notice error>{error}</Notice>}<Button className="wide" disabled={form.formState.isSubmitting||!configured||!navigator.onLine}>{form.formState.isSubmitting?'Signing in…':'Sign in'}</Button></form><p className="help">Contact your shop Owner for account access.</p></div></main></div>;
}
export default function App() {
  const [session, setSession] = useState(false), [loading, setLoading] = useState(configured), [online, setOnline] = useState(navigator.onLine);
  const cache = useQueryClient();
  useEffect(() => { if (!db) return; db.auth.getSession().then(({ data }) => { setSession(!!data.session); setLoading(false); }); const { data } = db.auth.onAuthStateChange((_event, s) => { setSession(!!s); if (!s) cache.clear(); }); return () => data.subscription.unsubscribe(); }, [cache]);
  useEffect(() => { const update = () => setOnline(navigator.onLine); window.addEventListener('online', update); window.addEventListener('offline', update); return () => { window.removeEventListener('online', update); window.removeEventListener('offline', update); }; }, []);
  return <>{!online && <div className="offline"><WifiOff size={17}/> You are offline. Posting is disabled until you reconnect.</div>}{loading ? <div className="loading">Opening your workspace…</div> : session ? <Workspace online={online}/> : <Login/>}</>;
}
function Workspace({ online }: { online: boolean }) {
  const location=useLocation();
  const navRef=useRef<HTMLElement|null>(null);
  const cache = useQueryClient(), [menu, setMenu] = useState(false), lastActivity = useRef(Date.now());
  const context = useQuery({ queryKey: ['context'], queryFn: async () => { const { data, error } = await client().rpc('get_session_context'); if (error) throw error; return data as Context; }, refetchInterval: 30000, retry: false });
  async function logout() { await client().auth.signOut({ scope: 'local' }); cache.clear(); }
  useEffect(() => { const activity = () => { lastActivity.current = Date.now(); }; const events = ['pointerdown', 'keydown', 'touchstart']; events.forEach(e => window.addEventListener(e, activity)); const timer = window.setInterval(() => { if (Date.now() - lastActivity.current > (context.data?.inactivity_minutes ?? 60) * 60000) { void client().auth.signOut({ scope: 'local' }); cache.clear(); } }, 15000); return () => { events.forEach(e => window.removeEventListener(e, activity)); clearInterval(timer); }; }, [context.data?.inactivity_minutes, cache]);
  useLayoutEffect(() => {
    const nav = navRef.current;
    if (!nav) return;
    const movePill = () => {
      const selected = nav.querySelector<HTMLElement>('.sidebar-administration.active > summary') ?? nav.querySelector<HTMLElement>('a.active');
      nav.querySelectorAll('.sidebar-pill-target').forEach(item => item.classList.remove('sidebar-pill-target'));
      if (!selected) { nav.style.setProperty('--sidebar-pill-opacity', '0'); return; }
      const navBox = nav.getBoundingClientRect(), itemBox = selected.getBoundingClientRect();
      nav.style.setProperty('--sidebar-pill-top', `${itemBox.top - navBox.top + nav.scrollTop}px`);
      nav.style.setProperty('--sidebar-pill-left', `${itemBox.left - navBox.left}px`);
      nav.style.setProperty('--sidebar-pill-width', `${itemBox.width}px`);
      nav.style.setProperty('--sidebar-pill-height', `${itemBox.height}px`);
      nav.style.setProperty('--sidebar-pill-opacity', '1');
      selected.classList.add('sidebar-pill-target');
    };
    movePill();
    const observer = new ResizeObserver(movePill);
    observer.observe(nav);
    window.addEventListener('resize', movePill);
    return () => { observer.disconnect(); window.removeEventListener('resize', movePill); };
  }, [location.pathname, menu, context.isPending]);
  if (context.isPending) return <div className="loading">Checking access…</div>;
  if (context.error) return <div className="blocked"><ShieldCheck size={40}/><h1>Workspace unavailable</h1><Notice error>{friendly(context.error)}</Notice><Button onClick={() => void context.refetch()}>Try again</Button><Button variant="outline" onClick={() => void logout()}>Sign out</Button></div>;
  const ctx = context.data, can = (key: string) => ctx.permissions.includes(key);
  const links = [{ icon: LayoutDashboard, name: 'Dashboard', path: '/' }, { icon: ShoppingCart, name: 'Sales', path: '/sales' }, { icon: Package, name: 'Products', path: '/products' }, { icon: Smartphone, name: 'Used Mobile Purchase', path: '/used-phone-purchase' }, { icon: Truck, name: 'Purchases', path: '/purchases' }, { icon: Wrench, name: 'Repairs', path: '/repairs' }, { icon: BookOpen, name: 'Ledger', path: '/ledger' }, { icon: ChartNoAxesCombined, name: 'Reports', path: '/reports' }, { icon: Tags, name: 'Catalog Data', path: '/catalog-setup' }];
  return <div className={`app ${menu ? 'menu-open' : ''} ${location.pathname === '/sales' ? 'sales-app' : ''}`}><aside className={`sidebar ${menu ? 'expanded' : ''}`}><Brand/><div className="nav-label">WORKSPACE</div><nav ref={navRef}>{links.filter(({path})=>(path!=='/used-phone-purchase'||can('used_phone.buy'))&&(path!=='/purchases'||can('purchases.read'))&&(path!=='/repairs'||can('repair.intake')||can('repair.work'))&&(path!=='/reports'||can('reports.read')||can('cash.manage'))&&(path!=='/catalog-setup'||can('inventory.manage'))&&(path!=='/print-center'||can('sales.read')||can('purchases.read')||can('repair.intake')||can('repair.work')||can('parties.read'))).map(({ icon: Icon, name, path }) => <NavLink end to={path} key={path} onClick={() => setMenu(false)}><Icon size={19}/>{name}{path !== '/' && <span className="phase-dot"/>}</NavLink>)}<div className="nav-label administration">ADMINISTRATION</div>{(can('settings.read')||can('users.manage')||can('audit.read')||can('sales.read')||can('purchases.read')||can('repair.intake')||can('repair.work')||can('parties.read'))&&<NavLink end to="/settings" onClick={()=>setMenu(false)}><SettingsIcon size={19}/>Settings<span className="phase-dot"/></NavLink>}</nav><div className="sidebar-bottom"><div className="avatar">{ctx.staff.full_name.slice(0, 1)}</div><div><strong>{ctx.staff.full_name}</strong><small><i/>{ctx.staff.role_id}</small></div><button aria-label="Sign out" onClick={() => void logout()}><LogOut size={18}/></button></div></aside><div className="main-wrap"><header className="topbar"><button className="mobile-menu" aria-label="Open navigation" onClick={() => setMenu(!menu)}><Menu/></button><span>Single shop workspace <span className="top-divider">/</span> <strong>MobileDesk</strong></span><div><span className="connection"><i/>{online ? 'Online' : 'Offline'}</span><span className="role-chip"><ShieldCheck size={14}/>{ctx.staff.role_id}</span></div></header><main className="content"><WorkspaceErrorBoundary key={location.pathname}><Routes><Route path="/" element={<Overview ctx={ctx}/>}/><Route path="/settings" element={can('settings.read')||can('users.manage')||can('audit.read')||can('sales.read')||can('purchases.read')||can('repair.intake')||can('repair.work')||can('parties.read') ? <ShopSettings profileAccess={can('settings.read')} writable={can('settings.manage')} online={online} usersAccess={can('users.manage')} auditAccess={can('audit.read')} printAccess={can('sales.read')||can('purchases.read')||can('repair.intake')||can('repair.work')||can('parties.read')} salesAccess={can('sales.read')} purchaseAccess={ctx.staff.role_id==='Owner'&&can('purchases.read')} repairAccess={can('repair.intake')||can('repair.work')} ledgerAccess={can('parties.read')}/> : <Denied/>}/><Route path="/users" element={can('users.manage') ? <StaffPage online={online} auditAccess={can('audit.read')}/> : <Denied/>}/><Route path="/audit" element={can('audit.read') ? <Audit/> : <Denied/>}/><Route path="/print-center" element={can('sales.read')||can('purchases.read')||can('repair.intake')||can('repair.work')||can('parties.read')?<Suspense fallback={<Notice>Loading print center…</Notice>}><PrintCenter salesAccess={can('sales.read')} purchaseAccess={ctx.staff.role_id==='Owner'&&can('purchases.read')} repairAccess={can('repair.intake')||can('repair.work')} ledgerAccess={can('parties.read')}/></Suspense>:<Denied/>}/><Route path="/ledger" element={can('parties.read')?<Suspense fallback={<Notice>Loading accounts…</Notice>}><FinanceWorkspace owner={ctx.staff.role_id==='Owner'} canPayables={can('payables.read')} canLedger={can('ledger.read')} canPost={can('payments.post')} canCash={can('cash.manage')} online={online}/></Suspense>:<Denied/>}/><Route path="/products" element={can('catalog.read')?<Suspense fallback={<Notice>Loading inventory…</Notice>}><InventoryWorkspace online={online} manage={can('inventory.manage')} owner={ctx.staff.role_id==='Owner'}/></Suspense>:<Denied/>}/><Route path="/used-phone-purchase" element={can('used_phone.buy')?<Suspense fallback={<Notice>Loading used-phone purchase…</Notice>}><PurchaseWorkspace online={online} owner={ctx.staff.role_id==='Owner'} usedBuy={can('used_phone.buy')} standaloneUsed/></Suspense>:<Denied/>}/><Route path="/purchases" element={can('purchases.read')?<Suspense fallback={<Notice>Loading purchases…</Notice>}><PurchaseWorkspace online={online} owner={ctx.staff.role_id==='Owner'} usedBuy={false}/></Suspense>:<Denied/>}/><Route path="/sales" element={can('sales.read')?<Suspense fallback={<Notice>Loading checkout…</Notice>}><SalesWorkspace online={online} owner={ctx.staff.role_id==='Owner'}/></Suspense>:<Denied/>}/><Route path="/repairs" element={can('repair.intake')||can('repair.work')?<Suspense fallback={<Notice>Loading repair jobs…</Notice>}><RepairWorkspace online={online} intake={can('repair.intake')} worker={can('repair.work')} approve={can('repair.approve')} parts={can('repair.parts')} close={can('repair.close')} warranty={can('repair.warranty')} owner={ctx.staff.role_id==='Owner'}/></Suspense>:<Denied/>}/><Route path="/reports" element={can('reports.read')||can('cash.manage')?<Suspense fallback={<Notice>Loading reports…</Notice>}><ReportsWorkspace reportAccess={can('reports.read')} cashAccess={can('cash.manage')} online={online}/></Suspense>:<Denied/>}/><Route path="/catalog-setup" element={can('inventory.manage')?<Suspense fallback={<Notice>Loading catalog data…</Notice>}><CatalogSetup online={online}/></Suspense>:<Denied/>}/><Route path="*" element={<Navigate to="/" replace/>}/></Routes></WorkspaceErrorBoundary></main><footer className="workspace-footer">MobileDesk POS <span>Asia/Karachi · PKR</span></footer></div></div>;
}
function Overview({ctx}:{ctx:Context}) {
  const can=(permission:string)=>ctx.permissions.includes(permission);
  if(ctx.staff.role_id==='Owner'&&can('reports.read'))return <Dashboard/>;
  const destination=(can('repair.intake')||can('repair.work'))?'/repairs':can('sales.read')?'/sales':can('parties.read')?'/ledger':can('catalog.read')?'/products':can('purchases.read')?'/purchases':can('used_phone.buy')?'/used-phone-purchase':(can('reports.read')||can('cash.manage'))?'/reports':can('settings.read')?'/settings':can('users.manage')?'/users':can('audit.read')?'/audit':null;
  return destination?<Navigate to={destination} replace/>:<Notice>Your account is active. Contact the Owner to assign workspace access.</Notice>;
}
function Denied() { return <Notice error>Your role does not have permission to open this page.</Notice>; }
