begin;

-- Replace the temporary fail-closed bank-transfer gate with a reviewed,
-- evidence-backed workflow. No sale/payment row is written until approval.
do $$
declare d text; old_gate text;
begin
 d:=pg_get_functiondef('private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'::regprocedure);
 old_gate:=$gate$if current_quote#>>'{fleet_contract_snapshot,payment_method}'='bank_transfer' then
 raise exception 'Company bank-transfer terms require owner-reviewed transfer evidence; no invoice or payment was issued' using errcode='55000';
end if;$gate$;
 if position(old_gate in d)>0 then d:=replace(d,old_gate,''); execute d;
 elsif position('Company bank-transfer terms require owner-reviewed transfer evidence' in d)>0 then
   raise exception 'Could not safely remove the temporary bank-transfer gate';
 end if;
end $$;

alter table public.business_payment_events drop constraint business_payment_events_method_check;
alter table public.business_payment_events add constraint business_payment_events_method_check
 check(method in('cash','electronic','card_terminal','mixed','bank_transfer'));
do $$declare d text; begin
 d:=pg_get_functiondef('private.fleet_contract_tender_method_allowed(text,text)'::regprocedure);
 -- The existing function has an explicit allow list. Add only the exact
 -- bank-transfer-to-bank-transfer pairing; it does not authorize cash/card.
 if position('when ''bank_transfer'' then p_tender_method=''bank_transfer''' in d)=0 then
  d:=replace(d,'when ''credit'' then p_tender_method in(''cash'',''card_terminal'')',
    E'when ''bank_transfer'' then p_tender_method=''bank_transfer''\n   when ''credit'' then p_tender_method in(''cash'',''card_terminal'')');
  if position('when ''bank_transfer'' then p_tender_method=''bank_transfer''' in d)=0 then
   raise exception 'Could not safely extend the fleet transfer tender policy'; end if;
  execute d;
 end if;
end $$;

create table private.fleet_bank_transfer_proofs(
 request_id uuid primary key,
 invoice_id text not null references public.business_invoices(invoice_id),
 branch_id uuid not null references public.business_branches(branch_id),
 submitter_id uuid not null references auth.users(id),
 bank_reference text not null check(length(trim(bank_reference)) between 3 and 120),
 amount numeric(14,2) not null check(amount>0 and round(amount,2)=amount),
 bucket_id text not null default 'fleet-transfer-proofs' check(bucket_id='fleet-transfer-proofs'),
 object_path text not null unique,
 state text not null check(state in('uploading','pending','approved','rejected','expired')),
 review_reason text,
 reviewer_id uuid references auth.users(id),
 payment_id uuid unique references public.business_payment_events(payment_id) deferrable initially deferred,
 result jsonb,
 created_xid bigint not null,
 transition_xid bigint not null,
 created_at timestamptz not null default clock_timestamp(),
 submitted_at timestamptz,
 reviewed_at timestamptz,
 check((state in('uploading','pending') and reviewer_id is null and payment_id is null and result is null)
    or (state='approved' and reviewer_id is not null and payment_id=request_id and result is not null and reviewed_at is not null)
    or (state='rejected' and reviewer_id is not null and payment_id is null and result is not null and reviewed_at is not null)
    or state='expired')
);
create unique index fleet_transfer_one_open_claim_per_invoice on private.fleet_bank_transfer_proofs(invoice_id)
 where state in('uploading','pending');
create unique index fleet_transfer_one_approval_per_invoice on private.fleet_bank_transfer_proofs(invoice_id)
 where state='approved';
create index fleet_transfer_proofs_branch_state_time on private.fleet_bank_transfer_proofs(branch_id,state,created_at desc);
alter table private.fleet_bank_transfer_proofs enable row level security;
revoke all on private.fleet_bank_transfer_proofs from public,anon,authenticated,service_role;

create function private.guard_fleet_bank_transfer_proof_transition()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
 if tg_op='DELETE' then raise exception 'Transfer evidence is retained for audit' using errcode='55000'; end if;
 if tg_op='INSERT' then
  if new.state<>'uploading' or new.created_xid<>txid_current() or new.transition_xid<>txid_current() or new.submitter_id<>auth.uid() then
   raise exception 'Only a scoped evidence upload request may be created' using errcode='42501'; end if;
  return new;
 end if;
 if old.request_id<>new.request_id or old.invoice_id<>new.invoice_id or old.branch_id<>new.branch_id
   or old.submitter_id<>new.submitter_id or old.bank_reference<>new.bank_reference or old.amount<>new.amount
   or old.bucket_id<>new.bucket_id or old.object_path<>new.object_path or old.created_xid<>new.created_xid
   or old.created_at<>new.created_at then
   raise exception 'Transfer evidence is immutable' using errcode='55000'; end if;
 if old.state='uploading' and new.state in('pending','expired') and new.transition_xid=txid_current()
   and new.reviewer_id is null and new.payment_id is null then return new; end if;
 if old.state='pending' and new.state in('approved','rejected') and new.reviewer_id=auth.uid()
   and new.reviewer_id is distinct from old.submitter_id and new.reviewed_at is not null
   and new.transition_xid=txid_current() and new.result is not null
   and ((new.state='approved' and new.payment_id=new.request_id) or (new.state='rejected' and new.payment_id is null)) then
   return new;
 end if;
 raise exception 'Invalid transfer evidence state transition' using errcode='55000';
end $$;
revoke all on function private.guard_fleet_bank_transfer_proof_transition() from public,anon,authenticated,service_role;
create trigger guard_fleet_bank_transfer_proof_transition before insert or update or delete
 on private.fleet_bank_transfer_proofs for each row execute function private.guard_fleet_bank_transfer_proof_transition();

create function private.guard_approved_bank_transfer_sale()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
 if new.method<>'bank_transfer' then return new; end if;
 if new.event_type<>'sale' or new.refund_part_id is not null or new.booking_service_return_id is not null
   or not exists(select 1 from private.fleet_bank_transfer_proofs p
     where p.request_id=new.payment_id and p.payment_id=new.payment_id and p.invoice_id=new.invoice_id
       and p.branch_id=(select branch_id from public.business_invoices where invoice_id=new.invoice_id)
       and p.reviewer_id=new.actor_id and p.state='approved' and p.amount=new.amount
       and p.transition_xid=txid_current() and p.reviewed_at is not null) then
   raise exception 'Owner-reviewed bank-transfer evidence is required' using errcode='42501';
 end if;
 return new;
end $$;
revoke all on function private.guard_approved_bank_transfer_sale() from public,anon,authenticated,service_role;
create trigger guard_approved_bank_transfer_sale before insert on public.business_payment_events
 for each row execute function private.guard_approved_bank_transfer_sale();

-- The private bucket is created only on hosted Supabase. PGlite intentionally
-- has no Storage service; database workflow tests still replay this migration.
do $$begin
 if to_regclass('storage.buckets') is not null then
  execute $q$insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
   values('fleet-transfer-proofs','fleet-transfer-proofs',false,8388608,array['application/pdf','image/jpeg','image/png'])
   on conflict(id) do update set public=false,file_size_limit=8388608,allowed_mime_types=excluded.allowed_mime_types$q$;
 end if;
end $$;

create function private.fleet_transfer_storage_upload_allowed(p_name text)
returns boolean language plpgsql stable security definer set search_path=pg_catalog as $$
declare b uuid; r uuid;
begin
 b:=split_part(p_name,'/',1)::uuid; r:=split_part(p_name,'/',2)::uuid;
 return split_part(p_name,'/',3) in('proof.pdf','proof.jpg','proof.jpeg','proof.png') and exists(
  select 1 from private.fleet_bank_transfer_proofs p where p.request_id=r and p.branch_id=b
   and p.submitter_id=auth.uid() and p.state='uploading' and p.created_xid<>0
   and private.can_manage_finance_branch(b,true));
exception when others then return false;
end $$;
create function private.fleet_transfer_storage_read_allowed(p_name text)
returns boolean language plpgsql stable security definer set search_path=pg_catalog as $$
declare b uuid; r uuid;
begin
 b:=split_part(p_name,'/',1)::uuid; r:=split_part(p_name,'/',2)::uuid;
 return split_part(p_name,'/',3) in('proof.pdf','proof.jpg','proof.jpeg','proof.png') and exists(
  select 1 from private.fleet_bank_transfer_proofs p where p.request_id=r and p.branch_id=b
   and p.state in('pending','approved','rejected') and private.can_manage_finance_branch(b,false));
exception when others then return false;
end $$;
revoke all on function private.fleet_transfer_storage_upload_allowed(text),private.fleet_transfer_storage_read_allowed(text) from public,anon,authenticated,service_role;
grant execute on function private.fleet_transfer_storage_upload_allowed(text),private.fleet_transfer_storage_read_allowed(text) to authenticated;
do $$begin
 if to_regclass('storage.objects') is not null then
  execute 'drop policy if exists fleet_transfer_proof_scoped_upload on storage.objects';
  execute 'drop policy if exists fleet_transfer_proof_scoped_read on storage.objects';
  execute $q$create policy fleet_transfer_proof_scoped_upload on storage.objects for insert to authenticated
   with check(bucket_id='fleet-transfer-proofs' and private.fleet_transfer_storage_upload_allowed(name))$q$;
  execute $q$create policy fleet_transfer_proof_scoped_read on storage.objects for select to authenticated
   using(bucket_id='fleet-transfer-proofs' and private.fleet_transfer_storage_read_allowed(name))$q$;
 end if;
end $$;

create function private.begin_fleet_bank_transfer_proof(p_request uuid,p_invoice text,p_reference text,p_amount numeric,p_extension text)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare i public.business_invoices; actor uuid; ext text; existing private.fleet_bank_transfer_proofs; shift_id uuid; due numeric; payload_value jsonb; path_value text;
begin
 actor:=auth.uid();
 if actor is null or p_request is null or p_invoice is null or length(trim(coalesce(p_reference,''))) not between 3 and 120
   or p_amount is null or p_amount<=0 or round(p_amount,2)<>p_amount or p_extension not in('pdf','jpg','jpeg','png') then
  raise exception 'Valid transfer reference, amount and evidence file are required' using errcode='22023'; end if;
 select * into i from public.business_invoices where invoice_id=p_invoice for update;
 if not found or i.fleet_party_id is null or i.fleet_contract_activation_id is null or i.status<>'active'
   or not coalesce(private.can_manage_finance_branch(i.branch_id,true),false) then
  raise exception 'Fleet invoice finance access required' using errcode='42501'; end if;
 if coalesce(i.fleet_terms_snapshot->>'payment_method','') not in('bank_transfer','credit')
   or exists(select 1 from public.business_payment_events e where e.invoice_id=i.invoice_id and e.event_type='sale')
   or exists(select 1 from private.cashier_invoice_payment_parts x where x.invoice_id=i.invoice_id) then
  raise exception 'Only an unpaid fleet invoice without prior installments accepts transfer evidence' using errcode='55000'; end if;
 due:=private.cashier_invoice_payable(i.invoice_id);
 if due<=0 or p_amount<>due then raise exception 'Transfer evidence must match the full unpaid invoice balance' using errcode='22023'; end if;
 if i.fleet_terms_snapshot->>'payment_method'='credit' and private.fleet_receivable_balance(i.invoice_id)<>due then
  raise exception 'Company receivable is not at its original full balance' using errcode='55000'; end if;
 payload_value:=jsonb_build_object('invoice_id',i.invoice_id,'reference',trim(p_reference),'amount',p_amount,'extension',p_extension);
 perform pg_advisory_xact_lock(hashtextextended('fleet-transfer-invoice:'||i.invoice_id,0));
 update private.fleet_bank_transfer_proofs set state='expired',transition_xid=txid_current()
  where invoice_id=i.invoice_id and state='uploading' and created_at<clock_timestamp()-interval '30 minutes';
 select * into existing from private.fleet_bank_transfer_proofs where request_id=p_request;
 if found then
  if existing.submitter_id<>actor or existing.invoice_id<>i.invoice_id or existing.bank_reference<>trim(p_reference)
    or existing.amount<>p_amount or existing.object_path<>i.branch_id::text||'/'||p_request::text||'/proof.'||p_extension then
   raise exception 'Transfer evidence request id was reused with different data' using errcode='22023'; end if;
  return jsonb_build_object('request_id',p_request,'object_path',existing.object_path,'bucket_id',existing.bucket_id,'state',existing.state,'idempotent_replay',true);
 end if;
 path_value:=i.branch_id::text||'/'||p_request::text||'/proof.'||p_extension;
 insert into private.fleet_bank_transfer_proofs(request_id,invoice_id,branch_id,submitter_id,bank_reference,amount,object_path,state,created_xid,transition_xid)
 values(p_request,i.invoice_id,i.branch_id,actor,trim(p_reference),p_amount,path_value,'uploading',txid_current(),txid_current());
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
 values(actor::text,actor,'fleet_bank_transfer_evidence_upload_started','fleet_bank_transfer_proofs',p_request::text,i.branch_id,
   jsonb_build_object('invoice_id',i.invoice_id,'amount',p_amount,'bank_reference_redacted',left(trim(p_reference),3)||'…'));
 return jsonb_build_object('request_id',p_request,'object_path',path_value,'bucket_id','fleet-transfer-proofs','state','uploading','idempotent_replay',false);
end $$;
revoke all on function private.begin_fleet_bank_transfer_proof(uuid,text,text,numeric,text) from public,anon,authenticated,service_role;
create function public.begin_fleet_bank_transfer_proof(p_request uuid,p_invoice text,p_reference text,p_amount numeric,p_extension text)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$select private.begin_fleet_bank_transfer_proof($1,$2,$3,$4,$5)$$;
revoke all on function public.begin_fleet_bank_transfer_proof(uuid,text,text,numeric,text) from public,anon;
grant execute on function private.begin_fleet_bank_transfer_proof(uuid,text,text,numeric,text),public.begin_fleet_bank_transfer_proof(uuid,text,text,numeric,text) to authenticated;

create function private.submit_fleet_bank_transfer_proof(p_request uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare p private.fleet_bank_transfer_proofs; actual_size bigint; mime text; result_value jsonb;
begin
 select * into p from private.fleet_bank_transfer_proofs where request_id=p_request for update;
 if not found or p.submitter_id<>auth.uid() or not coalesce(private.can_manage_finance_branch(p.branch_id,true),false) then
  raise exception 'Transfer evidence upload access required' using errcode='42501'; end if;
 if p.state='pending' then return jsonb_build_object('request_id',p.request_id,'state','pending','idempotent_replay',true); end if;
 if p.state<>'uploading' or p.created_at<clock_timestamp()-interval '30 minutes' then raise exception 'Transfer evidence upload expired or already reviewed' using errcode='55000'; end if;
 if to_regclass('storage.objects') is null then raise exception 'Private evidence storage is unavailable' using errcode='55000'; end if;
 execute 'select (metadata->>''size'')::bigint,metadata->>''mimetype'' from storage.objects where bucket_id=$1 and name=$2'
   into actual_size,mime using p.bucket_id,p.object_path;
 if actual_size is null or actual_size<1 or actual_size>8388608 or mime not in('application/pdf','image/jpeg','image/png') then
  raise exception 'Upload a non-empty PDF, JPG or PNG proof up to 8 MB' using errcode='22023'; end if;
 result_value:=jsonb_build_object('request_id',p.request_id,'invoice_id',p.invoice_id,'state','pending','amount',p.amount,
  'reference_redacted',left(p.bank_reference,3)||'…','object_path',p.object_path,'submitted_at',clock_timestamp(),'paid',false);
 update private.fleet_bank_transfer_proofs set state='pending',submitted_at=clock_timestamp(),result=result_value,transition_xid=txid_current()
  where request_id=p_request and state='uploading';
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
 values(auth.uid()::text,auth.uid(),'fleet_bank_transfer_evidence_submitted','fleet_bank_transfer_proofs',p_request::text,p.branch_id,result_value);
 return result_value||jsonb_build_object('idempotent_replay',false);
end $$;
revoke all on function private.submit_fleet_bank_transfer_proof(uuid) from public,anon,authenticated,service_role;
create function public.submit_fleet_bank_transfer_proof(p_request uuid)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$select private.submit_fleet_bank_transfer_proof($1)$$;
revoke all on function public.submit_fleet_bank_transfer_proof(uuid) from public,anon;
grant execute on function private.submit_fleet_bank_transfer_proof(uuid),public.submit_fleet_bank_transfer_proof(uuid) to authenticated;

create function private.list_fleet_bank_transfer_invoices(p_branch uuid default null,p_limit integer default 100)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare items jsonb;
begin
 if p_limit not between 1 and 250 then raise exception 'Bounded transfer invoice list required' using errcode='22023'; end if;
 if p_branch is not null and not coalesce(private.can_manage_finance_branch(p_branch,false),false) then raise exception 'Branch finance access required' using errcode='42501'; end if;
 select coalesce(jsonb_agg(x.row_value order by x.issued_at desc),'[]'::jsonb) into items from(
  select i.issued_at,jsonb_build_object('invoice_id',i.invoice_id,'invoice_number',coalesce(i.display_number,i.invoice_id),
   'branch_id',i.branch_id,'branch_name',b.name_en,'party_id',i.fleet_party_id,
   'company_name',coalesce(p.terms->>'trading_name',p.terms->>'legal_name'),'activation_id',i.fleet_contract_activation_id,
   'amount',private.cashier_invoice_payable(i.invoice_id),'payment_method',i.fleet_terms_snapshot->>'payment_method',
   'issued_at',i.issued_at,'state',coalesce((select case when f.state in('rejected','expired') or (f.state='uploading' and f.created_at<clock_timestamp()-interval '30 minutes') then 'unsubmitted' else f.state end
      from private.fleet_bank_transfer_proofs f where f.invoice_id=i.invoice_id order by f.created_at desc limit 1),'unsubmitted'),
   'request_id',(select case when f.state='pending' or (f.state='uploading' and f.created_at>=clock_timestamp()-interval '30 minutes') then f.request_id else null end
      from private.fleet_bank_transfer_proofs f where f.invoice_id=i.invoice_id order by f.created_at desc limit 1),
   'paid',exists(select 1 from public.business_payment_events e where e.invoice_id=i.invoice_id and e.event_type='sale'),
   'currency','EGP','can_submit',private.can_manage_finance_branch(i.branch_id,true)) row_value
   from public.business_invoices i join private.fleet_parties p on p.party_id=i.fleet_party_id
   join public.business_branches b on b.branch_id=i.branch_id
   where i.status='active' and i.fleet_party_id is not null and i.fleet_terms_snapshot->>'payment_method' in('bank_transfer','credit')
    and (p_branch is null or i.branch_id=p_branch) and private.can_manage_finance_branch(i.branch_id,false)
    and not exists(select 1 from public.business_payment_events e where e.invoice_id=i.invoice_id and e.event_type='sale')
    and not exists(select 1 from private.cashier_invoice_payment_parts x where x.invoice_id=i.invoice_id)
   order by i.issued_at desc limit p_limit
 ) x;
 return jsonb_build_object('items',items,'count',jsonb_array_length(items),'read_only',true,'branch_filter',p_branch);
end $$;
revoke all on function private.list_fleet_bank_transfer_invoices(uuid,integer) from public,anon,authenticated,service_role;
create function public.list_fleet_bank_transfer_invoices(p_branch uuid default null,p_limit integer default 100)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$select private.list_fleet_bank_transfer_invoices($1,$2)$$;
revoke all on function public.list_fleet_bank_transfer_invoices(uuid,integer) from public,anon;
grant execute on function private.list_fleet_bank_transfer_invoices(uuid,integer),public.list_fleet_bank_transfer_invoices(uuid,integer) to authenticated;

create function private.list_fleet_bank_transfer_proofs(p_branch uuid default null,p_state text default null,p_limit integer default 100)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare items jsonb;
begin
 if p_limit not between 1 and 250 or (p_state is not null and p_state not in('uploading','pending','approved','rejected','expired')) then raise exception 'Bounded transfer proof filter required' using errcode='22023'; end if;
 if p_branch is not null and not coalesce(private.can_manage_finance_branch(p_branch,false),false) then raise exception 'Branch finance access required' using errcode='42501'; end if;
 select coalesce(jsonb_agg(x.value order by (x.value->>'created_at')::timestamptz desc),'[]'::jsonb) into items from(
  select jsonb_build_object('request_id',f.request_id,'invoice_id',f.invoice_id,'branch_id',f.branch_id,
   'invoice_number',coalesce(i.display_number,i.invoice_id),'company_name',coalesce(p.terms->>'trading_name',p.terms->>'legal_name'),
   'bank_reference',f.bank_reference,'amount',f.amount,'state',f.state,'object_path',f.object_path,'bucket_id',f.bucket_id,
   'submitted_by',f.submitter_id,'reviewer_id',f.reviewer_id,'review_reason',f.review_reason,'created_at',f.created_at,
   'submitted_at',f.submitted_at,'reviewed_at',f.reviewed_at,'result',f.result,'payment_id',f.payment_id,
   'can_review',private.can_manage_finance_branch(f.branch_id,true)) value
  from private.fleet_bank_transfer_proofs f join public.business_invoices i using(invoice_id)
   join private.fleet_parties p on p.party_id=i.fleet_party_id
  where (p_branch is null or f.branch_id=p_branch) and (p_state is null or f.state=p_state)
   and private.can_manage_finance_branch(f.branch_id,false) order by f.created_at desc limit p_limit
 ) x;
 return jsonb_build_object('items',items,'count',jsonb_array_length(items),'read_only',true);
end $$;
revoke all on function private.list_fleet_bank_transfer_proofs(uuid,text,integer) from public,anon,authenticated,service_role;
create function public.list_fleet_bank_transfer_proofs(p_branch uuid default null,p_state text default null,p_limit integer default 100)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$select private.list_fleet_bank_transfer_proofs($1,$2,$3)$$;
revoke all on function public.list_fleet_bank_transfer_proofs(uuid,text,integer) from public,anon;
grant execute on function private.list_fleet_bank_transfer_proofs(uuid,text,integer),public.list_fleet_bank_transfer_proofs(uuid,text,integer) to authenticated;

create function private.review_fleet_bank_transfer_proof(p_request uuid,p_decision text,p_reason text)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare f private.fleet_bank_transfer_proofs; i public.business_invoices; actor uuid; shift_id uuid; due numeric; result_value jsonb; prior public.business_payment_events;
begin
 actor:=auth.uid();
 if actor is null or p_request is null or p_decision not in('approve','reject') or length(trim(coalesce(p_reason,''))) not between 5 and 500 then
  raise exception 'Reviewer decision and reason are required' using errcode='22023'; end if;
 select * into f from private.fleet_bank_transfer_proofs where request_id=p_request for update;
 if not found or not coalesce(private.can_manage_finance_branch(f.branch_id,true),false) then raise exception 'Transfer review permission required' using errcode='42501'; end if;
 select * into prior from public.business_payment_events where payment_id=p_request and event_type='sale';
 if found and f.state='approved' and prior.invoice_id=f.invoice_id and prior.method='bank_transfer' then
  if f.reviewer_id<>actor or f.review_reason<>trim(p_reason) or p_decision<>'approve' then raise exception 'Transfer approval was already recorded' using errcode='55000'; end if;
  return f.result||jsonb_build_object('idempotent_replay',true);
 end if;
 if f.state<>'pending' or f.submitter_id=actor then raise exception 'A different authorized reviewer must review a pending transfer proof' using errcode='42501'; end if;
 select * into i from public.business_invoices where invoice_id=f.invoice_id for update;
 if not found or i.status<>'active' or i.branch_id<>f.branch_id or not exists(select 1 from storage.objects o where o.bucket_id=f.bucket_id and o.name=f.object_path) then
  raise exception 'Active invoice and uploaded proof are required' using errcode='55000'; end if;
 if p_decision='reject' then
  result_value:=jsonb_build_object('request_id',f.request_id,'invoice_id',f.invoice_id,'state','rejected','paid',false,'reason',trim(p_reason));
  update private.fleet_bank_transfer_proofs set state='rejected',reviewer_id=actor,review_reason=trim(p_reason),reviewed_at=clock_timestamp(),result=result_value,transition_xid=txid_current()
   where request_id=p_request and state='pending';
 else
  if exists(select 1 from public.business_payment_events e where e.invoice_id=i.invoice_id and e.event_type='sale')
    or exists(select 1 from private.cashier_invoice_payment_parts x where x.invoice_id=i.invoice_id) then
   raise exception 'Invoice has a prior or concurrent settlement; review cannot approve this transfer' using errcode='55000'; end if;
  due:=private.cashier_invoice_payable(i.invoice_id);
  if due<>f.amount then raise exception 'Invoice balance changed after transfer submission' using errcode='55000'; end if;
  if i.fleet_terms_snapshot->>'payment_method' not in('bank_transfer','credit') then raise exception 'Invoice contract does not accept bank transfer settlement' using errcode='55000'; end if;
  if i.fleet_terms_snapshot->>'payment_method'='credit' and private.fleet_receivable_balance(i.invoice_id)<>due then raise exception 'Receivable balance changed after transfer submission' using errcode='55000'; end if;
  select s.shift_id into shift_id from private.cashier_invoice_postings cp
   join public.business_cashier_shifts s on s.cashier_id=cp.actor_id and s.branch_id=cp.branch_id
    and s.opened_at<=coalesce(i.issued_at,cp.created_at) and (s.closed_at is null or s.closed_at>=cp.created_at)
   where cp.invoice_id=i.invoice_id and cp.branch_id=i.branch_id order by s.opened_at desc limit 1;
  if shift_id is null then raise exception 'The original cashier shift could not be matched; invoice remains unpaid' using errcode='55000'; end if;
  result_value:=jsonb_build_object('request_id',f.request_id,'invoice_id',i.invoice_id,'amount',f.amount,
    'branch_id',i.branch_id,'state','approved','paid',true,'method','bank_transfer','approved_by',actor,
    'approved_at',clock_timestamp(),'shift_id',shift_id,'payment_gateway_invoked',false);
  update private.fleet_bank_transfer_proofs set state='approved',reviewer_id=actor,review_reason=trim(p_reason),
    payment_id=p_request,reviewed_at=clock_timestamp(),result=result_value,transition_xid=txid_current()
   where request_id=p_request and state='pending';
  if i.fleet_terms_snapshot->>'payment_method'='credit' then
   insert into private.fleet_receivable_events(request_id,invoice_id,party_id,activation_id,branch_id,actor_id,event_type,amount,payload,result,creator_xid)
   values(p_request,i.invoice_id,i.fleet_party_id,i.fleet_contract_activation_id,i.branch_id,actor,'settlement',f.amount,
    jsonb_build_object('method','bank_transfer','proof_request_id',p_request,'bank_reference',f.bank_reference),result_value,txid_current());
  end if;
  insert into public.business_payment_events(payment_id,shift_id,invoice_id,event_type,method,amount,actor_id)
   values(p_request,shift_id,i.invoice_id,'sale','bank_transfer',f.amount,actor);
 end if;
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,before_data,after_data)
 values(actor::text,actor,case when p_decision='approve' then 'fleet_bank_transfer_approved' else 'fleet_bank_transfer_rejected' end,
  'fleet_bank_transfer_proofs',p_request::text,f.branch_id,jsonb_build_object('state','pending','invoice_id',f.invoice_id,'amount',f.amount),
  result_value||jsonb_build_object('submitter_id',f.submitter_id,'review_reason',trim(p_reason),'reference_redacted',left(f.bank_reference,3)||'…'));
 return result_value||jsonb_build_object('idempotent_replay',false);
end $$;
revoke all on function private.review_fleet_bank_transfer_proof(uuid,text,text) from public,anon,authenticated,service_role;
create function public.review_fleet_bank_transfer_proof(p_request uuid,p_decision text,p_reason text)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$select private.review_fleet_bank_transfer_proof($1,$2,$3)$$;
revoke all on function public.review_fleet_bank_transfer_proof(uuid,text,text) from public,anon;
grant execute on function private.review_fleet_bank_transfer_proof(uuid,text,text),public.review_fleet_bank_transfer_proof(uuid,text,text) to authenticated;

-- Finance delegates may operate on their assigned branches. Contract creation
-- and activation stay owner-only; this only scopes billing/transfer work.
do $$declare d text;begin
 d:=pg_get_functiondef('private.list_fleet_receivables(uuid,uuid,text,integer)'::regprocedure);
 d:=replace(d,' perform private.fleet_contract_owner();','');
 d:=replace(d,'if p_branch is not null and not exists(select 1 from public.business_branches where branch_id=p_branch) then',
  'if p_branch is not null and (not exists(select 1 from public.business_branches where branch_id=p_branch) or not coalesce(private.can_manage_finance_branch(p_branch,false),false)) then');
 d:=replace(d,'where (p_party is null or c.party_id=p_party) and (c.balance>0 or c.settled>0)',
  'where private.can_manage_finance_branch(c.branch_id,false) and (p_party is null or c.party_id=p_party) and (c.balance>0 or c.settled>0)');
 execute d;
 d:=pg_get_functiondef('private.create_fleet_billing_statement(uuid,uuid,date,date,text)'::regprocedure);
 d:=replace(d,'actor:=private.fleet_contract_owner();','actor:=auth.uid();');
 d:=replace(d,'if not found then raise exception ''Active company contract required'' using errcode=''42501''; end if;',
  'if not found or actor is null or not coalesce(private.can_manage_finance_branch(a.branch_id,true),false) then raise exception ''Company billing finance permission required'' using errcode=''42501''; end if;');
 execute d;
 d:=pg_get_functiondef('private.get_fleet_billing_statement(uuid)'::regprocedure);
 d:=replace(d,' perform private.fleet_contract_owner();','');
 d:=replace(d,'if not found then raise exception ''Company statement unavailable'' using errcode=''42501''; end if;',
  'if not found or not coalesce(private.can_manage_finance_branch(cmd.branch_id,false),false) then raise exception ''Company statement unavailable'' using errcode=''42501''; end if;');
 execute d;
 d:=pg_get_functiondef('private.get_fleet_receivable_context()'::regprocedure);
 d:=replace(d,' perform private.fleet_contract_owner();','');
 d:=replace(d,'where b.is_active;','where b.is_active and private.can_manage_finance_branch(b.branch_id,false);');
 d:=replace(d,'where a.payment_method=''credit'' and private.fleet_contract_status_on',
  'where a.payment_method in(''credit'',''bank_transfer'') and private.can_manage_finance_branch(a.branch_id,false) and private.fleet_contract_status_on');
 execute d;
end$$;

-- Summary-only evidence for owner reporting and Sabiha AI. It never invents
-- profit or cash: transfer receivables and pending proofs are separately named.
create function private.fleet_receivable_ai_summary(p_branch uuid,p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare zone text; lo timestamptz; hi timestamptz; open_value numeric; overdue_value numeric; overdue_count bigint; pending_count bigint; pending_value numeric; utilization numeric;
begin
 if p_branch is null or p_from is null or p_to is null or p_to<p_from or p_to-p_from>366 or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
  raise exception 'Bounded branch finance access required' using errcode='42501'; end if;
 select time_zone into zone from public.business_branches where branch_id=p_branch;
 lo:=p_from::timestamp at time zone zone; hi:=(p_to+1)::timestamp at time zone zone;
 select coalesce(sum(x.balance),0),coalesce(sum(x.balance) filter(where x.due_on<private.fleet_current_business_day(p_branch)),0),
  count(*) filter(where x.balance>0 and x.due_on<private.fleet_current_business_day(p_branch))
 into open_value,overdue_value,overdue_count from(
  select e.invoice_id,min(e.due_on) due_on,sum(case when e.event_type='credit_charge' then e.amount else -e.amount end) balance
  from private.fleet_receivable_events e where e.branch_id=p_branch and e.created_at<hi group by e.invoice_id
 )x where x.balance>0;
 select count(*),coalesce(sum(f.amount),0) into pending_count,pending_value from private.fleet_bank_transfer_proofs f
  where f.branch_id=p_branch and f.state='pending' and f.submitted_at>=lo and f.submitted_at<hi;
 select case when sum(a.credit_limit_egp)>0 then round(100*sum(a.credit_limit_egp-greatest(0,a.credit_limit_egp-(select coalesce(sum(case when e.event_type='credit_charge' then e.amount else -e.amount end),0) from private.fleet_receivable_events e where e.activation_id=a.activation_id and e.branch_id=p_branch)))/sum(a.credit_limit_egp),2) end
 into utilization from private.fleet_contract_activations a where a.branch_id=p_branch and a.payment_method='credit' and a.effective_from<=p_to and (a.effective_to is null or a.effective_to>=p_from);
 return jsonb_build_object('open_contract_receivables_egp',open_value,'overdue_contract_receivables_egp',overdue_value,
  'overdue_invoice_count',overdue_count,'pending_transfer_review_count',pending_count,'pending_transfer_amount_egp',pending_value,
  'credit_limit_utilization_percent',utilization,'basis','ledger_as_of_period_end','is_profit',false,'is_cash_collected',false,
  'pending_transfers_are_unverified',true,'branch_id',p_branch,'from',p_from,'to',p_to);
end $$;
revoke all on function private.fleet_receivable_ai_summary(uuid,date,date) from public,anon,authenticated,service_role;
do $$
declare d text; old_marker text; new_marker text;
begin
 d:=pg_get_functiondef('private.owner_operational_assistant_analytics(uuid,date,date)'::regprocedure);
 old_marker:=$m$return jsonb_build_object('branch_id',p_branch,'scope','selected_active_branch',
    'from',p_from,'to',p_to,'currency','EGP','metrics',metrics,$m$;
 new_marker:=$m$return jsonb_build_object('branch_id',p_branch,'scope','selected_active_branch',
    'from',p_from,'to',p_to,'currency','EGP','metrics',metrics,
    'fleet_receivables',private.fleet_receivable_ai_summary(p_branch,p_from,p_to),$m$;
 if position(old_marker in d)=0 then raise exception 'Owner assistant return contract changed; refusing to skip fleet finance metrics'; end if;
 execute replace(d,old_marker,new_marker);
end $$;

notify pgrst,'reload schema';
commit;
