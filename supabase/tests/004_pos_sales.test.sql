begin;
create extension if not exists pgtap with schema extensions;
set search_path=public,extensions;
create temporary table qa_values(key text primary key,data jsonb);
create temporary table tap_capture(line text);
create function pg_temp.id(k text) returns uuid language sql stable as $$select (data->>'id')::uuid from qa_values where key=k$$;
create function pg_temp.rkey(k text) returns uuid language plpgsql as $$declare v uuid;begin select (data->>'id')::uuid into v from qa_values where key='key_'||k;if v is null then v:=gen_random_uuid();insert into qa_values values('key_'||k,jsonb_build_object('id',v));end if;return v;end$$;
create function pg_temp.test_imei() returns text language plpgsql volatile as $$declare base text:=lpad(floor(random()*100000000000000)::bigint::text,14,'0');total integer:=0;digit integer;pos integer;begin for pos in 1..14 loop digit:=substr(base,pos,1)::integer;if pos%2=0 then digit:=digit*2;if digit>9 then digit:=digit-9;end if;end if;total:=total+digit;end loop;return base||((10-total%10)%10)::text;end$$;
select set_config('request.jwt.claims',jsonb_build_object('sub',(select id from public.staff where role_id='Owner' and is_active limit 1),'role','authenticated')::text,true);
select no_plan();

insert into qa_values values('supplier',public.save_party(gen_random_uuid(),'{"name":"QA Phase4 Supplier","roles":["supplier"]}'));
insert into qa_values values('customer',public.save_party(gen_random_uuid(),'{"name":"QA Phase4 Customer","mobile":"0300-1111111","roles":["customer"]}'));
insert into qa_values values('advance_customer',public.save_party(gen_random_uuid(),'{"name":"QA Phase4 Advance Customer","mobile":"0300-2222222","roles":["customer"]}'));
insert into qa_values values('accessory',public.save_catalog(gen_random_uuid(),'product','{"name":"QA Phase4 Cable","sku":"QA-P4-CABLE","type":"accessory","retail_price":"100","wholesale_price":"80"}'));
insert into qa_values values('phone',public.save_catalog(gen_random_uuid(),'product','{"name":"QA Phase4 Phone","sku":"QA-P4-PHONE","type":"phone","retail_price":"1500","wholesale_price":"1400"}'));
insert into qa_values values('service',public.save_catalog(gen_random_uuid(),'product','{"name":"QA Phase4 Service","sku":"QA-P4-SERVICE","type":"service","retail_price":"100","wholesale_price":"80"}'));
insert into qa_values values('trade_service',public.save_catalog(gen_random_uuid(),'product','{"name":"QA Phase4 Trade Service","sku":"QA-P4-TRADE-SERVICE","type":"service","retail_price":"1500","wholesale_price":"1200"}'));
select public.adjust_stock(gen_random_uuid(),jsonb_build_object('reason','Phase 4 QA opening stock','lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('accessory'),'qty',10,'unit_cost','20'))));
insert into qa_values values('imeis',jsonb_build_object('a',pg_temp.test_imei(),'b',pg_temp.test_imei(),'c',pg_temp.test_imei(),'d',pg_temp.test_imei(),'e',pg_temp.test_imei()));
insert into qa_values values('receipt',public.receive_purchase(pg_temp.rkey('receipt'),jsonb_build_object('supplier_id',pg_temp.id('supplier'),'supplier_invoice','QA-P4-'||left(gen_random_uuid()::text,8),'expected_total','1000','paid','0','lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('phone'),'qty',2,'unit_cost','500','units',jsonb_build_array(jsonb_build_object('imei1',(select data->>'a' from qa_values where key='imeis')),jsonb_build_object('imei1',(select data->>'b' from qa_values where key='imeis'))))))));
insert into qa_values values('bank',jsonb_build_object('id',(select id from public.payment_methods where name='Bank Transfer')));
insert into qa_values values('cash',jsonb_build_object('id',(select id from public.payment_methods where name='Cash')));
insert into qa_values values('card',public.save_payment_method(pg_temp.rkey('card'),'QA Card '||left(gen_random_uuid()::text,8),false,true));
do $$begin if not exists(select 1 from public.cash_sessions where state='open') then perform public.open_cash_session(pg_temp.rkey('open_cash'),'0');end if;end$$;

-- Quote, invoice discount allocation, exact stock decrement and idempotent posting.
insert into qa_values values('sale_payload',jsonb_build_object('party_id',pg_temp.id('customer'),'lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('accessory'),'qty',2,'unit_price','100','discount','10')),'invoice_discount','10','apply_tax',false,'payments',jsonb_build_array(jsonb_build_object('method_id',pg_temp.id('bank'),'amount','180','cash_tendered','180','reference','QA split sale')),'advance_allocations','[]'::jsonb));
insert into tap_capture select is((public.quote_sale((select data from qa_values where key='sale_payload'))->>'total')::numeric,180::numeric,'Quote includes line and invoice discounts');
insert into tap_capture select is((public.quote_sale(jsonb_build_object('lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('accessory'),'qty',1,'unit_price','80','discount','0')),'invoice_discount','0','apply_tax',false))->>'total')::numeric,80::numeric,'Owner can quote the configured wholesale price');
insert into qa_values values('sale',public.post_sale(pg_temp.rkey('sale'),(select data from qa_values where key='sale_payload')));
insert into tap_capture select is(private.document_open(pg_temp.id('sale')),0::numeric,'Paid sale has no open balance');
insert into tap_capture select is(private.account_balance((select id from public.party_accounts where party_id=pg_temp.id('customer') and side='receivable')),0::numeric,'Sale payment is reflected in the customer ledger');
insert into tap_capture select is((select qty from public.stock_balances where product_id=pg_temp.id('accessory') and bucket='sellable'),8,'Sale removes exact accessory quantity');
insert into tap_capture select is((public.post_sale(pg_temp.rkey('sale'),(select data from qa_values where key='sale_payload'))->>'id')::uuid,pg_temp.id('sale'),'Retry returns the same invoice');
insert into tap_capture select is((select count(*) from public.sales where document_id=pg_temp.id('sale')),1::bigint,'Idempotent retry creates one sale');
insert into tap_capture select ok(not has_table_privilege('authenticated','public.sales','select') and has_function_privilege('authenticated','public.post_sale(uuid,jsonb)','execute'),'Sales writes use the authenticated RPC boundary');

-- Exact phone unit sale and duplicate-unit rejection.
insert into qa_values values('phone_unit',jsonb_build_object('id',(select id from public.phone_units where product_id=pg_temp.id('phone') and status='available' order by created_at limit 1),'price',(select asking_price::text from public.phone_units where product_id=pg_temp.id('phone') and status='available' order by created_at limit 1)));
insert into qa_values values('phone_sale_payload',jsonb_build_object('party_id',null,'lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('phone'),'phone_unit_id',(select data->>'id' from qa_values where key='phone_unit'),'qty',1,'unit_price',(select data->>'price' from qa_values where key='phone_unit'),'discount','0')),'invoice_discount','0','apply_tax',false,'payments',jsonb_build_array(jsonb_build_object('method_id',pg_temp.id('bank'),'amount',(select data->>'price' from qa_values where key='phone_unit'),'cash_tendered',(select data->>'price' from qa_values where key='phone_unit')))));
insert into qa_values values('phone_sale',public.post_sale(pg_temp.rkey('phone_sale'),(select data from qa_values where key='phone_sale_payload')));
insert into tap_capture select is((select status from public.phone_units where id=(select (data->>'id')::uuid from qa_values where key='phone_unit')),'sold','Sale locks and sells the chosen IMEI unit');
insert into tap_capture select throws_ok($q$select public.post_sale(pg_temp.rkey('duplicate_phone'),(select data from qa_values where key='phone_sale_payload'))$q$,'P0001','UNIT_UNAVAILABLE','A sold phone unit cannot be sold again');
insert into tap_capture select is((select count(*) from public.inventory_movements where unit_id=(select (data->>'id')::uuid from qa_values where key='phone_unit') and movement_type='sold'),1::bigint,'Duplicate retry creates no second stock movement');

-- Partial returns preserve the last-cent remainder, stock disposition and refund limit.
insert into qa_values values('sale_line',jsonb_build_object('id',(select id from public.sale_lines where sale_id=pg_temp.id('sale') limit 1)));
insert into qa_values values('return1',public.post_sale_return(pg_temp.rkey('return1'),jsonb_build_object('sale_id',pg_temp.id('sale'),'reason','QA partial return','lines',jsonb_build_array(jsonb_build_object('sale_line_id',(select data->>'id' from qa_values where key='sale_line'),'qty',1,'disposition','quarantined')))));
insert into tap_capture select is((select total from public.sale_returns where id=(select (data->>'id')::uuid from qa_values where key='return1'))::numeric,90::numeric,'Partial return uses exact proportional value');
insert into tap_capture select is((select qty from public.stock_balances where product_id=pg_temp.id('accessory') and bucket='quarantined'),1,'Returned accessory enters quarantine');
insert into qa_values values('return2',public.post_sale_return(pg_temp.rkey('return2'),jsonb_build_object('sale_id',pg_temp.id('sale'),'reason','QA final return','lines',jsonb_build_array(jsonb_build_object('sale_line_id',(select data->>'id' from qa_values where key='sale_line'),'qty',1,'disposition','sellable')))));
insert into tap_capture select is((select total from public.sale_returns where id=(select (data->>'id')::uuid from qa_values where key='return2'))::numeric,90::numeric,'Final partial return receives rounding remainder');
insert into tap_capture select throws_ok($q$select public.post_sale_return(pg_temp.rkey('overreturn'),jsonb_build_object('sale_id',pg_temp.id('sale'),'reason','QA over return','lines',jsonb_build_array(jsonb_build_object('sale_line_id',(select data->>'id' from qa_values where key='sale_line'),'qty',1))) )$q$,'P0001','OVER_RETURN','Repeated return cannot exceed sold quantity');
select public.refund_sale_return_credit(pg_temp.rkey('refund1'),(select (data->>'source_id')::uuid from qa_values where key='return1'),'30',pg_temp.id('bank'),'QA partial refund');
insert into tap_capture select is(private.source_available((select (data->>'source_id')::uuid from qa_values where key='return1')),60::numeric,'Partial refund leaves only the remaining credit available');
select public.refund_sale_return_credit(pg_temp.rkey('refund2'),(select (data->>'source_id')::uuid from qa_values where key='return1'),'60',pg_temp.id('bank'),'QA final refund');
insert into tap_capture select is(private.source_available((select (data->>'source_id')::uuid from qa_values where key='return1')),0::numeric,'Return credit cannot be refunded twice');
insert into tap_capture select is((select qty from public.stock_balances where product_id=pg_temp.id('accessory') and bucket='sellable'),9,'Sellable return stock is restored exactly once');

-- Parked carts are private, idempotent and never reserve inventory.
insert into qa_values values('park_payload',jsonb_build_object('party_id',pg_temp.id('customer'),'lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('accessory'),'qty',1,'unit_price','100','discount','0')),'invoice_discount','0','apply_tax',false));
insert into qa_values values('park',public.park_sale(pg_temp.rkey('park'),(select data from qa_values where key='park_payload'),'QA cart'));
insert into tap_capture select is((public.park_sale(pg_temp.rkey('park'),(select data from qa_values where key='park_payload'),'QA cart')->>'id')::uuid,(select (data->>'id')::uuid from qa_values where key='park'),'Parked-cart retry returns the original draft');
insert into tap_capture select is((select qty from public.stock_balances where product_id=pg_temp.id('accessory') and bucket='sellable'),9,'Parking a cart reserves no stock');
select public.delete_parked_sale((select (data->>'id')::uuid from qa_values where key='park'));
insert into tap_capture select is((select count(*) from public.parked_sales where label='QA cart' and created_by=auth.uid()),0::bigint,'Parked cart can be removed');

select public.save_catalog(gen_random_uuid(),'product',jsonb_build_object('name','QA Phase4 Cable','sku','QA-P4-CABLE','type','accessory','retail_price','110','wholesale_price','80'),pg_temp.id('accessory'));
insert into tap_capture select throws_ok($q$select public.quote_sale(jsonb_build_object('lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('accessory'),'qty',1,'unit_price','100','discount','0')),'invoice_discount','0','apply_tax',false))$q$,'P0001','PRICE_CHANGED','Checkout rejects a stale price');
insert into tap_capture select is((select max_discount_percent from private.sales_discount_limits where role_id='Cashier'),5::numeric,'Cashier discount ceiling is configured server-side');
insert into tap_capture select ok((select max_discount_percent from private.sales_discount_limits where role_id='Owner')=100,'Owner can approve discounts beyond the cashier limit');
update public.settings set tax_enabled=true,tax_name='QA Tax',tax_rate=8.25,tax_inclusive=false,round_to_rupee=true where id;
insert into qa_values values('tax_quote',public.quote_sale(jsonb_build_object('lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('service'),'qty',1,'unit_price','100','discount','0')),'invoice_discount','0','apply_tax',true)));
insert into tap_capture select is((select (data->>'tax_amount')::numeric from qa_values where key='tax_quote'),8.25::numeric,'Tax is calculated on the discounted subtotal');
insert into tap_capture select is((select (data->>'total')::numeric from qa_values where key='tax_quote'),108::numeric,'Rupee rounding adjusts the displayed total');
insert into tap_capture select is((select (data->>'round_off')::numeric from qa_values where key='tax_quote'),(-0.25)::numeric,'Round-off is recorded explicitly');

-- Cash tender/change and anonymous return credits stay unlinked to customer accounts.
insert into qa_values values('cash_payload',jsonb_build_object('party_id',null,'lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('service'),'qty',1,'unit_price','100','discount','0')),'invoice_discount','0','apply_tax',false,'payments',jsonb_build_array(jsonb_build_object('method_id',pg_temp.id('cash'),'amount','100','cash_tendered','150'))));
insert into qa_values values('cash_sale',public.post_sale(pg_temp.rkey('cash_sale'),(select data from qa_values where key='cash_payload')));
insert into tap_capture select is((select account_id from public.financial_documents where id=pg_temp.id('cash_sale')),null::uuid,'Walk-in sale has no customer ledger account');
insert into tap_capture select is((select change_given from public.payments where id=(select source_id from public.payment_allocations where document_id=pg_temp.id('cash_sale') and allocation_type='payment' limit 1)),50::numeric,'Cash tender records exact change');
insert into qa_values values('walkin_return',public.post_sale_return(pg_temp.rkey('walkin_return'),jsonb_build_object('sale_id',pg_temp.id('cash_sale'),'reason','QA walk-in return','lines',jsonb_build_array(jsonb_build_object('sale_line_id',(select id from public.sale_lines where sale_id=pg_temp.id('cash_sale') limit 1),'qty',1,'disposition','sellable')))));
insert into tap_capture select is((select (data->>'released')::numeric from qa_values where key='walkin_return'),100::numeric,'Walk-in return creates refundable credit');
insert into tap_capture select ok(not has_table_privilege('authenticated','public.trade_in_sales','select'),'Trade-in seller data is not directly readable by staff clients');
select public.refund_sale_return_credit(pg_temp.rkey('walkin_refund'),(select (data->>'source_id')::uuid from qa_values where key='walkin_return'),'100',pg_temp.id('bank'),'QA walk-in refund');
insert into tap_capture select is(private.source_available((select (data->>'source_id')::uuid from qa_values where key='walkin_return')),0::numeric,'Walk-in refund consumes its credit');

-- Funded customer advance plus two payment methods must reconcile the ledger.
insert into qa_values values('advance',public.post_party_payment(pg_temp.rkey('advance'),pg_temp.id('advance_customer'),'receivable','50',pg_temp.id('bank'),null,'','QA funded advance','advance'));
insert into qa_values values('advance_payload',jsonb_build_object('party_id',pg_temp.id('advance_customer'),'lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('service'),'qty',1,'unit_price','100','discount','0')),'invoice_discount','0','apply_tax',false,'payments',jsonb_build_array(jsonb_build_object('method_id',pg_temp.id('bank'),'amount','25','cash_tendered','25'),jsonb_build_object('method_id',(select (data->>'id')::uuid from qa_values where key='card'),'amount','25','cash_tendered','25')),'advance_allocations',jsonb_build_array(jsonb_build_object('source_id',(select data->>'id' from qa_values where key='advance'),'amount','50'))));
insert into qa_values values('advance_sale',public.post_sale(pg_temp.rkey('advance_sale'),(select data from qa_values where key='advance_payload')));
insert into tap_capture select is(private.document_received(pg_temp.id('advance_sale')),100::numeric,'Split payments and advance settle one sale');
insert into tap_capture select is(private.document_open(pg_temp.id('advance_sale')),0::numeric,'Advance plus split payment leaves no due');
insert into tap_capture select is(private.account_balance((select id from public.party_accounts where party_id=pg_temp.id('advance_customer') and side='receivable')),0::numeric,'Customer ledger balances after advance and split payments');
insert into tap_capture select is(private.source_available((select (data->>'id')::uuid from qa_values where key='advance')),0::numeric,'Advance source is consumed exactly once');
insert into qa_values values('excess_advance_payload',jsonb_build_object('party_id',pg_temp.id('advance_customer'),'lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('service'),'qty',1,'unit_price','100','discount','0')),'invoice_discount','0','apply_tax',false,'payments',jsonb_build_array(jsonb_build_object('method_id',pg_temp.id('bank'),'amount','99','cash_tendered','99')),'advance_allocations',jsonb_build_array(jsonb_build_object('source_id',(select data->>'id' from qa_values where key='advance'),'amount','1'))));
insert into tap_capture select throws_ok($q$select public.post_sale(pg_temp.rkey('excess_advance'),(select data from qa_values where key='excess_advance_payload'))$q$,'P0001','OVER_ALLOCATION','A previously used advance cannot be spent again');

-- Trade-in valuations below, equal to and above the sale are posted atomically.
insert into qa_values values('trade_a_payload',jsonb_build_object('sale',jsonb_build_object('party_id',null,'lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('trade_service'),'qty',1,'unit_price','1500','discount','0')),'invoice_discount','0','apply_tax',false,'expected_total','1500','payments',jsonb_build_array(jsonb_build_object('method_id',pg_temp.id('bank'),'amount','1000','cash_tendered','1000'))),'trade_in',jsonb_build_object('party_id',null,'seller_name','QA Trade Seller A','mobile','03001110001','cnic','3520212345678','ownership_declared',true,'product_id',pg_temp.id('phone'),'price','500','unit',jsonb_build_object('imei1',(select data->>'c' from qa_values where key='imeis')),'checklist',jsonb_build_object('powers_on',true,'display',true,'buttons',true,'camera',true,'charging',true))));
insert into qa_values values('trade_a',public.post_trade_in_sale(pg_temp.rkey('trade_a'),(select data from qa_values where key='trade_a_payload')));
insert into tap_capture select is((select amount from public.account_settlements where sale_document_id=pg_temp.id('trade_a')),500::numeric,'Trade-in below sale value offsets only the agreed value');
insert into tap_capture select is(private.document_open(pg_temp.id('trade_a')),0::numeric,'Below-value trade-in plus payment settles the sale');
insert into tap_capture select is(private.account_balance((select id from public.party_accounts where party_id=(select party_id from public.sales where document_id=pg_temp.id('trade_a')) and side='receivable')),0::numeric,'Trade-in and payment both post to the customer ledger');
insert into tap_capture select is((public.post_trade_in_sale(pg_temp.rkey('trade_a'),(select data from qa_values where key='trade_a_payload'))->>'id')::uuid,pg_temp.id('trade_a'),'Trade-in sale retry is idempotent');

insert into qa_values values('trade_b_payload',jsonb_build_object('sale',jsonb_build_object('party_id',null,'lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('trade_service'),'qty',1,'unit_price','1500','discount','0')),'invoice_discount','0','apply_tax',false,'expected_total','1500','payments','[]'::jsonb),'trade_in',jsonb_build_object('party_id',null,'seller_name','QA Trade Seller B','mobile','03001110002','cnic','3520212345678','ownership_declared',true,'product_id',pg_temp.id('phone'),'price','1500','unit',jsonb_build_object('imei1',(select data->>'d' from qa_values where key='imeis')),'checklist',jsonb_build_object('powers_on',true,'display',true,'buttons',true,'camera',true,'charging',true))));
insert into qa_values values('trade_b',public.post_trade_in_sale(pg_temp.rkey('trade_b'),(select data from qa_values where key='trade_b_payload')));
insert into tap_capture select is((select amount from public.account_settlements where sale_document_id=pg_temp.id('trade_b')),1500::numeric,'Trade-in equal to sale value clears the sale without cash');

insert into qa_values values('trade_c_payload',jsonb_build_object('sale',jsonb_build_object('party_id',null,'lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('trade_service'),'qty',1,'unit_price','1500','discount','0')),'invoice_discount','0','apply_tax',false,'expected_total','1500','payments','[]'::jsonb),'trade_in',jsonb_build_object('party_id',null,'seller_name','QA Trade Seller C','mobile','03001110003','cnic','3520212345678','ownership_declared',true,'product_id',pg_temp.id('phone'),'price','2000','unit',jsonb_build_object('imei1',(select data->>'e' from qa_values where key='imeis')),'checklist',jsonb_build_object('powers_on',true,'display',true,'buttons',true,'camera',true,'charging',true))));
insert into qa_values values('trade_c',public.post_trade_in_sale(pg_temp.rkey('trade_c'),(select data from qa_values where key='trade_c_payload')));
insert into tap_capture select is(private.document_open((select (data->>'purchase_id')::uuid from qa_values where key='trade_c')),500::numeric,'Trade-in above sale value retains the unpaid supplier balance');

-- Return credit can fund a trade-in reversal without refunding the same value twice.
insert into qa_values values('trade_return_payload',jsonb_build_object('sale',jsonb_build_object('party_id',null,'lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('trade_service'),'qty',1,'unit_price','1500','discount','0')),'invoice_discount','0','apply_tax',false,'expected_total','1500','payments',jsonb_build_array(jsonb_build_object('method_id',pg_temp.id('bank'),'amount','500','cash_tendered','500'))),'trade_in',jsonb_build_object('party_id',null,'seller_name','QA Trade Return Seller','mobile','03001110004','cnic','3520212345678','ownership_declared',true,'product_id',pg_temp.id('phone'),'price','1000','unit',jsonb_build_object('imei1',pg_temp.test_imei()),'checklist',jsonb_build_object('powers_on',true,'display',true,'buttons',true,'camera',true,'charging',true))));
insert into qa_values values('trade_return_sale',public.post_trade_in_sale(pg_temp.rkey('trade_return_sale'),(select data from qa_values where key='trade_return_payload')));
insert into qa_values values('trade_return_line',jsonb_build_object('id',(select id from public.sale_lines where sale_id=pg_temp.id('trade_return_sale') limit 1)));
insert into qa_values values('trade_return_credit',public.post_sale_return(pg_temp.rkey('trade_return_credit'),jsonb_build_object('sale_id',pg_temp.id('trade_return_sale'),'reason','QA full trade-in sale return','lines',jsonb_build_array(jsonb_build_object('sale_line_id',(select data->>'id' from qa_values where key='trade_return_line'),'qty',1,'disposition','sellable')))));
insert into qa_values values('trade_reverse_payload',jsonb_build_object('sale_id',pg_temp.id('trade_return_sale'),'reason','QA recover trade-in after full return','payments','[]'::jsonb,'allow_credit',false));
insert into qa_values values('trade_reverse',public.reverse_trade_in(pg_temp.rkey('trade_reverse'),(select data from qa_values where key='trade_reverse_payload')));
insert into tap_capture select is((select recovered_amount from public.trade_in_reversals where sale_document_id=pg_temp.id('trade_return_sale')),1000::numeric,'Trade-in reversal recovers the agreed value from released return credit');
insert into tap_capture select is(private.source_available((select (data->>'source_id')::uuid from qa_values where key='trade_return_credit')),500::numeric,'Only unused return credit remains after reversal');
insert into tap_capture select is(private.document_open(pg_temp.id('trade_return_sale')),0::numeric,'Return-credit recovery clears reopened sale amount');
insert into tap_capture select is(private.document_open((select (data->>'purchase_id')::uuid from qa_values where key='trade_return_sale')),0::numeric,'Trade-in phone return clears the purchase document');
insert into tap_capture select is((select status from public.phone_units where id=(select unit_id from public.trade_in_sales where sale_document_id=pg_temp.id('trade_return_sale'))),'returned_supplier','Reversed trade-in unit returns to its supplier');
insert into tap_capture select is((public.reverse_trade_in(pg_temp.rkey('trade_reverse'),(select data from qa_values where key='trade_reverse_payload'))->>'id')::uuid,pg_temp.id('trade_return_sale'),'Trade-in reversal retry is idempotent');

-- Owner must recover the balance or explicitly approve customer credit.
insert into qa_values values('trade_recovery_payload',jsonb_build_object('sale',jsonb_build_object('party_id',null,'lines',jsonb_build_array(jsonb_build_object('product_id',pg_temp.id('trade_service'),'qty',1,'unit_price','1500','discount','0')),'invoice_discount','0','apply_tax',false,'expected_total','1500','payments','[]'::jsonb),'trade_in',jsonb_build_object('party_id',null,'seller_name','QA Trade Recovery Seller','mobile','03001110005','cnic','3520212345678','ownership_declared',true,'product_id',pg_temp.id('phone'),'price','1500','unit',jsonb_build_object('imei1',pg_temp.test_imei()),'checklist',jsonb_build_object('powers_on',true,'display',true,'buttons',true,'camera',true,'charging',true))));
insert into qa_values values('trade_recovery_sale',public.post_trade_in_sale(pg_temp.rkey('trade_recovery_sale'),(select data from qa_values where key='trade_recovery_payload')));
insert into qa_values values('trade_recovery_failed',jsonb_build_object('sale_id',pg_temp.id('trade_recovery_sale'),'reason','QA required recovery','payments','[]'::jsonb,'allow_credit',false));
insert into tap_capture select throws_ok($q$select public.reverse_trade_in(pg_temp.rkey('trade_recovery'),(select data from qa_values where key='trade_recovery_failed'))$q$,'P0001','RECOVERY_REQUIRED','Trade-in reversal blocks without recovery or Owner credit approval');
insert into tap_capture select ok(not exists(select 1 from public.settlement_reversals where settlement_id=(select settlement_id from public.trade_in_sales where sale_document_id=pg_temp.id('trade_recovery_sale'))),'Failed reversal leaves settlement unchanged');
insert into qa_values values('trade_recovery_success',jsonb_build_object('sale_id',pg_temp.id('trade_recovery_sale'),'reason','QA recovered with payment','payments',jsonb_build_array(jsonb_build_object('method_id',pg_temp.id('bank'),'amount','1500','cash_tendered','1500')),'allow_credit',false));
insert into qa_values values('trade_recovery_result',public.reverse_trade_in(pg_temp.rkey('trade_recovery'),(select data from qa_values where key='trade_recovery_success')));
insert into tap_capture select is(private.document_open(pg_temp.id('trade_recovery_sale')),0::numeric,'New payment settles the reversed trade-in sale');
insert into tap_capture select is(private.account_balance((select id from public.party_accounts where party_id=(select party_id from public.trade_in_sales where sale_document_id=pg_temp.id('trade_recovery_sale')) and side='receivable')),0::numeric,'Trade-in recovery payment updates the customer ledger');
insert into tap_capture select ok(not(public.get_sales_data('')::text like '%3520212345678%'),'Sales projection never reveals a trade-in seller CNIC');

insert into tap_capture select * from finish();
select * from tap_capture;
rollback;
