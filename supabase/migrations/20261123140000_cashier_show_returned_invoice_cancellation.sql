begin;

-- Reflect the newly supported cancellation state in the cashier work reader.
-- Keep the button hidden unless the same live owner/explicit-permission/PIN
-- check used by the canonical cancellation command passes.
do $$
declare d text; old_fragment text; new_fragment text;
begin
 select pg_get_functiondef('private.get_cashier_checkout_state(uuid,uuid)'::regprocedure) into d;
 old_fragment := $old$return jsonb_set(state,'{invoice}',inv,false);$old$;
 new_fragment := $new$if private.cashier_invoice_installments_fully_returned(v_invoice_id)
    and (case when exists(select 1 from private.cashier_pin_branch_policy where branch_id=p_branch and pin_required)
      then private.cashier_pin_has_permission(p_branch,'cancel')
      else private.active_staff_role()='owner' or exists(select 1 from public.staff_profiles where user_id=auth.uid() and is_active and permissions->>'cancel'='true') end) then
    state:=jsonb_set(state,'{work}',coalesce((select jsonb_agg(case when item->>'status' in('received','in_progress','quality_check')
      then item||jsonb_build_object('can_cancel',true,'can_cancel_unpaid',false,'unpaid_cancellation_blocked_by_collected_payment',false)
      else item end) from jsonb_array_elements(coalesce(state->'work','[]'::jsonb)) item),'[]'::jsonb),false);
  end if;
  return jsonb_set(state,'{invoice}',inv,false);$new$;
 if position(old_fragment in d)=0 then raise exception 'Cashier checkout reader return fragment changed'; end if;
 d:=replace(d,old_fragment,new_fragment);
 execute d;
end$$;

commit;
