import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';

const { rpc } = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('./lib/supabase', () => ({ client: () => ({ rpc }), friendly: (error: unknown) => error instanceof Error ? error.message : String(error) }));
import DataExportPanel from './DataExportPanel';

const previousCreateObjectURL = URL.createObjectURL;
const previousRevokeObjectURL = URL.revokeObjectURL;
let downloadedName = '';

function mount(writable = true) {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(<QueryClientProvider client={queryClient}><DataExportPanel writable={writable} online/></QueryClientProvider>);
}

afterEach(() => {
  cleanup(); vi.clearAllMocks(); downloadedName = '';
  if (previousCreateObjectURL) Object.defineProperty(URL, 'createObjectURL', { configurable: true, value: previousCreateObjectURL });
  else Reflect.deleteProperty(URL, 'createObjectURL');
  if (previousRevokeObjectURL) Object.defineProperty(URL, 'revokeObjectURL', { configurable: true, value: previousRevokeObjectURL });
  else Reflect.deleteProperty(URL, 'revokeObjectURL');
});

describe('Owner business data export', () => {
  it('downloads valid JSON from the owner export RPC and refreshes metadata history', async () => {
    const payload = { format: 'mobiledesk-business-export-v1', generated_at: '2026-11-12T00:00:00Z', included_tables: { 'public.products': 1 }, records: { 'public.products': [{ id: 'sample-only' }] }, excluded: ['auth.users and authentication secrets', 'Storage photo binaries'] };
    rpc.mockImplementation((name: string) => Promise.resolve({ data: name === 'export_business_data' ? payload : [], error: null }));
    const createObjectURL = vi.fn((blob: Blob) => { expect(blob).toBeInstanceOf(Blob); return 'blob:mobiledesk-test'; });
    const revokeObjectURL = vi.fn();
    Object.defineProperty(URL, 'createObjectURL', { configurable: true, value: createObjectURL });
    Object.defineProperty(URL, 'revokeObjectURL', { configurable: true, value: revokeObjectURL });
    vi.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(function (this: HTMLAnchorElement) { downloadedName = this.download; });

    mount();
    fireEvent.click(screen.getByRole('button', { name: 'Download business data' }));
    await waitFor(() => expect(createObjectURL).toHaveBeenCalledWith(expect.any(Blob)));

    const blob = createObjectURL.mock.calls[0]?.[0];
    if (!blob) throw new Error('The export download did not create a file.');
    const contents = await new Promise<string>((resolve, reject) => {
      const reader = new FileReader(); reader.onload = () => resolve(String(reader.result)); reader.onerror = () => reject(reader.error); reader.readAsText(blob);
    });
    expect(JSON.parse(contents)).toMatchObject({ format: payload.format, records: payload.records });
    expect(downloadedName).toMatch(/^MobileDesk-business-export-\d{4}-\d{2}-\d{2}\.json$/);
    await waitFor(() => expect(rpc).toHaveBeenCalledWith('get_data_export_history'));
    expect(screen.getByRole('status')).toHaveTextContent('Business data export downloaded: 1 record across 1 table.');
  });

  it('does not expose export controls to non-Owner staff', () => {
    mount(false);
    expect(screen.queryByRole('button', { name: 'Download business data' })).not.toBeInTheDocument();
    expect(screen.getByText(/Only the Owner can create or view export history/)).toBeInTheDocument();
  });
});
