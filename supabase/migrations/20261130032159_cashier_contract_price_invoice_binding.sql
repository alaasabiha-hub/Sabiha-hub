begin;

-- Freeze company, vehicle and contract pricing with the existing reviewed
-- cashier quote. This remains an invoice-only commercial snapshot; tax policy
-- continues to come from owner-reviewed branch/item tax records.
alter table public.business_invoices
  add column if not exists fleet_party_id uuid references private.fleet_parties(party_id),
  add column if not exists fleet_vehicle_id uuid references private.fleet_vehicles(vehicle_id),
  add column if not exists fleet_contract_activation_id uuid references private.fleet_contract_activations(activation_id),
  add column if not exists fleet_terms_snapshot jsonb;
alter table public.business_orders
  add column if not exists fleet_party_id uuid references private.fleet_parties(party_id),
  add column if not exists fleet_vehicle_id uuid references private.fleet_vehicles(vehicle_id),
  add column if not exists fleet_contract_activation_id uuid references private.fleet_contract_activations(activation_id),
  add column if not exists fleet_terms_snapshot jsonb;
alter table public.bookings
  add column if not exists fleet_party_id uuid references private.fleet_parties(party_id),
  add column if not exists fleet_vehicle_id uuid references private.fleet_vehicles(vehicle_id),
  add column if not exists fleet_contract_activation_id uuid references private.fleet_contract_activations(activation_id);

create index if not exists business_invoices_fleet_account on public.business_invoices(fleet_party_id,branch_id,issued_at desc) where fleet_party_id is not null;
create index if not exists business_orders_fleet_account on public.business_orders(fleet_party_id,branch_id,created_at desc) where fleet_party_id is not null;

create function private.guard_cashier_fleet_invoice_links()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare p private.cashier_invoice_postings; contract_quote jsonb; has_links boolean;
begin
 has_links:=new.fleet_party_id is not null or new.fleet_vehicle_id is not null or new.fleet_contract_activation_id is not null;
 if TG_TABLE_NAME<>'bookings' then if new.fleet_terms_snapshot is not null then has_links:=true;end if;end if;
 if TG_OP='UPDATE' then
  if old.fleet_party_id is distinct from new.fleet_party_id or old.fleet_vehicle_id is distinct from new.fleet_vehicle_id
     or old.fleet_contract_activation_id is distinct from new.fleet_contract_activation_id then
   raise exception 'Issued fleet contract links are immutable' using errcode='55000';
  end if;
  if TG_TABLE_NAME<>'bookings' then
   if old.fleet_terms_snapshot is distinct from new.fleet_terms_snapshot then raise exception 'Issued fleet contract links are immutable' using errcode='55000';end if;
  end if;
  return new;
 end if;
 if not has_links then return new;end if;
 if new.fleet_party_id is null or new.fleet_vehicle_id is null or new.fleet_contract_activation_id is null then
  raise exception 'Complete company, fleet vehicle and active contract snapshot required' using errcode='22023';end if;
 if TG_TABLE_NAME='business_invoices' then
  select * into p from private.cashier_invoice_postings x where x.invoice_id=new.invoice_id;
 elsif TG_TABLE_NAME='business_orders' then
  select x.* into p from private.cashier_invoice_postings x
   where x.branch_id=new.branch_id and x.creator_xid=txid_current()
    and (x.order_id=new.order_id or exists(select 1 from private.cashier_service_worklines w
         where w.booking_id=new.booking_id and w.invoice_id=x.invoice_id))
   order by x.created_at desc limit 1;
 elsif TG_TABLE_NAME='bookings' then
  select x.* into p from private.cashier_invoice_postings x
   join private.cashier_service_worklines w on w.invoice_id=x.invoice_id and w.booking_id=new.id
   where x.branch_id=new.branch_id and x.creator_xid=txid_current();
 else raise exception 'Unsupported fleet invoice link target' using errcode='55000';
 end if;
 if p.invoice_id is null or p.creator_xid<>txid_current() or p.actor_id is distinct from auth.uid() or p.branch_id<>new.branch_id then
  raise exception 'Company vehicle links are written only by the authorized cashier invoice transaction' using errcode='42501';end if;
 contract_quote:=p.quote->'fleet_contract_snapshot';
 if contract_quote is null or (contract_quote->>'party_id')::uuid is distinct from new.fleet_party_id
    or (contract_quote->>'vehicle_id')::uuid is distinct from new.fleet_vehicle_id
    or (contract_quote->>'activation_id')::uuid is distinct from new.fleet_contract_activation_id
    or (contract_quote->>'branch_id')::uuid is distinct from new.branch_id then
  raise exception 'Fleet snapshot does not match the authorized invoice quote' using errcode='55000';end if;
 if TG_TABLE_NAME<>'bookings' then
  if new.fleet_terms_snapshot is distinct from private.cashier_fleet_public_snapshot(p.quote) then
   raise exception 'Fleet invoice terms must equal the immutable quote snapshot' using errcode='55000';end if;
 end if;
 return new;
end $$;
revoke all on function private.guard_cashier_fleet_invoice_links() from public,anon,authenticated,service_role;
create trigger guard_business_invoice_fleet_links before insert or update on public.business_invoices
 for each row execute function private.guard_cashier_fleet_invoice_links();
create trigger guard_business_order_fleet_links before insert or update on public.business_orders
 for each row execute function private.guard_cashier_fleet_invoice_links();
create trigger guard_booking_fleet_links before insert or update on public.bookings
 for each row execute function private.guard_cashier_fleet_invoice_links();

create function private.quote_cashier_fleet_draft(p_branch uuid,p_draft uuid,p_quote jsonb,p_effective_on date default null)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid;d private.cashier_reviewed_drafts;b private.cashier_fleet_draft_bindings;state jsonb;
  day_value date;activation private.fleet_contract_activations;company private.fleet_parties;fleet_car private.fleet_vehicles;
  line jsonb;rate private.fleet_contract_service_rates;classification jsonb;operands jsonb:='[]'::jsonb;
  calculated jsonb;adjusted_lines jsonb:='[]'::jsonb;amount jsonb;rate_snapshot jsonb:='[]'::jsonb;
  service_lines integer:=0;seen_services integer:=0;contract_discounted boolean:=false;result jsonb;registered_status text;
begin
 actor:=private.cashier_cart_actor(p_branch);
 if p_draft is null or jsonb_typeof(p_quote) is distinct from 'object' or jsonb_typeof(p_quote->'lines') is distinct from 'array' then
  raise exception 'Current reviewed cashier quote required' using errcode='22023';end if;
 select * into d from private.cashier_reviewed_drafts where draft_id=p_draft and actor_id=actor and branch_id=p_branch for share;
 if not found then raise exception 'Cashier draft unavailable' using errcode='42501';end if;
 select * into b from private.cashier_fleet_draft_bindings where draft_id=p_draft for share;
 if not found then return p_quote;end if;
 if b.actor_id<>actor or b.branch_id<>p_branch then raise exception 'Fleet binding unavailable' using errcode='42501';end if;
 state:=private.get_cashier_fleet_draft_binding(p_branch,p_draft);
 if state->>'state' is distinct from 'bound' or b.draft_version<>d.version then
  raise exception 'Current fleet contract and cashier draft binding required' using errcode='40001';end if;
 day_value:=coalesce(p_effective_on,private.fleet_current_business_day(p_branch));
 registered_status:=p_quote->>'business_tax_status';
 if registered_status is null or registered_status not in('registered','not_registered') then
  raise exception 'Current owner-reviewed branch VAT status required' using errcode='55000';end if;
 select * into activation from private.fleet_contract_activations where activation_id=b.activation_id
  and party_id=b.party_id and branch_id=p_branch for share;
 if not found or private.fleet_contract_status_on(activation.activation_id,day_value)<>'active' then
  raise exception 'Fleet contract is not active for the service date' using errcode='55000';end if;
 select * into company from private.fleet_parties where party_id=b.party_id and not archived for share;
 select * into fleet_car from private.fleet_vehicles where vehicle_id=b.vehicle_id and party_id=b.party_id and not archived for share;
 if company.party_id is null or fleet_car.vehicle_id is null then raise exception 'Current company and fleet vehicle required' using errcode='40001';end if;
 select count(*) into service_lines from jsonb_array_elements(p_quote->'lines') x where x.value->>'item_type'='service';
 if service_lines<1 then raise exception 'A company contract requires at least one service line' using errcode='22023';end if;
 for line in select value from jsonb_array_elements(p_quote->'lines') order by value->>'line_id' loop
  if registered_status='registered' then
   classification:=private.resolve_owner_reviewed_tax(p_branch,(line->>'item_id')::uuid);
   if classification is null or classification->>'classification_version' is distinct from line->>'classification_version' then
    raise exception 'Owner-reviewed tax classification changed; review the quote again' using errcode='40001';end if;
  else classification:=jsonb_build_object('tax_mode','non_taxable','rate_percent',0,
    'legal_basis','Owner-attested non-registration; no VAT is charged; this is not an exemption.');end if;
  if line->>'item_type'='service' then
   select * into rate from private.fleet_contract_service_rates
    where activation_id=activation.activation_id and party_id=b.party_id and branch_id=p_branch
      and service_id=(line->>'item_id')::uuid and effective_from<=day_value
      and (effective_to is null or effective_to>=day_value) for share;
   if not found then raise exception 'Every service requires an active company contract rate for this branch/date' using errcode='55000';end if;
   operands:=operands||jsonb_build_array(jsonb_build_object(
    'line_id',line->>'line_id','unit_price',rate.price_egp,'quantity',line->'quantity',
    'tax_mode',classification->'tax_mode','tax_rate',classification->'rate_percent','tax_status','verified',
    'legal_basis',classification->'legal_basis',
    'item_discount_mode',case rate.discount_mode when 'percent' then 'percentage' else 'fixed' end,
    'item_discount_value',case rate.discount_mode when 'percent' then rate.discount_value when 'fixed_per_service' then rate.discount_value else 0 end,
    'max_discount_percent',100,'allow_invoice_discount',true,'allow_stacking',false));
   if rate.discount_mode<>'none' then contract_discounted:=true;end if;
   rate_snapshot:=rate_snapshot||jsonb_build_array(jsonb_build_object('service_id',rate.service_id,
    'unit_price_egp',rate.price_egp,'discount_mode',rate.discount_mode,'discount_value',rate.discount_value,
    'contract_payable_egp',rate.payable_egp,'effective_from',rate.effective_from,'effective_to',rate.effective_to));
   seen_services:=seen_services+1;
  else
   operands:=operands||jsonb_build_array(jsonb_build_object(
    'line_id',line->>'line_id','unit_price',line->'unit_price','quantity',line->'quantity',
    'tax_mode',classification->'tax_mode','tax_rate',classification->'rate_percent','tax_status','verified',
    'legal_basis',classification->'legal_basis',
    'item_discount_mode','fixed','item_discount_value',0,'max_discount_percent',100,
    'allow_invoice_discount',true,'allow_stacking',false));
  end if;
 end loop;
 if seen_services<>service_lines then raise exception 'Contract service lines changed; review the draft again' using errcode='40001';end if;
 calculated:=private.cashier_tax_amounts_core(operands,
   coalesce(d.payload->>'discount_mode','fixed'),coalesce((d.payload->>'discount_value')::numeric,0));
 for line in select value from jsonb_array_elements(p_quote->'lines') order by value->>'line_id' loop
  select value into strict amount from jsonb_array_elements(calculated->'lines') where value->>'line_id'=line->>'line_id';
  adjusted_lines:=adjusted_lines||jsonb_build_array(line||amount||jsonb_build_object(
    'total',round((amount->>'refundable_amount')::numeric,2),'tax_amount',round((amount->>'tax_amount_exact')::numeric,2),
    'discount',round((amount->>'item_discount_exact')::numeric+(amount->>'invoice_discount_exact')::numeric,2),
    'subtotal',round((amount->>'catalog_amount')::numeric,2),'net_before_tax',(amount->>'net_amount_exact')::numeric)||
    case when registered_status='not_registered' then jsonb_build_object('tax_mode','not_applicable_owner_attested_not_registered',
      'tax_rate',0,'tax_status','not_charged_owner_attested_not_registered','classification_state','not_charged_owner_attested_not_registered') else '{}'::jsonb end||
    case when line->>'item_type'='service' then jsonb_build_object(
      'fleet_contract_rate_snapshot',(select value from jsonb_array_elements(rate_snapshot) where value->>'service_id'=line->>'item_id'),
      'commission_basis_exact',amount->'base_before_discount_exact','commission_basis_version','service_before_discount_excluding_tax_v1')
      else '{}'::jsonb end);
 end loop;
 result:=(p_quote-'subtotal_before_discount_exact'-'item_discount_exact'-'invoice_discount_exact'-'net_amount_exact'-'taxable_amount_exact'-'non_taxable_amount_exact'-'tax_amount_exact'-'total_exact'-'total'-'payable_rounding'-'lines')
   ||(calculated-'lines')||jsonb_build_object('lines',adjusted_lines,
    'fleet_contract_snapshot',jsonb_build_object('party_id',company.party_id,'company_name',coalesce(nullif(company.terms->>'trading_name',''),company.terms->>'legal_name'),
      'party_version',company.version,'vehicle_id',fleet_car.vehicle_id,'vehicle_version',fleet_car.version,
      'vehicle',jsonb_build_object('plate_number',fleet_car.terms->>'plate_number','make',fleet_car.terms->>'make','model',fleet_car.terms->>'model','fleet_reference',fleet_car.terms->>'fleet_reference'),
      'activation_id',activation.activation_id,'contract_id',activation.contract_id,'contract_version',activation.source_version,
      'branch_id',p_branch,'effective_on',day_value,'billing_cycle',activation.billing_cycle,
      'billing_interval_days',activation.billing_interval_days,'payment_method',activation.payment_method,
      'due_days',activation.due_days,'credit_limit_egp',activation.credit_limit_egp,
      'tax_configuration','use_branch_policy_at_invoice_time','rates',rate_snapshot,
      'manual_discount_stacking_allowed',not contract_discounted,
      'invoice_snapshot_required',true,'terms_immutable',true),
    'as_of',p_quote->'as_of','kind','cashier_fleet_reviewed_quote_v1','quote_only',true,'can_issue',true,
    'eta_submission_enabled',false,'contract_tax_override',false,'earned_commission',false);
 return result;
end $$;

-- Negotiated limit is owner finance data; keep it only in private snapshots.
do $$ declare d text; old text; replacement text; begin
 d:=pg_get_functiondef('private.list_cashier_fleet_contract_options(uuid)'::regprocedure);
 old:='''credit_limit_egp'',a.credit_limit_egp,';
 if position(old in d)=0 then raise exception 'Cashier fleet options limit field marker changed';end if;
 d:=replace(d,old,'');execute d;
 d:=pg_get_functiondef('private.get_cashier_fleet_draft_binding(uuid,uuid)'::regprocedure);
 old:='''snapshot'',b.snapshot';replacement:='''snapshot'',(b.snapshot-''credit_limit_egp'')-''contract_quote''';
 if position(old in d)=0 then raise exception 'Cashier fleet binding reader marker changed';end if;
 d:=replace(d,old,replacement);execute d;
 d:=pg_get_functiondef('private.get_cashier_reviewed_draft(uuid,uuid)'::regprocedure);
 old:='''quote'',d.quote';
 replacement:='''quote'',case when d.quote?''fleet_contract_snapshot'' then jsonb_set(d.quote,''{fleet_contract_snapshot}'',(d.quote->''fleet_contract_snapshot'')-''credit_limit_egp'') else d.quote end';
 if position(old in d)=0 then raise exception 'Reviewed draft cashier quote marker changed';end if;
 d:=replace(d,old,replacement);execute d;
end $$;

revoke all on function private.quote_cashier_fleet_draft(uuid,uuid,jsonb,date) from public,anon,authenticated,service_role;

-- The full contract credit limit remains private to owner finance readers.
create function private.cashier_fleet_public_snapshot(p_quote jsonb)
returns jsonb language sql immutable security invoker set search_path=pg_catalog as $$
 select case when jsonb_typeof(p_quote->'fleet_contract_snapshot')='object'
   then (p_quote->'fleet_contract_snapshot')-'credit_limit_egp'
   else null end
$$;

-- Binding produces a new server quote using the contract's line prices. The
-- draft version is unchanged: this is review output, not a new sale command.
do $$ declare d text; old text; replacement text; begin
 d:=pg_get_functiondef('private.bind_cashier_fleet_draft(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid)'::regprocedure);
 old:='insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)';
 replacement:=$patch$
 update private.cashier_reviewed_drafts set quote=private.quote_cashier_fleet_draft(p_branch,p_draft,quote,null),updated_at=clock_timestamp()
  where draft_id=p_draft and actor_id=actor and branch_id=p_branch;
 update private.cashier_fleet_draft_bindings set snapshot=private.cashier_fleet_draft_bindings.snapshot||jsonb_build_object('contract_quote',
   (select quote from private.cashier_reviewed_drafts where draft_id=p_draft),
   'price_quote_ready',true,'invoice_issue_ready',true)
  where draft_id=p_draft and actor_id=actor and branch_id=p_branch;
 result:=result||jsonb_build_object('contract_quote',((select quote from private.cashier_reviewed_drafts where draft_id=p_draft)#-'{fleet_contract_snapshot,credit_limit_egp}'),
   'snapshot',snapshot-'credit_limit_egp',
   'price_quote_ready',true,'invoice_issue_ready',true);
 $patch$||old;
 if position(old in d)=0 or position('quote_cashier_fleet_draft' in d)>0 then raise exception 'Cashier fleet quote binding point changed';end if;
 d:=replace(d,old,replacement);execute d;
end $$;

-- If the ordinary customer/car link is selected after the fleet contract,
-- rebuild the same reviewed quote with that vehicle context before issue.
do $$ declare d text; old text; replacement text; begin
 d:=pg_get_functiondef('private.bind_cashier_draft_subject(uuid,uuid,uuid,integer,integer,text,uuid,uuid)'::regprocedure);
 old:='snapshot jsonb;result jsonb;begin';replacement:='snapshot jsonb;result jsonb;q jsonb;begin';
 if position(old in d)=0 then raise exception 'Cashier subject-binding declaration changed';end if;
 d:=replace(d,old,replacement);
 old:='result:=jsonb_build_object(''draft_id'',p_draft,''draft_version'',d.version,''binding_version'',p_expected_binding_version+1,''subject'',snapshot,''quote_only'',true,''can_issue'',false);';
 replacement:=$patch$
 if exists(select 1 from private.cashier_fleet_draft_bindings fb where fb.draft_id=p_draft) then
  perform set_config('app.sabiha_cashier_vehicle_id',p_car::text,true);
  q:=private.quote_cashier_cart_reviewed(p_branch,d.payload->'items',d.payload->>'discount_mode',(d.payload->>'discount_value')::numeric);
  q:=private.quote_cashier_fleet_draft(p_branch,p_draft,q,null);
  update private.cashier_reviewed_drafts set quote=q,updated_at=clock_timestamp() where draft_id=p_draft and actor_id=actor and branch_id=p_branch;
  update private.cashier_fleet_draft_bindings set snapshot=private.cashier_fleet_draft_bindings.snapshot||jsonb_build_object('contract_quote',q)
   where draft_id=p_draft and actor_id=actor and branch_id=p_branch;
 end if;
 result:=jsonb_build_object('draft_id',p_draft,'draft_version',d.version,'binding_version',p_expected_binding_version+1,'subject',snapshot,
  'quote_only',true,'can_issue',false,'fleet_contract_price_ready',q is not null,
  'fleet_quote',case when q is null then null else q#-'{fleet_contract_snapshot,credit_limit_egp}' end);
 $patch$;
 if position(old in d)=0 then raise exception 'Cashier subject-binding quote response marker changed';end if;
 d:=replace(d,old,replacement);execute d;
end $$;

-- The canonical issuer re-resolves active contract terms and compares against
-- the exact saved quote before writing invoice, booking and stock snapshots.
do $$ declare d text; old text; replacement text; begin
 d:=pg_get_functiondef('private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'::regprocedure);
 old:='current_quote:=private.quote_cashier_cart_reviewed(p_branch,d.payload->''items'',d.payload->>''discount_mode'',(d.payload->>''discount_value'')::numeric);';
 replacement:=old||chr(10)||
  'if exists(select 1 from private.cashier_fleet_draft_bindings fb where fb.draft_id=p_draft) then '||
  'current_quote:=private.quote_cashier_fleet_draft(p_branch,p_draft,current_quote,case when p_start is null then private.fleet_current_business_day(p_branch) else (p_start at time zone (select time_zone from public.business_branches where branch_id=p_branch))::date end);end if;';
 if position(old in d)=0 or position('quote_cashier_fleet_draft' in d)>0 then raise exception 'Mixed invoice quote integration point changed';end if;
 d:=replace(d,old,replacement);
 old:='insert into public.business_orders(order_id,order_number,customer_id,customer_name,customer_phone,plate_number,service_name,order_type,branch_id,created_by)'||chr(10)||
  ' values(work,invoice,customer_ref,subject->>''name'',contact_phone,subject->''car''->>''plate_number'',''خدمات ومنتجات / Services and products'',''mixed'',p_branch,actor::text);';
 replacement:='insert into public.business_orders(order_id,order_number,customer_id,customer_name,customer_phone,plate_number,service_name,order_type,branch_id,created_by,fleet_party_id,fleet_vehicle_id,fleet_contract_activation_id,fleet_terms_snapshot)'||chr(10)||
  ' values(work,invoice,customer_ref,subject->>''name'',contact_phone,coalesce(current_quote#>>''{fleet_contract_snapshot,vehicle,plate_number}'',subject->''car''->>''plate_number''),''خدمات ومنتجات / Services and products'',''mixed'',p_branch,actor::text,(current_quote#>>''{fleet_contract_snapshot,party_id}'')::uuid,(current_quote#>>''{fleet_contract_snapshot,vehicle_id}'')::uuid,(current_quote#>>''{fleet_contract_snapshot,activation_id}'')::uuid,private.cashier_fleet_public_snapshot(current_quote));';
 if position(old in d)=0 then raise exception 'Mixed invoice root order insert changed';end if;d:=replace(d,old,replacement);
 old:='insert into public.bookings(id,customer_id,branch_id,vehicle_id,catalog_item_id,service_name,booking_date,booking_time,status,assigned_staff_ids,assigned_workers,duration_minutes,resource_key)'||chr(10)||
  ' values(booking,customer_ref,p_branch,vehicle_ref,service.item_id,service.name,(next_slot at time zone zone)::date,(next_slot at time zone zone)::time,''confirmed'',staff,names,service.duration_minutes,service.resource_key);';
 replacement:='insert into public.bookings(id,customer_id,branch_id,vehicle_id,catalog_item_id,service_name,booking_date,booking_time,status,assigned_staff_ids,assigned_workers,duration_minutes,resource_key,fleet_party_id,fleet_vehicle_id,fleet_contract_activation_id)'||chr(10)||
  ' values(booking,customer_ref,p_branch,vehicle_ref,service.item_id,service.name,(next_slot at time zone zone)::date,(next_slot at time zone zone)::time,''confirmed'',staff,names,service.duration_minutes,service.resource_key,(current_quote#>>''{fleet_contract_snapshot,party_id}'')::uuid,(current_quote#>>''{fleet_contract_snapshot,vehicle_id}'')::uuid,(current_quote#>>''{fleet_contract_snapshot,activation_id}'')::uuid);';
 if position(old in d)=0 then raise exception 'Mixed invoice booking insert changed';end if;d:=replace(d,old,replacement);
 old:='insert into public.business_orders(order_id,order_number,customer_id,customer_name,customer_phone,plate_number,service_name,booking_id,order_type,branch_id,assigned_staff_ids,assigned_workers,created_by)'||chr(10)||
  ' values(child,''WORK-''||booking,customer_ref,subject->>''name'',contact_phone,subject->''car''->>''plate_number'',service.name,booking,''service'',p_branch,staff,names,actor::text);';
 replacement:='insert into public.business_orders(order_id,order_number,customer_id,customer_name,customer_phone,plate_number,service_name,booking_id,order_type,branch_id,assigned_staff_ids,assigned_workers,created_by,fleet_party_id,fleet_vehicle_id,fleet_contract_activation_id,fleet_terms_snapshot)'||chr(10)||
  ' values(child,''WORK-''||booking,customer_ref,subject->>''name'',contact_phone,coalesce(current_quote#>>''{fleet_contract_snapshot,vehicle,plate_number}'',subject->''car''->>''plate_number''),service.name,booking,''service'',p_branch,staff,names,actor::text,(current_quote#>>''{fleet_contract_snapshot,party_id}'')::uuid,(current_quote#>>''{fleet_contract_snapshot,vehicle_id}'')::uuid,(current_quote#>>''{fleet_contract_snapshot,activation_id}'')::uuid,private.cashier_fleet_public_snapshot(current_quote));';
 if position(old in d)=0 then raise exception 'Mixed invoice service order insert changed';end if;d:=replace(d,old,replacement);
 old:='insert into public.business_invoices(invoice_id,order_id,plate_number,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by,commission_model)'||chr(10)||
  ' values(invoice,work,subject->''car''->>''plate_number'',''خدمات ومنتجات / Services and products'',(current_quote->>''total'')::numeric,(current_quote->>''invoice_discount_exact'')::numeric,''mixed'',''cash_on_receipt'',0,0,''[]'',p_branch,actor::text,''cashier_frozen_lines'');';
 replacement:='insert into public.business_invoices(invoice_id,order_id,plate_number,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by,commission_model,fleet_party_id,fleet_vehicle_id,fleet_contract_activation_id,fleet_terms_snapshot)'||chr(10)||
  ' values(invoice,work,coalesce(current_quote#>>''{fleet_contract_snapshot,vehicle,plate_number}'',subject->''car''->>''plate_number''),''خدمات ومنتجات / Services and products'',(current_quote->>''total'')::numeric,(case when current_quote->''fleet_contract_snapshot'' is null then (current_quote->>''invoice_discount_exact'')::numeric else ((current_quote->>''invoice_discount_exact'')::numeric+coalesce((current_quote->>''item_discount_exact'')::numeric,0)) end),''mixed'',case when current_quote#>>''{fleet_contract_snapshot,payment_method}''=''credit'' then ''credit'' else ''cash_on_receipt'' end,0,0,''[]'',p_branch,actor::text,''cashier_frozen_lines'',(current_quote#>>''{fleet_contract_snapshot,party_id}'')::uuid,(current_quote#>>''{fleet_contract_snapshot,vehicle_id}'')::uuid,(current_quote#>>''{fleet_contract_snapshot,activation_id}'')::uuid,private.cashier_fleet_public_snapshot(current_quote));';
 if position(old in d)=0 then raise exception 'Mixed invoice document insert changed';end if;d:=replace(d,old,replacement);
 execute d;
end $$;

do $$ declare d text; old text; replacement text; begin
 d:=pg_get_functiondef('private.guard_cashier_posting()'::regprocedure);
 old:='new.discount<>round((p.quote->>''invoice_discount_exact'')::numeric,2)';
 replacement:='new.discount<>round(((p.quote->>''invoice_discount_exact'')::numeric+case when p.quote->''fleet_contract_snapshot'' is not null then coalesce((p.quote->>''item_discount_exact'')::numeric,0)else 0 end),2)';
 if position(old in d)=0 then raise exception 'Cashier invoice discount proof changed';end if;
 d:=replace(d,old,replacement);execute d;
end $$;

notify pgrst,'reload schema';
commit;
