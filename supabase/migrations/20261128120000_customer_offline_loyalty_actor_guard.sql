begin;

-- Customer-owned preference/token rows must not be reachable by prepared
-- employee identities, for which Auth provisioning has also created a
-- customers row. Keep the existing permissive self/audience policies and
-- compose these narrow role checks as restrictive policies.
create policy customer_actor_marketing_preferences_guard
  on public.customer_marketing_preferences as restrictive
  for all to authenticated
  using (private.is_current_customer_actor())
  with check (private.is_current_customer_actor());

create policy push_device_audience_identity_guard
  on public.push_device_tokens as restrictive
  for all to authenticated
  using (
    (audience = 'customer' and (select private.is_current_customer_actor()))
    or (audience = 'staff' and exists (
      select 1 from public.staff_profiles s
      where s.user_id = (select auth.uid()) and s.is_active
    ))
  )
  with check (
    (audience = 'customer' and (select private.is_current_customer_actor()))
    or (audience = 'staff' and exists (
      select 1 from public.staff_profiles s
      where s.user_id = (select auth.uid()) and s.is_active
    ))
  );

create policy customer_actor_coupon_redemption_guard
  on public.business_coupon_redemptions as restrictive
  for select to authenticated
  using (
    (customer_id = (select auth.uid()) and (select private.is_current_customer_actor()))
    or (select private.active_staff_role()) = 'owner'
  );

-- Coupon previews and product-ad interactions are customer APIs. They were
-- SECURITY DEFINER and validated only that Auth existed; reject staff before
-- examining a targeted coupon/ad or returning/replaying a result.
do $$
declare
  target regprocedure;
  definition text;
  rewritten text;
begin
  foreach target in array array[
    'public.preview_customer_coupon(text,jsonb)'::regprocedure,
    'public.claim_customer_product_ad()'::regprocedure,
    'public.record_customer_product_ad_event(uuid,text)'::regprocedure,
    'public.place_customer_ad_product_order(uuid,uuid,text)'::regprocedure
  ] loop
    definition := pg_get_functiondef(target);
    if position('private.require_current_customer_actor()' in definition) > 0 then
      continue;
    end if;
    rewritten := regexp_replace(
      definition,
      '[[:<:]]begin[[:>:]][[:space:]]+',
      'begin perform private.require_current_customer_actor(); ',
      'i'
    );
    if rewritten = definition then
      raise exception 'Could not add current-customer guard to %', target;
    end if;
    execute rewritten;
  end loop;
end;
$$;

-- Close the same provisioning-row fallback in customer booking quotes, wallet
-- reads and service reviews. These routines perform their own current-user
-- ownership checks, but SECURITY DEFINER bypasses the customer-row RLS guard.
do $$
declare
  target regprocedure;
  definition text;
  rewritten text;
begin
  foreach target in array array[
    'private.get_service_reward_options(uuid,uuid)'::regprocedure,
    'private.quote_service_reward(uuid,uuid,uuid,uuid,date,time,uuid,uuid,text)'::regprocedure,
    'private.get_my_reward_wallet()'::regprocedure,
    'private.get_customer_vehicle_class_options()'::regprocedure,
    'private.get_customer_service_price_options(uuid,uuid)'::regprocedure,
    'private.save_service_review(uuid,uuid,integer,text)'::regprocedure,
    'private.product_fulfillment_quote(jsonb,text,uuid,text)'::regprocedure,
    'private.list_my_marketing_notifications()'::regprocedure,
    'private.mark_my_marketing_notification_read(uuid)'::regprocedure,
    'public.record_marketing_open(uuid)'::regprocedure,
    'public.get_customer_booking_service_addon_quote(uuid)'::regprocedure,
    'public.accept_customer_booking_service_addon(uuid,text)'::regprocedure,
    'public.list_customer_booking_service_addon_quotes(text)'::regprocedure,
    'private.accept_customer_booking_tax_quote(uuid,text,text)'::regprocedure
  ] loop
    definition := pg_get_functiondef(target);
    if position('private.require_current_customer_actor()' in definition) > 0 then
      continue;
    end if;
    rewritten := regexp_replace(
      definition,
      '[[:<:]]begin[[:>:]][[:space:]]+',
      'begin perform private.require_current_customer_actor(); ',
      'i'
    );
    if rewritten = definition then
      raise exception 'Could not add current-customer guard to %', target;
    end if;
    execute rewritten;
  end loop;
end;
$$;

-- Booking invoice terms have an intentional employee/manager branch. Tighten
-- only the customer branch so a former customer who is now staff cannot use
-- that branch to accept customer terms or advertise points redemption.
do $$
declare
  target regprocedure := 'private.get_booking_invoice_terms(text)'::regprocedure;
  definition text;
  rewritten text;
  old_expr text := $old$customer_access:=o.customer_id=auth.uid();$old$;
  new_expr text := $new$customer_access:=private.is_current_customer_actor() and o.customer_id=auth.uid();$new$;
begin
  definition := pg_get_functiondef(target);
  if position('private.is_current_customer_actor() and o.customer_id=auth.uid()' in definition) = 0 then
    rewritten := replace(definition,old_expr,new_expr);
    if rewritten = definition then
      raise exception 'Customer ownership branch missing from booking invoice terms';
    end if;
    execute rewritten;
  end if;
end;
$$;

-- The shared in-app inbox also serves the owner pool. Preserve that route for
-- owners, but customer-recipient inbox access requires a pure customer actor;
-- employees/managers must not fall through because Auth created a customer row.
do $$
declare
  target regprocedure := 'private.app_inbox_actor()'::regprocedure;
  definition text;
  rewritten text;
  replacement text := $replacement$if actor is null or sid is null then raise exception 'Inbox unavailable'using errcode='42501';end if;
 if private.active_staff_role() is distinct from 'owner' and not private.is_current_customer_actor() then
   raise exception 'Inbox unavailable' using errcode='42501';
 end if;$replacement$;
begin
  definition := pg_get_functiondef(target);
  if position('private.is_current_customer_actor()' in definition) = 0 then
    rewritten := regexp_replace(
      definition,
      'if[[:space:]]+actor is null or sid is null then raise exception ''Inbox unavailable''[[:space:]]*using errcode=''42501'';[[:space:]]*end if;',
      replacement,
      'i'
    );
    if rewritten = definition then
      raise exception 'Could not add customer/owner boundary to app inbox actor';
    end if;
    execute rewritten;
  end if;
end;
$$;

-- Offline-profile points display and reward-consent routes are still customer
-- routes. Auth provisioning also creates customer rows for prepared staff, so
-- checking only that row (or active staff role) is not sufficient.
do $$
declare
  target regprocedure;
  definition text;
  rewritten text;
begin
  foreach target in array array[
    'private.require_offline_financial_customer()'::regprocedure,
    'private.accept_my_offline_mixed_points_read_scope(uuid,jsonb)'::regprocedure,
    'private.revoke_my_offline_mixed_points_read_scope(uuid,uuid)'::regprocedure,
    'private.get_my_mixed_points_earnings()'::regprocedure
  ] loop
    definition := pg_get_functiondef(target);
    if position('private.require_current_customer_actor()' in definition) > 0 then
      continue;
    end if;
    rewritten := regexp_replace(
      definition,
      '[[:<:]]begin[[:>:]][[:space:]]+',
      'begin perform private.require_current_customer_actor(); ',
      'i'
    );
    if rewritten = definition then
      raise exception 'Could not add current-customer guard to %', target;
    end if;
    execute rewritten;
  end loop;
end;
$$;

commit;
