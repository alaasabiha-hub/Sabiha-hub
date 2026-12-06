begin;

-- The owner decides per branch whether service sales without an advance
-- appointment are allowed. Fail closed until the owner enables the option.
alter table public.business_branches
  add column if not exists cashier_walk_in_services_enabled boolean not null default false;

-- Keep a durable distinction between an appointment chosen in advance and an
-- operational Walk-in service created by the authorized cashier flow.
alter table public.bookings
  add column if not exists booking_source text not null default 'scheduled';
do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.bookings'::regclass
      and conname='bookings_booking_source_check'
  ) then
    alter table public.bookings add constraint bookings_booking_source_check
      check (booking_source in ('scheduled','cashier_walk_in'));
  end if;
end;
$$;

-- Tag only bookings created from a current, authorized cashier invoice in the
-- same transaction. A caller cannot mark a normal booking as Walk-in or use
-- the bypass to evade service/branch validation. Advance bookings continue
-- through the existing hours, capacity, and vehicle-overlap checks.
do $$
declare d text; old text; replacement text;
begin
  d:=pg_get_functiondef('private.enforce_booking_capacity()'::regprocedure);
  old:=$old$v_start:=new.booking_date+new.booking_time;v_end:=v_start+make_interval(mins=>new.duration_minutes);$old$;
  replacement:=$new$
 if nullif(current_setting('app.sabiha_cashier_walk_in_request',true),'') is not null then
   if current_setting('app.sabiha_cashier_walk_in_request',true) ~* '^[0-9a-f-]{36}$'
     and exists(
       select 1 from private.cashier_invoice_postings p
       join private.cashier_service_worklines w on w.invoice_id=p.invoice_id and w.booking_id=new.id
       where p.request_id=current_setting('app.sabiha_cashier_walk_in_request',true)::uuid
         and p.actor_id=auth.uid() and p.branch_id=new.branch_id
         and p.creator_xid=txid_current() and p.payload->>'service_start' is null
         and w.branch_id=new.branch_id and w.creator_xid=txid_current()
     ) then
     new.booking_source:='cashier_walk_in';
     return new;
   end if;
   raise exception 'Walk-in booking context is not verified' using errcode='42501';
 end if;
 if new.booking_source<>'scheduled' then
   raise exception 'Only the authorized cashier can create Walk-in service work' using errcode='42501';
 end if;
 v_start:=new.booking_date+new.booking_time;v_end:=v_start+make_interval(mins=>new.duration_minutes); $new$;
  if position(old in d)=0 then raise exception 'Booking schedule validation changed; Walk-in guard not applied'; end if;
  d:=replace(d,old,replacement);
  execute d;
end;
$$;

-- Preserve the current reviewed issuance pipeline. A NULL start is accepted
-- only as an owner-enabled Walk-in and only while this cashier has an open
-- same-branch shift. The server assigns the service time; client time is never
-- accepted for this mode. The request payload records the mode, so exact
-- retries return the same invoice and cannot create a second work unit.
do $$
declare d text; old text; replacement text;
begin
  d:=pg_get_functiondef('private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'::regprocedure);
  old:=$old$if p_start is null or not isfinite(p_start)or p_start<=clock_timestamp()or current_quote->>'staff_configuration_complete'<>'true'then raise exception 'Future service start and configured service workers required'using errcode='22023';end if;$old$;
  replacement:=$new$if current_quote->>'staff_configuration_complete'<>'true' then
  raise exception 'Configured service workers required' using errcode='22023';
 end if;
 if p_start is null then
  if not exists(select 1 from public.business_branches x where x.branch_id=p_branch
       and x.is_active and not x.temporarily_closed and x.cashier_walk_in_services_enabled)
    or not exists(select 1 from public.business_cashier_shifts s where s.branch_id=p_branch
       and s.cashier_id=actor and s.status='open') then
    raise exception 'Cashier Walk-in service sales are disabled or require an open cashier shift' using errcode='42501';
  end if;
  p_start:=transaction_timestamp();
  perform set_config('app.sabiha_cashier_walk_in_request',p_request::text,true);
 else
  if not isfinite(p_start) or p_start<=clock_timestamp() then
    raise exception 'Future service appointment required' using errcode='22023';
  end if;
 end if;$new$;
  if position(old in d)=0 then raise exception 'Cashier service start validation changed; Walk-in time guard not applied'; end if;
  d:=replace(d,old,replacement);
  old:=$old$insert into public.business_invoices(invoice_id,order_id,plate_number,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by,commission_model)$old$;
  replacement:=$new$if payload->>'service_start' is null then
  perform set_config('app.sabiha_cashier_walk_in_request','',true);
 end if;
 insert into public.business_invoices(invoice_id,order_id,plate_number,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by,commission_model)$new$;
  if position(old in d)=0 then raise exception 'Cashier invoice snapshot insertion changed; Walk-in context cleanup not applied'; end if;
  d:=replace(d,old,replacement);
  execute d;
end;
$$;

-- Add the explicit direct-sale command to the atomic cash path. It still calls
-- the same issuer and collection functions, so PIN, branch, shift, amount,
-- duplicate-request, ledger, tax snapshot, stock, loyalty and commission
-- checks remain authoritative on the server.
create or replace function private.cashier_checkout_draft_with_cash(
  p_issue_request uuid,p_payment_request uuid,p_issue_mode text,p_branch uuid,
  p_draft uuid,p_expected_draft_version integer,p_expected_binding_version integer,
  p_shift uuid,p_collection_amount numeric,p_cash_tendered numeric,
  p_service_start timestamptz,p_reservation uuid,p_consent uuid,p_visit_group uuid
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid;issuance jsonb;collection jsonb;invoice_id text;
begin
 actor:=private.cashier_cart_actor(p_branch);
 if p_issue_request is null or p_payment_request is null or p_issue_request=p_payment_request
   or p_branch is null or p_draft is null or p_shift is null or p_collection_amount is null
   or p_cash_tendered is null or p_collection_amount<=0 or p_cash_tendered<p_collection_amount
   or round(p_collection_amount,2)<>p_collection_amount or round(p_cash_tendered,2)<>p_cash_tendered
   or p_issue_mode not in('product','service','walk_in_service','points','visits') then
   raise exception 'Valid cash checkout confirmation required' using errcode='22023';
 end if;
 if p_issue_mode='walk_in_service' and (p_service_start is not null or p_reservation is not null
      or p_consent is not null or p_visit_group is not null) then
   raise exception 'Walk-in service uses server time and cannot contain booking or reward approval fields' using errcode='22023';
 end if;
 case p_issue_mode
  when 'product' then issuance:=private.issue_cashier_invoice(p_issue_request,p_branch,p_draft,p_expected_draft_version,p_expected_binding_version);
  when 'service' then
   if p_service_start is null then raise exception 'Future service appointment required' using errcode='22023';end if;
   issuance:=private.issue_cashier_mixed_invoice(p_issue_request,p_branch,p_draft,p_expected_draft_version,p_expected_binding_version,p_service_start);
  when 'walk_in_service' then
   issuance:=private.issue_cashier_mixed_invoice(p_issue_request,p_branch,p_draft,p_expected_draft_version,p_expected_binding_version,null);
  when 'points' then
   if p_service_start is null or p_reservation is null or p_consent is null then raise exception 'Reviewed points approval required' using errcode='22023';end if;
   issuance:=private.issue_cashier_points_invoice(p_issue_request,p_branch,p_reservation,p_consent,p_service_start);
  when 'visits' then
   if p_service_start is null or p_visit_group is null or p_consent is null then raise exception 'Reviewed visit approval required' using errcode='22023';end if;
   issuance:=private.issue_cashier_visit_invoice(p_issue_request,p_branch,p_visit_group,p_consent,p_service_start);
 end case;
 if issuance->>'issued' is distinct from 'true' or nullif(issuance->>'invoice_id','') is null then
  raise exception 'Cashier invoice issuance was not confirmed' using errcode='55000';end if;
 invoice_id:=issuance->>'invoice_id';
 collection:=private.record_cashier_installment(p_payment_request,p_shift,invoice_id,'cash',p_collection_amount,p_cash_tendered,null,null,false,null);
 if collection->>'invoice_id' is distinct from invoice_id or collection->>'payment_id' is distinct from p_payment_request::text
   or collection->>'cash_collection_recorded' is distinct from 'true' or collection->>'payment_gateway_invoked' is distinct from 'false' then
  raise exception 'Cashier cash collection result did not match the request' using errcode='55000';end if;
 return jsonb_build_object('kind','cashier_draft_cash_checkout_v1','issued',true,'invoice_id',invoice_id,
  'invoice_number',issuance->>'invoice_number','payment_id',collection->>'payment_id','sale_recorded',collection->'sale_recorded',
  'payment_status',collection->'payment_status','cash_tendered',collection->'cash_tendered',
  'collected_amount',collection->'amount','change_given',collection->'change_given',
  'remaining_amount',collection->'remaining_amount','payment_gateway_invoked',false);
end
$$;

create or replace function public.cashier_checkout_draft_with_cash(
  p_issue_request uuid,p_payment_request uuid,p_issue_mode text,p_branch uuid,
  p_draft uuid,p_expected_draft_version integer,p_expected_binding_version integer,
  p_shift uuid,p_collection_amount numeric,p_cash_tendered numeric,
  p_service_start timestamptz,p_reservation uuid,p_consent uuid,p_visit_group uuid
) returns jsonb language sql volatile security definer set search_path=pg_catalog as $$
 select private.cashier_checkout_draft_with_cash($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14)
$$;
revoke all on function private.cashier_checkout_draft_with_cash(uuid,uuid,text,uuid,uuid,integer,integer,uuid,numeric,numeric,timestamptz,uuid,uuid,uuid) from public,anon,authenticated,service_role;
revoke all on function public.cashier_checkout_draft_with_cash(uuid,uuid,text,uuid,uuid,integer,integer,uuid,numeric,numeric,timestamptz,uuid,uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.cashier_checkout_draft_with_cash(uuid,uuid,text,uuid,uuid,integer,integer,uuid,numeric,numeric,timestamptz,uuid,uuid,uuid) to authenticated;

create or replace function private.get_cashier_checkout_state_with_actor_capabilities(p_branch uuid,p_draft uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid;current_shift uuid;own_open_shift_count integer;state jsonb;walk_in_enabled boolean;
begin
 actor:=private.cashier_cart_actor(p_branch);
 state:=private.get_cashier_checkout_state(p_branch,p_draft);
 select count(*)::integer into own_open_shift_count from public.business_cashier_shifts s
  where s.branch_id=p_branch and s.cashier_id=actor and s.status='open';
 if own_open_shift_count=1 then
  select s.shift_id into current_shift from public.business_cashier_shifts s
   where s.branch_id=p_branch and s.cashier_id=actor and s.status='open' order by s.opened_at desc,s.shift_id limit 1;
 end if;
 select coalesce(b.cashier_walk_in_services_enabled,false) into walk_in_enabled from public.business_branches b where b.branch_id=p_branch;
 return state||jsonb_build_object('current_shift_id',current_shift,'can_collect',current_shift is not null,
  'cashier_walk_in_services_enabled',coalesce(walk_in_enabled,false),
  'collection_block_reason',case when own_open_shift_count=0 then 'open_shift_required'
   when own_open_shift_count>1 then 'multiple_open_shifts_for_employee' else null end);
end
$$;
revoke all on function private.get_cashier_checkout_state_with_actor_capabilities(uuid,uuid) from public,anon,service_role;
grant execute on function private.get_cashier_checkout_state_with_actor_capabilities(uuid,uuid) to authenticated;

notify pgrst,'reload schema';
commit;
