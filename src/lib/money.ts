export function paisa(value:string):bigint{
  if(!/^-?\d+(\.\d{1,2})?$/.test(value))throw new Error('Enter a valid amount with up to 2 decimal places.');
  const negative=value.startsWith('-'),[whole,fraction='']=value.replace('-','').split('.');
  const result=BigInt(whole)*100n+BigInt(fraction.padEnd(2,'0'));
  if(result>99999999999999n)throw new Error('The amount is too large.');
  return negative?-result:result;
}
export function amount(value:string,allowZero=false){const n=paisa(value.trim());if(n<0n||(!allowZero&&n===0n))throw new Error(allowZero?'Enter zero or a positive amount.':'Enter an amount greater than zero.');return value.trim();}
export function money(value:string|null|undefined){
  if(value===null||value===undefined)return '—';
  // Stored unit costs can have four decimal places even though displayed PKR
  // values use paisa. Round only for display; input validation stays in paisa().
  if(!/^-?\d+(\.\d{1,4})?$/.test(value))throw new Error('Enter a valid stored amount.');
  const negative=value.startsWith('-'),[whole,fraction='']=value.replace('-','').split('.');
  let n=BigInt(whole)*100n+BigInt(fraction.padEnd(2,'0').slice(0,2)||'0');
  if((fraction[2]??'0')>='5')n+=1n;
  if(n>99999999999999n)throw new Error('The amount is too large.');
  if(negative)n=-n;
  const abs=n<0n?-n:n,cents=(abs%100n).toString().padStart(2,'0');
  return `${n<0n?'−':''}Rs ${(abs/100n).toLocaleString('en-US')}${cents==='00'?'':'.'+cents}`;
}
export function accountMoney(value:string|null|undefined,side='receivable'){
  if(value===null||value===undefined)return '—';
  return paisa(value)<0n?`${side==='receivable'?'Advance':'Credit'} ${money(value.replace(/^-/,''))}`:money(value);
}
