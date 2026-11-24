import {describe,it,expect} from 'vitest';
import {paisa,amount,money,accountMoney} from './money';
describe('exact paisa handling',()=>{
 it('adds decimal amounts exactly',()=>expect(paisa('0.10')+paisa('0.20')).toBe(30n));
 it('preserves the maximum database amount',()=>expect(paisa('999999999999.99')).toBe(99999999999999n));
 it('rejects amounts exceeding the database range',()=>expect(()=>paisa('1000000000000')).toThrow());
 it('rejects sub-paisa input',()=>expect(()=>paisa('1.001')).toThrow());
 it('rejects exponent notation',()=>expect(()=>paisa('1e3')).toThrow());
 it('rejects negative payment input',()=>expect(()=>amount('-1')).toThrow());
 it('allows zero only for cash opening or counted amounts',()=>{expect(()=>amount('0')).toThrow();expect(amount('0',true)).toBe('0');});
 it('formats exact decimal amounts with thousand separators',()=>expect(money('12500.25')).toBe('Rs 12,500.25'));
 it('labels negative receivables as advances',()=>expect(accountMoney('-1500.00')).toBe('Advance Rs 1,500'));
 it('labels negative payables as supplier credit',()=>expect(accountMoney('-500.50','payable')).toBe('Credit Rs 500.50'));
});
