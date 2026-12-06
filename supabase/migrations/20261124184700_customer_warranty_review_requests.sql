-- Warranty requests are service-review cases, not a promise of coverage.
-- No warranty period or coverage policy is inferred here; an owner/branch manager reviews each case.
create table public.customer_warranty_requests (
  warranty_request_id uuid primary key default gen_random_uuid(),
  reference text not null unique,
  request_id uuid not null,
  customer_id uuid not null references public.customers(id),
  booking_id uuid not null references public.bookings(id),
  invoice_id text not null references public.business_invoices(invoice_id),
  branch_id uuid not null references public.business_branches(branch_id),
  details text not null check (length(trim(details)) between 10 and 3000),
  status text not null default 'submitted' check (status in ('submitted','under_review','awaiting_customer','approved','declined','resolved','closed')),
  assigned_to uuid references public.staff_profiles(user_id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(customer_id,request_id),
  unique(customer_id,booking_id)
);
create index customer_warranty_branch_status_idx on public.customer_warranty_requests(branch_id,status,created_at desc);
create index customer_warranty_customer_idx on public.customer_warranty_requests(customer_id,created_at desc);

create table public.customer_warranty_request_events (
  event_id uuid primary key default gen_random_uuid(),
  warranty_request_id uuid not null references public.customer_warranty_requests(warranty_request_id),
  actor_id uuid not null references auth.users(id),
  status text not null check (status in ('submitted','under_review','awaiting_customer','approved','declined','resolved','closed')),
  note text not null check (length(trim(note)) between 5 and 2000),
  is_internal boolean not null default false,
  created_at timestamptz not null default now()
);
create index customer_warranty_events_timeline_idx on public.customer_warranty_request_events(warranty_request_id,created_at);

alter table public.customer_warranty_requests enable row level security;
alter table public.customer_warranty_request_events enable row level security;
revoke all on public.customer_warranty_requests,public.customer_warranty_request_events from anon,authenticated;
grant select on public.customer_warranty_requests,public.customer_warranty_request_events to authenticated;
grant all on public.customer_warranty_requests,public.customer_warranty_request_events to service_role;
create policy "Customer and authorized branch managers read warranty requests" on public.customer_warranty_requests
  for select to authenticated using (
    customer_id=(select auth.uid()) or
    ((select private.active_staff_role()) in ('owner','manager') and (select private.can_access_branch(branch_id)))
  );
create policy "Customer and authorized branch managers read warranty events" on public.customer_warranty_request_events
  for select to authenticated using (
    exists(select 1 from public.customer_warranty_requests w where w.warranty_request_id=customer_warranty_request_events.warranty_request_id and (
      (w.customer_id=(select auth.uid()) and not customer_warranty_request_events.is_internal) or
      ((select private.active_staff_role()) in ('owner','manager') and (select private.can_access_branch(w.branch_id)))
    ))
  );

create function private.create_customer_warranty_request(p_request uuid,p_booking uuid,p_details text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare b public.bookings%rowtype; w public.customer_warranty_requests%rowtype; v_invoice text; v_branch uuid; v_id uuid:=gen_random_uuid(); v_reference text;
begin
  if auth.uid() is null or not exists(select 1 from public.customers where id=auth.uid()) then raise exception 'Customer authentication required'; end if;
  if p_request is null or p_booking is null or length(trim(coalesce(p_details,''))) not between 10 and 3000 then raise exception 'Completed service and request details required'; end if;
  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||p_request::text,0));
  select * into w from public.customer_warranty_requests where customer_id=auth.uid() and request_id=p_request;
  if found then
    if w.booking_id is distinct from p_booking or w.details<>trim(p_details) then raise exception 'Request id already used for different warranty details'; end if;
    return jsonb_build_object('warranty_request_id',w.warranty_request_id,'reference',w.reference,'status',w.status);
  end if;
  select * into b from public.bookings where id=p_booking and customer_id=auth.uid() and status='completed';
  if not found then raise exception 'Only your completed service can be submitted for warranty review'; end if;
  select i.invoice_id into v_invoice
    from public.business_orders o join public.business_invoices i on i.order_id=o.order_id
   where o.booking_id=b.id and o.order_type='service' and o.branch_id=b.branch_id and i.status='active'
   order by i.issued_at desc,i.invoice_id desc limit 1;
  if v_invoice is null then raise exception 'An active service receipt is required for review'; end if;
  select * into w from public.customer_warranty_requests where customer_id=auth.uid() and booking_id=p_booking;
  if found then
    if w.details<>trim(p_details) then raise exception 'A review request already exists for this completed service'; end if;
    return jsonb_build_object('warranty_request_id',w.warranty_request_id,'reference',w.reference,'status',w.status);
  end if;
  if (select count(*) from public.customer_warranty_requests where customer_id=auth.uid() and created_at>now()-interval '1 day')>=10 then raise exception 'Daily request limit reached'; end if;
  v_reference:='WR-'||upper(replace(v_id::text,'-',''));
  insert into public.customer_warranty_requests(warranty_request_id,reference,request_id,customer_id,booking_id,invoice_id,branch_id,details)
  values(v_id,v_reference,p_request,auth.uid(),b.id,v_invoice,b.branch_id,trim(p_details));
  insert into public.customer_warranty_request_events(warranty_request_id,actor_id,status,note,is_internal)
  values(v_id,auth.uid(),'submitted','تم استلام طلب مراجعة الضمان. الاستلام لا يعني اعتماد التغطية.',false);
  return jsonb_build_object('warranty_request_id',v_id,'reference',v_reference,'status','submitted','invoice_id',v_invoice,'coverage_decided',false);
end; $$;
revoke all on function private.create_customer_warranty_request(uuid,uuid,text) from public,anon,authenticated;
grant execute on function private.create_customer_warranty_request(uuid,uuid,text) to authenticated;
create function public.create_customer_warranty_request(p_request uuid,p_booking uuid,p_details text)
returns jsonb language sql security invoker set search_path=pg_catalog as $$ select private.create_customer_warranty_request(p_request,p_booking,p_details); $$;
revoke all on function public.create_customer_warranty_request(uuid,uuid,text) from public,anon;
grant execute on function public.create_customer_warranty_request(uuid,uuid,text) to authenticated;

create function private.update_customer_warranty_request(p_request uuid,p_expected_status text,p_status text,p_note text,p_internal boolean default false,p_assigned uuid default null)
returns void language plpgsql security definer set search_path=pg_catalog as $$
declare w public.customer_warranty_requests%rowtype; r text;
begin
  r:=private.active_staff_role();
  if auth.uid() is null or r not in ('owner','manager') then raise exception 'Owner or manager review required'; end if;
  select * into strict w from public.customer_warranty_requests where warranty_request_id=p_request for update;
  if r='manager' and not private.can_access_branch(w.branch_id) then raise exception 'Branch access denied'; end if;
  if w.status<>p_expected_status then raise exception 'Request changed; refresh before updating'; end if;
  if p_status not in ('under_review','awaiting_customer','approved','declined','resolved','closed') or length(trim(coalesce(p_note,''))) not between 5 and 2000 then raise exception 'Valid decision and case note required'; end if;
  if not ((w.status='submitted' and p_status='under_review') or
          (w.status='under_review' and p_status in ('awaiting_customer','approved','declined')) or
          (w.status='awaiting_customer' and p_status in ('under_review','approved','declined')) or
          (w.status='approved' and p_status='resolved') or
          (w.status='resolved' and p_status='closed')) then raise exception 'Invalid warranty review transition'; end if;
  if p_assigned is not null and not exists(select 1 from public.staff_profiles s join public.staff_branch_access a on a.user_id=s.user_id where s.user_id=p_assigned and s.is_active and a.branch_id=w.branch_id) then raise exception 'Active branch staff required'; end if;
  update public.customer_warranty_requests set status=p_status,assigned_to=coalesce(p_assigned,assigned_to),updated_at=now() where warranty_request_id=p_request;
  insert into public.customer_warranty_request_events(warranty_request_id,actor_id,status,note,is_internal)
  values(p_request,auth.uid(),p_status,trim(p_note),coalesce(p_internal,false));
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,reason,after_data)
  values(auth.uid()::text,auth.uid(),'warranty_review_status','customer_warranty_requests',p_request::text,trim(p_note),jsonb_build_object('status',p_status,'branch_id',w.branch_id,'customer_id',w.customer_id));
end; $$;
revoke all on function private.update_customer_warranty_request(uuid,text,text,text,boolean,uuid) from public,anon,authenticated;
grant execute on function private.update_customer_warranty_request(uuid,text,text,text,boolean,uuid) to authenticated;
create function public.update_customer_warranty_request(p_request uuid,p_expected_status text,p_status text,p_note text,p_internal boolean default false,p_assigned uuid default null)
returns void language sql security invoker set search_path=pg_catalog as $$ select private.update_customer_warranty_request(p_request,p_expected_status,p_status,p_note,p_internal,p_assigned); $$;
revoke all on function public.update_customer_warranty_request(uuid,text,text,text,boolean,uuid) from public,anon;
grant execute on function public.update_customer_warranty_request(uuid,text,text,text,boolean,uuid) to authenticated;
notify pgrst,'reload schema';
