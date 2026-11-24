import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { MemoryRouter } from 'react-router-dom';

const { from, invoke, rpc, readStaff } = vi.hoisted(() => ({
  from: vi.fn(), invoke: vi.fn(), rpc: vi.fn(), readStaff: vi.fn(),
}));

vi.mock('./lib/supabase', () => ({
  client: () => ({ from, functions: { invoke }, rpc }),
  friendly: (error: unknown) => error instanceof Error ? error.message : String(error),
}));

import { StaffPage } from './AdminBoards';

type StaffFixture = { id: string; username: string; full_name: string; role_id: string; is_active: boolean };
let staffRows: StaffFixture[];
const queryClients: QueryClient[] = [];

function mountStaffPage() {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false, refetchOnWindowFocus: false } } });
  queryClients.push(queryClient);
  return render(<MemoryRouter><QueryClientProvider client={queryClient}><StaffPage online/></QueryClientProvider></MemoryRouter>);
}

function staffRow(name: string) {
  const row = screen.getByText(name, { selector: 'strong' }).closest('tr');
  if (!row) throw new Error('The staff record did not render in its table row.');
  return within(row);
}

beforeEach(() => {
  vi.clearAllMocks();
  staffRows = [
    { id: 'test-owner', username: 'owner', full_name: 'Shop Owner', role_id: 'Owner', is_active: true },
    { id: 'test-cashier', username: 'cashier', full_name: 'Test Cashier', role_id: 'Cashier', is_active: true },
  ];
  from.mockImplementation((table: string) => {
    if (table === 'staff') return { select: () => ({ order: () => {
      readStaff();
      return Promise.resolve({ data: staffRows.map(row => ({ ...row })), error: null });
    } }) };
    if (table === 'permissions') return { select: () => ({ order: () => Promise.resolve({ data: [], error: null }) }) };
    if (table === 'role_permissions') return { select: () => Promise.resolve({ data: [], error: null }) };
    throw new Error('Unexpected Supabase table requested by the staff screen: ' + table);
  });
  invoke.mockImplementation(async (_functionName: string, args: { body: { action: string; user_id?: string } }) => {
    if (args.body.action === 'disable') staffRows = staffRows.map(row => row.id === args.body.user_id ? { ...row, is_active: false } : row);
    return { data: {}, error: null };
  });
  rpc.mockResolvedValue({ data: null, error: null });
  vi.spyOn(window, 'confirm').mockReturnValue(true);
  vi.spyOn(window, 'prompt').mockReturnValue('Fixture-Only-Owner-Password!');
});

afterEach(() => {
  cleanup();
  queryClients.splice(0).forEach(queryClient => queryClient.clear());
  vi.restoreAllMocks();
});

describe('privileged staff-account controls', () => {
  it('keeps password reset available for the sole active Owner while blocking disable and demotion', async () => {
    mountStaffPage();
    await waitFor(() => expect(screen.getByRole('combobox', { name: 'Role for Shop Owner' })).toBeInTheDocument(), { timeout: 5000 });

    const owner = staffRow('Shop Owner');
    expect(owner.getByRole('combobox', { name: 'Role for Shop Owner' })).toBeDisabled();
    expect(owner.getByText('Protected')).toBeInTheDocument();
    expect(owner.queryByRole('button', { name: /^Disable$/ })).not.toBeInTheDocument();
    expect(owner.getByRole('button', { name: /^Reset$/ })).toBeEnabled();
    const disablePicker = screen.getByRole('combobox', { name: 'Account' });
    expect(within(disablePicker).queryByRole('option', { name: /^Shop Owner$/ })).not.toBeInTheDocument();

    fireEvent.click(owner.getByRole('button', { name: /^Reset$/ }));

    await waitFor(() => expect(invoke).toHaveBeenCalledWith('admin-staff', {
      body: { action: 'password', user_id: 'test-owner', password: 'Fixture-Only-Owner-Password!' },
    }));
    expect(invoke).toHaveBeenCalledTimes(1);
    expect(window.prompt).toHaveBeenCalledWith('Enter a new password for Shop Owner (12+ characters).');
    expect(window.confirm).not.toHaveBeenCalled();
  });

  it('clears Disable Now after a successful disable/refetch so it cannot re-enable that account', async () => {
    mountStaffPage();
    await waitFor(() => expect(screen.getByRole('combobox', { name: 'Role for Test Cashier' })).toBeInTheDocument(), { timeout: 5000 });
    const disablePicker = screen.getByRole('combobox', { name: 'Account' });
    const disableNow = screen.getByRole('button', { name: /^Disable Now$/ });

    fireEvent.change(disablePicker, { target: { value: 'test-cashier' } });
    expect(disableNow).toBeEnabled();
    fireEvent.click(disableNow);

    await waitFor(() => expect(staffRow('Test Cashier').getByRole('button', { name: /^Enable$/ })).toBeEnabled());
    expect(readStaff.mock.calls.length).toBeGreaterThanOrEqual(2);
    expect(disablePicker).toHaveValue('');
    expect(disableNow).toBeDisabled();
    expect(within(disablePicker).queryByRole('option', { name: /^Test Cashier$/ })).not.toBeInTheDocument();
    expect(invoke).toHaveBeenCalledExactlyOnceWith('admin-staff', { body: { action: 'disable', user_id: 'test-cashier' } });

    fireEvent.click(disableNow);
    fireEvent.click(disableNow);

    expect(invoke).toHaveBeenCalledTimes(1);
    expect(window.confirm).toHaveBeenCalledOnce();
    expect(window.confirm).toHaveBeenCalledWith("Disable Test Cashier's account?");
    expect(staffRow('Test Cashier').getByText('Disabled')).toBeInTheDocument();
  });
});
