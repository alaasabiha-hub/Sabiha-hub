begin;

-- Fulfillment management is an explicit capability, not an implication of
-- the Manager role. Staff assigned as couriers retain only the courier flow.
create or replace function private.can_manage_branch_fulfillment(p_branch uuid)
returns boolean
language sql
stable
security definer
set search_path=pg_catalog
as $$
  select auth.uid() is not null
     and p_branch is not null
     and private.has_live_invoice_session()
     and exists (
       select 1 from public.business_branches b
        where b.branch_id=p_branch and b.is_active
     )
     and (
       exists (
         select 1 from public.staff_profiles s
          where s.user_id=auth.uid() and s.is_active and s.role='owner'
       )
       or exists (
         select 1 from public.staff_profiles s
         join public.staff_branch_access a on a.user_id=s.user_id
          where s.user_id=auth.uid() and s.is_active and s.role='manager'
            and s.permissions->>'booking_management'='true'
            and a.branch_id=p_branch
       )
     );
$$;
revoke all on function private.can_manage_branch_fulfillment(uuid)
  from public,anon,authenticated,service_role;
grant execute on function private.can_manage_branch_fulfillment(uuid)
  to authenticated;

create or replace function private.fulfillment_assignment_staff(p_branch uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path=pg_catalog
as $$
declare v_role text:=private.active_staff_role(); v_result jsonb;
begin
  if auth.uid() is null or v_role is null or v_role not in ('owner','manager') then
    raise exception 'Owner or branch manager required' using errcode='42501';
  end if;
  if p_branch is null or not exists(
      select 1 from public.business_branches b where b.branch_id=p_branch and b.is_active
  ) then
    raise exception 'Branch not found' using errcode='22023';
  end if;
  if v_role='manager' and not coalesce(private.can_access_branch(p_branch),false) then
    raise exception 'Branch access denied' using errcode='42501';
  end if;
  if not coalesce(private.can_manage_branch_fulfillment(p_branch),false) then
    raise exception 'Booking management permission required' using errcode='42501';
  end if;
  if not exists (
      select 1 from public.business_order_fulfillments f
       where f.branch_id=p_branch
  ) then
    raise exception 'No fulfillment order is available in this branch' using errcode='42501';
  end if;

  select coalesce(jsonb_agg(
      jsonb_build_object('user_id',s.user_id,'full_name',s.full_name)
      order by s.full_name,s.user_id
    ),'[]'::jsonb)
    into v_result
    from public.staff_profiles s
    join public.staff_branch_access a on a.user_id=s.user_id and a.branch_id=p_branch
   where s.is_active and s.role in ('employee','manager')
     and private.operational_worker_is_eligible(s.user_id,p_branch);

  return v_result;
end;
$$;
revoke all on function private.fulfillment_assignment_staff(uuid)
  from public,anon,authenticated,service_role;
grant execute on function private.fulfillment_assignment_staff(uuid)
  to authenticated;

create or replace function public.fulfillment_assignment_staff(p_branch uuid)
returns jsonb
language sql
security invoker
set search_path=pg_catalog
as $$ select private.fulfillment_assignment_staff(p_branch); $$;
revoke all on function public.fulfillment_assignment_staff(uuid)
  from public,anon;
grant execute on function public.fulfillment_assignment_staff(uuid)
  to authenticated;

drop policy if exists "Authorized fulfillment read"
  on public.business_order_fulfillments;
create policy "Authorized fulfillment read"
  on public.business_order_fulfillments for select to authenticated
  using (
    customer_id=(select auth.uid())
    or (select private.can_manage_branch_fulfillment(branch_id))
    or (
      courier_id=(select auth.uid())
      and (select private.active_staff_role()) in ('employee','manager')
    )
  );

create or replace function public.guard_staff_assignment()
returns trigger
language plpgsql
security definer
set search_path=pg_catalog
as $$
begin
  if tg_op='UPDATE'
     and (new.assigned_staff_ids is distinct from old.assigned_staff_ids
          or new.assigned_workers is distinct from old.assigned_workers)
     and coalesce(auth.role(),'') not in ('service_role','postgres')
     and not coalesce(private.can_manage_branch_fulfillment(new.branch_id),false) then
    raise exception 'Booking management permission required' using errcode='42501';
  end if;

  if exists (
      select 1 from unnest(new.assigned_staff_ids) id
       where not private.operational_worker_is_eligible(id,new.branch_id)
  ) then
    raise exception 'Assignments require active staff in this branch';
  end if;

  if cardinality(new.assigned_staff_ids)=0
     and jsonb_array_length(new.assigned_workers)>0
     and (tg_op='INSERT' or new.assigned_workers is distinct from old.assigned_workers) then
    select coalesce(array_agg(sp.user_id order by sp.user_id),'{}'::uuid[])
      into new.assigned_staff_ids
      from public.staff_profiles sp
     where sp.is_active
       and new.assigned_workers @> jsonb_build_array(sp.full_name)
       and (select count(*) from public.staff_profiles other
             where other.is_active and other.full_name=sp.full_name)=1;
  end if;
  return new;
end;
$$;
revoke all on function public.guard_staff_assignment()
  from public,anon,authenticated;

create or replace function private.update_product_fulfillment(
  p_order uuid,p_expected text,p_status text,p_courier uuid
)
returns jsonb
language plpgsql
security definer
set search_path=pg_catalog
as $$
declare
  f public.business_order_fulfillments%rowtype;
  v_role text:=private.active_staff_role();
  v_manager boolean;
  v_assigned_courier boolean;
  v_number text;
begin
  if auth.uid() is null or not private.has_live_invoice_session() then
    raise exception 'Current authenticated session required' using errcode='42501';
  end if;
  select * into strict f
    from public.business_order_fulfillments
   where order_id=p_order for update;
  v_manager:=coalesce(private.can_manage_branch_fulfillment(f.branch_id),false);
  v_assigned_courier:=v_role in ('employee','manager') and f.courier_id=auth.uid();

  if v_role is not null and not coalesce(private.can_access_branch(f.branch_id),false) then
    raise exception 'Branch access denied' using errcode='42501';
  end if;
  if not v_manager and not v_assigned_courier
     and not (f.customer_id=auth.uid() and p_status='cancelled'
              and f.status in ('new','confirmed')) then
    raise exception 'Fulfillment access denied' using errcode='42501';
  end if;
  if p_courier is distinct from f.courier_id then
    if not v_manager then
      raise exception 'Booking management permission required' using errcode='42501';
    end if;
    if p_courier is not null and not exists (
        select 1 from public.staff_profiles s
        join public.staff_branch_access a on a.user_id=s.user_id
         where s.user_id=p_courier and s.is_active
           and s.role in ('employee','manager') and a.branch_id=f.branch_id
           and private.operational_worker_is_eligible(s.user_id,f.branch_id)
    ) then
      raise exception 'Active courier account required' using errcode='42501';
    end if;
  end if;
  if p_status is null or p_status not in
     ('new','confirmed','preparing','out_for_delivery','delivered','cancelled') then
    raise exception 'Invalid fulfillment status';
  end if;
  if f.status<>p_expected then raise exception 'Order changed; refresh first'; end if;
  if p_status<>f.status then
    if not (
      (f.status='new' and p_status in ('confirmed','cancelled')) or
      (f.status='confirmed' and p_status in ('preparing','cancelled')) or
      (f.status='preparing' and (p_status='cancelled' or
        (f.fulfillment_method='delivery' and p_status='out_for_delivery') or
        (f.fulfillment_method='pickup' and p_status='delivered'))) or
      (f.status='out_for_delivery' and p_status in ('delivered','cancelled'))
    ) then raise exception 'Invalid fulfillment transition'; end if;
    if not v_manager and f.customer_id<>auth.uid() and not (
      v_assigned_courier and (
        (f.status='confirmed' and p_status='preparing') or
        (f.status='preparing' and p_status in ('out_for_delivery','delivered')) or
        (f.status='out_for_delivery' and p_status='delivered')
      )
    ) then raise exception 'Courier may only progress assigned delivery'; end if;
  end if;
  if p_status='out_for_delivery' and p_courier is null then
    raise exception 'Assign a courier before dispatch';
  end if;
  if f.status in ('delivered','cancelled') and p_courier is distinct from f.courier_id then
    raise exception 'Terminal order is immutable';
  end if;

  update public.business_order_fulfillments
     set status=p_status,courier_id=p_courier,updated_at=now()
   where order_id=p_order;
  update public.business_orders
     set assigned_staff_ids=case
           when p_courier is distinct from f.courier_id
             then array_remove(assigned_staff_ids,f.courier_id)||
               case when p_courier is null then '{}'::uuid[] else array[p_courier] end
           else assigned_staff_ids end,
         status=case p_status
           when 'new' then 'received' when 'confirmed' then 'received'
           when 'preparing' then 'in_progress' when 'out_for_delivery' then 'completed'
           else p_status end,
         updated_at=now()
   where order_id=p_order returning order_number into v_number;
  if p_status<>f.status then
    insert into public.customer_order_notifications(customer_id,order_id,status)
    values(f.customer_id,p_order,p_status) on conflict(order_id,status) do nothing;
  end if;
  if p_status='delivered' then
    insert into public.business_invoices(
      invoice_id,order_id,service_name,total,discount,sale_type,payment_method,created_by
    ) values(
      'FULFILL-'||p_order::text,p_order,'طلب منتجات '||v_number,
      f.total,f.discount,'product','cash_on_receipt','fulfillment'
    ) on conflict(invoice_id) do nothing;
  end if;
  return jsonb_build_object('order_id',p_order,'status',p_status);
end;
$$;
revoke all on function private.update_product_fulfillment(uuid,text,text,uuid)
  from public,anon;
grant execute on function private.update_product_fulfillment(uuid,text,text,uuid)
  to authenticated;

create or replace function public.update_product_fulfillment(
  p_order uuid,p_expected text,p_status text,p_courier uuid default null
)
returns jsonb
language sql
security invoker
set search_path=pg_catalog
as $$ select private.update_product_fulfillment(p_order,p_expected,p_status,p_courier); $$;
revoke all on function public.update_product_fulfillment(uuid,text,text,uuid)
  from public,anon;
grant execute on function public.update_product_fulfillment(uuid,text,text,uuid)
  to authenticated;

notify pgrst,'reload schema';
commit;
