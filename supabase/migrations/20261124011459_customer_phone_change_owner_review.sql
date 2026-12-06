begin;

-- Email reauthentication authorizes a request, but is not proof that the
-- customer controls the proposed telephone number. Only an owner-reviewed,
-- in-person control check can change the contact number; customer identity,
-- receipt-link records and loyalty history remain keyed to the same account.
create table private.customer_phone_change_requests (
  request_id uuid primary key,
  customer_id uuid not null references public.customers(id),
  previous_phone text not null,
  requested_phone text not null check (requested_phone ~ '^\+[1-9][0-9]{7,14}$'),
  email_hash bytea not null,
  email_confirmed_at timestamptz not null,
  requested_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null,
  status text not null default 'pending'
    check (status in ('pending','approved','rejected')),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  evidence_type text,
  review_reason text,
  result jsonb
);
create unique index customer_phone_change_one_pending_per_customer
  on private.customer_phone_change_requests(customer_id) where status='pending';
create unique index customer_phone_change_one_pending_per_number
  on private.customer_phone_change_requests(requested_phone) where status='pending';
create index customer_phone_change_owner_queue
  on private.customer_phone_change_requests(requested_at desc) where status='pending';

create table private.customer_phone_change_audit (
  event_id uuid primary key default gen_random_uuid(),
  request_id uuid not null references private.customer_phone_change_requests(request_id),
  actor_id uuid not null references auth.users(id),
  action text not null check (action in ('requested','approved','rejected')),
  reason text,
  evidence_type text,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.customer_phone_change_requests enable row level security;
alter table private.customer_phone_change_audit enable row level security;
revoke all on private.customer_phone_change_requests, private.customer_phone_change_audit
  from public, anon, authenticated, service_role;

create function private.request_customer_phone_change(p_request uuid,p_new_phone text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); u auth.users; current_phone text; prior private.customer_phone_change_requests; result jsonb;
begin
 if actor is null then raise exception 'Customer authentication required' using errcode='42501'; end if;
 if p_request is null or p_new_phone is null or p_new_phone !~ '^\+[1-9][0-9]{7,14}$' then
   raise exception 'Request ID and international phone required' using errcode='22023';
 end if;
 perform pg_advisory_xact_lock(hashtextextended('customer-phone-change:'||actor::text,0));
 select * into prior from private.customer_phone_change_requests where request_id=p_request;
 if found then
   if prior.customer_id<>actor or prior.requested_phone<>p_new_phone then
     raise exception 'Request ID reused with different data' using errcode='22023';
   end if;
   return prior.result;
 end if;
 select * into u from auth.users where id=actor for share;
 if not found or u.email is null or u.email_confirmed_at is null or u.deleted_at is not null
    or (u.banned_until is not null and u.banned_until>clock_timestamp())
    or u.last_sign_in_at is null or u.last_sign_in_at<clock_timestamp()-interval '10 minutes' then
   raise exception 'Recent reauthentication and confirmed email required' using errcode='42501';
 end if;
 select c.phone into current_phone from public.customers c where c.id=actor for update;
 if not found then raise exception 'Customer profile not found' using errcode='42501'; end if;
 if p_new_phone=current_phone then raise exception 'Phone number is unchanged' using errcode='22023'; end if;
 if exists(select 1 from public.customers c where c.phone=p_new_phone and c.id<>actor) then
   raise exception 'Phone number is already in use' using errcode='23505';
 end if;
 if exists(select 1 from private.customer_phone_change_requests r
           where r.customer_id=actor and r.status='pending') then
   raise exception 'Resolve the existing phone-change request first' using errcode='55000';
 end if;
 if exists(select 1 from private.customer_phone_change_requests r
           where r.requested_phone=p_new_phone and r.status='pending') then
   raise exception 'A request for this number is already pending' using errcode='55000';
 end if;
 result:=jsonb_build_object('request_id',p_request,'status','pending_owner_review',
   'phone_changed',false,'email_proves_phone_ownership',false);
 insert into private.customer_phone_change_requests(request_id,customer_id,previous_phone,
   requested_phone,email_hash,email_confirmed_at,expires_at,result)
 values(p_request,actor,current_phone,p_new_phone,
   extensions.digest(lower(trim(u.email)),'sha256'),u.email_confirmed_at,
   clock_timestamp()+interval '7 days',result);
 insert into private.customer_phone_change_audit(request_id,actor_id,action,reason)
 values(p_request,actor,'requested','Customer reauthenticated; owner review required to confirm contact control.');
 return result;
end$$;

create function private.list_customer_phone_change_requests()
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
begin
 if private.active_staff_role() is distinct from 'owner' then
   raise exception 'Active owner required' using errcode='42501';
 end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
   'request_id',r.request_id,'customer_id',r.customer_id,'customer_name',c.full_name,
   'previous_phone',r.previous_phone,'requested_phone',r.requested_phone,
   'email',u.email,'email_confirmed',u.email_confirmed_at=r.email_confirmed_at,
   'expires_at',r.expires_at,'requested_at',r.requested_at,'status',r.status)
   order by r.requested_at desc)
   from private.customer_phone_change_requests r
   join public.customers c on c.id=r.customer_id
   join auth.users u on u.id=r.customer_id
   where r.status='pending' and r.expires_at>clock_timestamp()),'[]'::jsonb);
end$$;

create function private.decide_customer_phone_change(
 p_request uuid,p_decision text,p_evidence_type text,p_reason text
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r private.customer_phone_change_requests; u auth.users; v_result jsonb;
begin
 if private.active_staff_role() is distinct from 'owner' then
   raise exception 'Active owner required' using errcode='42501';
 end if;
 if p_request is null or p_decision not in ('approve','reject')
    or length(trim(coalesce(p_reason,''))) not between 10 and 500 then
   raise exception 'Decision and review reason required' using errcode='22023';
 end if;
 if p_decision='approve' and p_evidence_type is distinct from 'in_person_customer_control'
    then raise exception 'Independent in-person number-control review required' using errcode='22023'; end if;
 if p_decision='reject' and p_evidence_type is not null then
   raise exception 'Evidence is only recorded on approval' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(hashtextextended('customer-phone-review:'||p_request::text,0));
 select * into r from private.customer_phone_change_requests where request_id=p_request for update;
 if not found or r.status<>'pending' or r.expires_at<=clock_timestamp() then
   raise exception 'Pending request unavailable or expired' using errcode='55000';
 end if;
 select * into u from auth.users where id=r.customer_id for share;
 if u.email_confirmed_at is null or u.email_confirmed_at is distinct from r.email_confirmed_at
    or extensions.digest(lower(trim(u.email)),'sha256') is distinct from r.email_hash
    or u.deleted_at is not null or (u.banned_until is not null and u.banned_until>clock_timestamp()) then
   raise exception 'Customer account changed; submit a fresh request' using errcode='55000';
 end if;
 if p_decision='approve' then
   if exists(select 1 from public.customers c where c.phone=r.requested_phone and c.id<>r.customer_id) then
     raise exception 'Phone number became unavailable' using errcode='23505';
   end if;
   -- Email and reauthentication authorize this request only. The owner attests
   -- to an independent in-person check of control of the new number.
   update public.customers set phone=r.requested_phone where id=r.customer_id;
 end if;
 v_result:=jsonb_build_object('request_id',r.request_id,'status',p_decision,
   'phone_changed',p_decision='approve','phone_ownership_evidence',p_evidence_type);
 update private.customer_phone_change_requests set status=case when p_decision='approve' then 'approved' else 'rejected' end,reviewed_by=auth.uid(),
   reviewed_at=clock_timestamp(),evidence_type=p_evidence_type,review_reason=trim(p_reason),result=v_result
   where request_id=p_request;
 insert into private.customer_phone_change_audit(request_id,actor_id,action,reason,evidence_type)
 values(p_request,auth.uid(),case when p_decision='approve' then 'approved' else 'rejected' end,trim(p_reason),p_evidence_type);
 return v_result;
end$$;

revoke all on function private.request_customer_phone_change(uuid,text),
 private.list_customer_phone_change_requests(),
 private.decide_customer_phone_change(uuid,text,text,text) from public,anon,authenticated,service_role;
grant execute on function private.request_customer_phone_change(uuid,text),
 private.list_customer_phone_change_requests(),
 private.decide_customer_phone_change(uuid,text,text,text) to authenticated;

create function public.request_customer_phone_change(p_request uuid,p_new_phone text)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
 select private.request_customer_phone_change(p_request,p_new_phone) $$;
create function public.list_customer_phone_change_requests()
returns jsonb language sql security invoker set search_path=pg_catalog as $$
 select private.list_customer_phone_change_requests() $$;
create function public.decide_customer_phone_change(p_request uuid,p_decision text,p_evidence_type text,p_reason text)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
 select private.decide_customer_phone_change(p_request,p_decision,p_evidence_type,p_reason) $$;
revoke all on function public.request_customer_phone_change(uuid,text),
 public.list_customer_phone_change_requests(),
 public.decide_customer_phone_change(uuid,text,text,text) from public,anon,service_role;
grant execute on function public.request_customer_phone_change(uuid,text),
 public.list_customer_phone_change_requests(),
 public.decide_customer_phone_change(uuid,text,text,text) to authenticated;

notify pgrst,'reload schema';
commit;
