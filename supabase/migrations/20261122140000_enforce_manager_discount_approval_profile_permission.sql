begin;

-- Applied after the approval endpoint and roster exist. The independent
-- profile permission and active branch assignment remain required; Manager
-- role alone never grants approval authority.
do $$
declare d text; old_fragment text; new_fragment text;
begin
  d := pg_get_functiondef('public.cashier_pin_discount_approval_roster(uuid)'::regprocedure);
  old_fragment := $old$and coalesce((p.permissions->>'manager_discount_approval')::boolean,false));$old$;
  new_fragment := $new$and coalesce((p.permissions->>'manager_discount_approval')::boolean,false)
      and private.cashier_manager_discount_approval_enabled(w.worker_id,p_branch));$new$;
  if position(old_fragment in d)=0 then raise exception 'Approval roster filter changed; stop and review'; end if;
  execute replace(d,old_fragment,new_fragment);

  d := pg_get_functiondef('private.cashier_pin_issue_discount_approval(uuid,text,uuid,text,uuid,uuid,integer,jsonb,text,text,numeric,text,text)'::regprocedure);
  old_fragment := $old$or not coalesce((manager_pin.permissions->>'manager_discount_approval')::boolean,false)
     or not manager_pin.is_active then
    return jsonb_build_object('ok',false,'code','manager_not_authorized');$old$;
  new_fragment := $new$or not coalesce((manager_pin.permissions->>'manager_discount_approval')::boolean,false)
     or not private.cashier_manager_discount_approval_enabled(p_manager_worker,p_branch)
     or not manager_pin.is_active then
    return jsonb_build_object('ok',false,'code','manager_not_authorized');$new$;
  if position(old_fragment in d)=0 then raise exception 'Manager PIN authorization check changed; stop and review'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

notify pgrst,'reload schema';
commit;
