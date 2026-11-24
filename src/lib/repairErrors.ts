import {friendly} from './supabase';

const messages:Record<string,string>={
  ESTIMATE_APPROVAL_REQUIRED:'Record customer approval for the current estimate before continuing.',
  ESTIMATE_REVISION_STALE:'The estimate changed. Refresh the job and record approval for its latest revision.',
  ESTIMATE_BELOW_DEPOSIT:'The estimate cannot be lower than deposits already received.',
  DEPOSIT_EXCEEDS_ESTIMATE:'The deposit would exceed the approved estimate.',
  REPAIR_DEPOSIT_RESERVED:'This deposit is reserved for its repair invoice. Release it through repair closeout.',
  REPAIR_INVOICE_EXISTS:'This repair already has a final invoice.',
  INVALID_REPAIR_TOTAL:'The labor and installed parts total must be positive and within the approved estimate.',
  REPAIR_BALANCE_DUE:'Collect the remaining invoice balance before delivering the device.',
  PARTS_NOT_RECONCILED:'Record each issued part as installed, returned or lost before closing this job.',
  REPAIR_PART_ALREADY_INSTALLED:'A job with an installed part cannot be cancelled.',
  OWNER_PRICE_REQUIRED:'Only the Owner can set a customer price different from the catalog price.',
  PART_DISPOSITION_OVER_ISSUE:'The recorded quantity exceeds the number of parts issued.',
  INVALID_REPAIR_PART:'Check the part, quantity, status and reason, then try again.',
  INVALID_REPAIR_STATUS:'This job cannot move to that status yet.',
  REFUND_METHOD_REQUIRED:'Choose a payment method before refunding the deposit.',
  WARRANTY_PARTS_FREE:'Warranty replacement parts cannot be charged to the customer.',
  WARRANTY_REPAIR_NO_CHARGE:'A warranty repair cannot be billed or have its estimate changed.',
  INVALID_WARRANTY_SOURCE:'Choose an eligible, in-date original sale or repair invoice.',
  INVALID_WARRANTY_CLAIM:'Check warranty details and confirm the customer agreed to the claim.',
  INVALID_WARRANTY_JOB:'This warranty job is not ready to complete.',
  PHOTO_NOT_FOUND:'This private photo is no longer available.',
};

export function friendlyRepair(error:unknown):string{
  const raw=error instanceof Error?error.message:typeof error==='object'&&error&&'message' in error?String(error.message):'';
  return Object.entries(messages).find(([code])=>raw.includes(code))?.[1]??friendly(error);
}
