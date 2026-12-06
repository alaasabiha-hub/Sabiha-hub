begin;

-- A cashier can only discover fleet agreements for the exact branch and live
-- cashier identity. This is read-only context; it does not alter an invoice,
-- book a service, collect money, or assert vehicle ownership.
create function private.list_cashier_fleet_contract_options(p_branch uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; business_day date; options jsonb;
begin
 actor:=private.cashier_cart_actor(p_branch);
 business_day:=private.fleet_current_business_day(p_branch);
 select coalesce(jsonb_agg(jsonb_build_object(
   'party_id',p.party_id,
   'company_name',coalesce(nullif(p.terms->>'trading_name',''),p.terms->>'legal_name'),
   'activation_id',a.activation_id,
   'branch_id',a.branch_id,
   'effective_from',a.effective_from,
   'effective_to',a.effective_to,
   'billing_cycle',a.billing_cycle,
   'billing_interval_days',a.billing_interval_days,
   'payment_method',a.payment_method,
   'due_days',a.due_days,
   'credit_limit_egp',a.credit_limit_egp,
   'vehicles',coalesce((
      select jsonb_agg(jsonb_build_object(
        'vehicle_id',v.vehicle_id,
        'plate_number',v.terms->>'plate_number',
        'make',v.terms->>'make','model',v.terms->>'model',
        'year',v.terms->'year','color',v.terms->>'color',
        'fleet_reference',v.terms->>'fleet_reference') order by v.plate_key,v.vehicle_id)
      from private.fleet_vehicles v where v.party_id=p.party_id and not v.archived
   ),'[]'::jsonb),
   'service_rates',coalesce((
      select jsonb_agg(jsonb_build_object(
        'service_id',r.service_id,'name_ar',i.name,'name_en',i.name_en,
        'price_egp',r.price_egp,'discount_mode',r.discount_mode,
        'discount_value',r.discount_value,'payable_egp',r.payable_egp)
        order by i.name,i.item_id)
      from private.fleet_contract_service_rates r
      join public.business_catalog_items i on i.item_id=r.service_id
      where r.activation_id=a.activation_id and r.effective_from<=business_day
        and (r.effective_to is null or r.effective_to>=business_day)
        and i.branch_id=p_branch and i.is_active and i.item_type='service'
   ),'[]'::jsonb),
   'contract_status',private.fleet_contract_status_on(a.activation_id,business_day),
   'invoice_issue_ready',false,
   'credit_posting_ready',false
 ) order by coalesce(nullif(p.terms->>'trading_name',''),p.terms->>'legal_name'),a.activation_id),'[]'::jsonb)
 into options
 from private.fleet_contract_activations a
 join private.fleet_parties p on p.party_id=a.party_id
 where a.branch_id=p_branch and not p.archived
   and private.fleet_contract_status_on(a.activation_id,business_day)='active'
   and exists(select 1 from private.fleet_vehicles v where v.party_id=p.party_id and not v.archived)
   and exists(select 1 from private.fleet_contract_service_rates r join public.business_catalog_items i on i.item_id=r.service_id
      where r.activation_id=a.activation_id and r.effective_from<=business_day
        and (r.effective_to is null or r.effective_to>=business_day)
        and i.branch_id=p_branch and i.is_active and i.item_type='service');
 return jsonb_build_object('branch_id',p_branch,'business_day',business_day,
   'items',options,'read_only_context',true,
   'vehicle_binding_required',true,'invoice_issue_ready',false,
   'credit_posting_ready',false,'tax_configuration','use_branch_policy_at_invoice_time');
end $$;

create function public.list_cashier_fleet_contract_options(p_branch uuid)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
 select private.list_cashier_fleet_contract_options(p_branch)
$$;
revoke all on function private.list_cashier_fleet_contract_options(uuid),public.list_cashier_fleet_contract_options(uuid)
 from public,anon,authenticated,service_role;
grant execute on function public.list_cashier_fleet_contract_options(uuid) to authenticated;
grant execute on function private.list_cashier_fleet_contract_options(uuid) to authenticated;

notify pgrst,'reload schema';
commit;
