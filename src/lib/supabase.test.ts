import { describe,it,expect } from 'vitest';
import {friendly,staffEmail} from './supabase';
describe('staff account and error boundaries',()=>{
 it('maps usernames to internal emails',()=>expect(staffEmail(' ALI.CASHIER ')).toBe('ali.cashier@staff.mobiledesk.local'));
 it('preserves actual email login',()=>expect(staffEmail(' Owner@Example.com ')).toBe('owner@example.com'));
 it('explains last Owner protection',()=>expect(friendly({message:'LAST_OWNER'})).toContain('last active Owner'));
 it('explains stale disabled sessions',()=>expect(friendly({message:'STAFF_INACTIVE'})).toContain('disabled'));
 it('explains conflicting retry payloads',()=>expect(friendly({message:'IDEMPOTENCY_CONFLICT'})).toContain('request changed'));
});
