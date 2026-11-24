import {describe,it,expect} from 'vitest';
import {lineTotal,validImei,parseUnits} from './inventory';
describe('purchase input and exact totals',()=>{
 it('accepts an IMEI with its Luhn checksum',()=>expect(validImei('490154203237518')).toBe(true));
 it('rejects a mistyped checksum and short identifiers',()=>{expect(validImei('490154203237519')).toBe(false);expect(validImei('4901542')).toBe(false);});
 it('rounds the whole line once instead of each unit',()=>{expect(lineTotal(3,'0.3333')).toBe('1.00');expect(lineTotal(1,'0.0050')).toBe('0.01');});
 it('keeps large decimal arithmetic exact',()=>expect(lineTotal(3,'1234567890.1234')).toBe('3703703670.37'));
 it('rejects fractional quantity, negative and exponent costs',()=>{expect(()=>lineTotal(1.5,'1')).toThrow();expect(()=>lineTotal(1,'-1')).toThrow();expect(()=>lineTotal(1,'1e2')).toThrow();});
 it('parses a dual-IMEI unit and a serial-only unit',()=>expect(parseUnits('490154203237518,356938035643809\n,,SERIAL-1')).toHaveLength(2));
 it('rejects repeated identifiers across slots and rows',()=>expect(()=>parseUnits('490154203237518,490154203237518')).toThrow('unique'));
});
