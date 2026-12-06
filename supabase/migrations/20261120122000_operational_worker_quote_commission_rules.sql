create or replace function private.cashier_worker_commission_estimate(
  p_worker uuid,p_branch uuid,p_item uuid,p_base numeric,p_crew integer
)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare base_rate numeric; rule private.operational_service_commission_rules; total numeric; amount numeric; effective_rate numeric;
begin
  base_rate:=private.cashier_worker_commission_rate(p_worker,p_branch);
  if base_rate is null then raise exception 'Actual active worker and EGP commission rule required' using errcode='22023';end if;
  if p_base is null or p_base<0 or p_crew is null or p_crew<1 then raise exception 'Valid commission estimate inputs required' using errcode='22023';end if;
  select * into rule from private.operational_service_commission_rules
    where branch_id=p_branch and item_id=p_item order by version desc limit 1;
  if found then
    total:=case when rule.mode='percentage' then round(p_base*rule.value/100,2) else round(rule.value,2) end;
    if total>p_base then raise exception 'Commission exceeds pre-discount service base' using errcode='22023';end if;
    amount:=round(total/p_crew,2);
    effective_rate:=case when p_base=0 then 0 else round(amount*p_crew*100/p_base,4) end;
  else
    effective_rate:=base_rate;
    amount:=round(p_base*base_rate/100/p_crew,2);
  end if;
  return jsonb_build_object('rate_percent',effective_rate,'amount',amount,'basis','before_discount');
end
$$;
revoke all on function private.cashier_worker_commission_estimate(uuid,uuid,uuid,numeric,integer) from public,anon,authenticated,service_role;

do $$
declare d text; old_fragment text; new_fragment text;
begin
  d:=pg_get_functiondef('private.quote_cashier_cart(uuid,jsonb,text,numeric)'::regprocedure);
  old_fragment:=$old$rate:=private.cashier_worker_commission_rate(sid,p_branch);
 if rate is null then raise exception 'Actual active worker and EGP commission rule required'using errcode='22023';end if;
 comm:=round(line_gross*rate/100/cardinality(staff),2);workers:=workers||jsonb_build_array(jsonb_build_object('staff_id',sid,'rate_percent',rate,'estimated_amount',comm));$old$;
  new_fragment:=$new$select (estimate->>'rate_percent')::numeric,(estimate->>'amount')::numeric into rate,comm
 from (select private.cashier_worker_commission_estimate(sid,p_branch,ci.item_id,line_gross,cardinality(staff)) estimate) q;
 workers:=workers||jsonb_build_array(jsonb_build_object('staff_id',sid,'rate_percent',rate,'estimated_amount',comm));$new$;
  if position(old_fragment in d)=0 then raise exception 'Quote commission section changed; inspect before applying operational rules';end if;
  execute replace(d,old_fragment,new_fragment);
end
$$;
