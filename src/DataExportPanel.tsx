import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Clock3, Database, Download, ShieldCheck } from 'lucide-react';
import { client, friendly } from './lib/supabase';
import { Button, Notice, SuccessNotice } from './components/ui';

type ExportHistory = { created_at: string; actor: string | null; table_count: number; bytes: number };
type BusinessExport = { format: string; generated_at: string; included_tables: Record<string, number>; records: Record<string, unknown[]>; excluded: string[] };

export default function DataExportPanel({ writable, online }: { writable: boolean; online: boolean }) {
  const [busy, setBusy] = useState(false), [error, setError] = useState(''), [message, setMessage] = useState('');
  const history = useQuery({
    queryKey: ['data-export-history'],
    enabled: writable && online,
    queryFn: async () => {
      const { data, error } = await client().rpc('get_data_export_history');
      if (error) throw error;
      return data as ExportHistory[];
    },
  });

  async function downloadExport() {
    setError(''); setMessage(''); setBusy(true);
    try {
      if (!online) throw new Error('Reconnect to create a business data export.');
      const { data, error } = await client().rpc('export_business_data');
      if (error) throw error;
      const result = data as BusinessExport;
      if (!result || result.format !== 'mobiledesk-business-export-v1' || !result.records) throw new Error('The export response was incomplete. No file was downloaded.');
      const blob = new Blob([JSON.stringify(result, null, 2)], { type: 'application/json;charset=utf-8' });
      const url = URL.createObjectURL(blob), link = document.createElement('a');
      link.href = url; link.download = `MobileDesk-business-export-${new Date().toISOString().slice(0, 10)}.json`;
      document.body.appendChild(link); link.click(); link.remove(); window.setTimeout(() => URL.revokeObjectURL(url), 1000);
      const count = Object.values(result.included_tables).reduce((sum, value) => sum + value, 0);
      const tableCount = Object.keys(result.included_tables).length;
      setMessage(`Business data export downloaded: ${count.toLocaleString()} ${count === 1 ? 'record' : 'records'} across ${tableCount} ${tableCount === 1 ? 'table' : 'tables'}.`);
      await history.refetch();
    } catch (e) { setError(friendly(e)); }
    finally { setBusy(false); }
  }

  return <section className="card export-panel">
    <div className="card-heading"><h3><Database size={18}/>Backup & data export</h3><span className="badge inactive">Business export</span></div>
    <p className="muted">Download shop records as a JSON file (maximum 8 MiB). This is not a full database backup and cannot restore the project by itself.</p>
    <div className="export-privacy"><ShieldCheck size={18}/><span>The file can contain seller CNIC details, private repair costs and business records. Store it securely. Photo files and login credentials are not included.</span></div>
    {error && <Notice error>{error}</Notice>}{message && <SuccessNotice onDismiss={()=>setMessage('')}>{message}</SuccessNotice>}
    {writable ? <Button type="button" disabled={!online || busy} onClick={() => void downloadExport()}><Download size={16}/>{busy ? 'Preparing export…' : 'Download business data'}</Button> : <Notice>Only the Owner can create or view export history.</Notice>}
    {writable && <div className="export-history"><div className="card-heading"><h3><Clock3 size={17}/>Recent exports</h3></div>
      {!online ? <p className="empty">Reconnect to load export history.</p> : history.isPending ? <p className="muted">Loading export history…</p> : history.error ? <Notice error>{friendly(history.error)}</Notice> : history.data?.length ? <div className="table-wrap"><table><thead><tr><th>Created · Karachi</th><th>By</th><th>Tables</th><th>File size</th></tr></thead><tbody>{history.data.map((item, index) => <tr key={`${item.created_at}-${index}`}><td>{new Date(item.created_at).toLocaleString('en-PK', { timeZone: 'Asia/Karachi' })}</td><td>{item.actor ?? 'Owner'}</td><td>{item.table_count}</td><td>{(item.bytes / 1024).toFixed(1)} KB</td></tr>)}</tbody></table></div> : <p className="empty">No business exports have been created yet.</p>}
    </div>}
    <p className="hint">Full database backup and restore are not configured for this project. Supabase Free does not include automatic backups, and its documented CLI dump uses Docker. This page cannot restore a project. <a href="https://supabase.com/docs/guides/platform/backups" target="_blank" rel="noreferrer">Supabase backup options</a></p>
  </section>;
}
