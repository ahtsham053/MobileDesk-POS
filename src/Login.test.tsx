import {render,screen,fireEvent,cleanup} from '@testing-library/react';
import {afterEach,describe,it,expect,vi} from 'vitest';
vi.mock('./lib/supabase',()=>({configured:false,db:null,client:vi.fn(),friendly:String,staffEmail:String}));
import {Login} from './App';
afterEach(cleanup);
describe('unconnected sign-in',()=>{
 it('does not pretend to authenticate without Supabase',()=>{render(<Login/>);expect(screen.getByRole('button',{name:'Sign in'})).toBeDisabled();expect(screen.getByText(/Supabase is not connected/)).toBeInTheDocument();});
 it('allows accessible password visibility control',()=>{render(<Login/>);const input=screen.getByLabelText('Password');expect(input).toHaveAttribute('type','password');fireEvent.click(screen.getByRole('button',{name:'Show password'}));expect(input).toHaveAttribute('type','text');fireEvent.click(screen.getByRole('button',{name:'Hide password'}));expect(input).toHaveAttribute('type','password');});
});
