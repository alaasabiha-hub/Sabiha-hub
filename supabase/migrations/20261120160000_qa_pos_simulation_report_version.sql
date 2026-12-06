begin;

create or replace function private.get_qa_pos_simulation_report(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid; rows jsonb; chart jsonb; commission jsonb; stock jsonb;
begin
  if p_branch <> 'cdfebc95-f914-46a7-af66-25feb5e472ee'::uuid then
    raise exception 'QA simulation branch only' using errcode='42501';
  end if;
  actor:=private.require_owner_tax_branch(p_branch);
  select coalesce(jsonb_agg(jsonb_build_object(
    'simulation_id',s.simulation_id,'reference',s.simulation_reference,
    'state',s.state,'version',s.version,'subtotal',s.subtotal,'discount',s.discount,
    'total',s.total,'snapshot',s.snapshot,'created_at',s.created_at,'updated_at',s.updated_at
  ) order by s.created_at desc),'[]'::jsonb)
    into rows from private.qa_pos_simulation_sales s
    where s.branch_id=p_branch and s.actor_id=actor;
  select coalesce(jsonb_agg(jsonb_build_object('day',d.sale_day,'sales',d.amount)
      order by d.sale_day),'[]'::jsonb)
    into chart from (
      select (s.simulated_paid_at at time zone 'Africa/Cairo')::date as sale_day,
        sum(s.total) amount from private.qa_pos_simulation_sales s
      where s.branch_id=p_branch and s.actor_id=actor and s.state='paid_simulated'
      group by 1
    ) d;
  select coalesce(jsonb_agg(jsonb_build_object('worker_id',c.worker_id,
      'worker_name',c.worker_name_snapshot,'amount',c.amount,'service_count',c.service_count)
      order by c.worker_name_snapshot),'[]'::jsonb)
    into commission from (
      select c.worker_id,c.worker_name_snapshot,sum(c.amount) amount,
        count(distinct c.simulation_id||':'||c.line_id) service_count
      from private.qa_pos_simulation_commissions c
      join private.qa_pos_simulation_sales s using(simulation_id)
      where s.branch_id=p_branch and s.actor_id=actor and s.state='paid_simulated'
      group by c.worker_id,c.worker_name_snapshot
    ) c;
  select coalesce(jsonb_agg(jsonb_build_object('item_id',i.item_id,
      'simulated_units_sold',i.units_sold) order by i.item_id),'[]'::jsonb)
    into stock from (
      select i.item_id,-sum(i.quantity_delta) units_sold
      from private.qa_pos_simulation_inventory i
      join private.qa_pos_simulation_sales s using(simulation_id)
      where s.branch_id=p_branch and s.actor_id=actor and s.state='paid_simulated'
      group by i.item_id
    ) i;
  return jsonb_build_object('qa_simulation_only',true,'real_sales_unchanged',true,
    'real_inventory_unchanged',true,'real_payments_unchanged',true,
    'sales',(select coalesce(sum(total),0) from private.qa_pos_simulation_sales
      where branch_id=p_branch and actor_id=actor and state='paid_simulated'),
    'discounts',(select coalesce(sum(discount),0) from private.qa_pos_simulation_sales
      where branch_id=p_branch and actor_id=actor and state='paid_simulated'),
    'count',(select count(*) from private.qa_pos_simulation_sales
      where branch_id=p_branch and actor_id=actor and state='paid_simulated'),
    'rows',rows,'chart',chart,'commissions',commission,'inventory',stock);
end$$;

create or replace function public.get_qa_pos_simulation_report(p_branch uuid) returns jsonb
language sql stable security invoker set search_path=pg_catalog as $$
  select private.get_qa_pos_simulation_report(p_branch)
$$;
revoke all on function private.get_qa_pos_simulation_report(uuid),
  public.get_qa_pos_simulation_report(uuid) from public,anon,authenticated,service_role;
grant execute on function private.get_qa_pos_simulation_report(uuid),
  public.get_qa_pos_simulation_report(uuid) to authenticated;
notify pgrst,'reload schema';
commit;
