-- Count gross simulated stock movements and their explicit reversals together.
-- Excluding voided sales while still counting their return overstated available stock.
create or replace function private.get_qa_pos_simulation_report(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid; rows jsonb; chart jsonb; commission jsonb; stock jsonb; loyalty jsonb; reversals jsonb;
begin
  if p_branch<>'cdfebc95-f914-46a7-af66-25feb5e472ee'::uuid then raise exception 'QA simulation branch only' using errcode='42501';end if;
  actor:=private.require_owner_tax_branch(p_branch);
  select coalesce(jsonb_agg(jsonb_build_object('simulation_id',s.simulation_id,'reference',s.simulation_reference,
    'state',s.state,'version',s.version,'subtotal',s.subtotal,'discount',s.discount,'total',s.total,'snapshot',s.snapshot,
    'test_customer',case when c.customer_id is null then null else jsonb_build_object('customer_id',c.customer_id,
      'full_name',c.full_name,'test_lookup',c.test_lookup,'identity_verified',c.identity_verified,'redeem_allowed',false) end,
    'created_at',s.created_at,'updated_at',s.updated_at) order by s.created_at desc),'[]'::jsonb)
    into rows from private.qa_pos_simulation_sales s
    left join private.qa_pos_simulation_customer_links l on l.simulation_id=s.simulation_id
    left join private.qa_pos_simulation_customers c on c.customer_id=l.customer_id
    where s.branch_id=p_branch and s.actor_id=actor;
  select coalesce(jsonb_agg(jsonb_build_object('day',d.sale_day,'sales',d.amount) order by d.sale_day),'[]'::jsonb)
    into chart from (select (s.simulated_paid_at at time zone 'Africa/Cairo')::date sale_day,sum(s.total) amount
      from private.qa_pos_simulation_sales s where s.branch_id=p_branch and s.actor_id=actor and s.state='paid_simulated' group by 1)d;
  select coalesce(jsonb_agg(jsonb_build_object('worker_id',x.worker_id,'worker_name',x.worker_name_snapshot,
      'amount',x.amount,'service_count',x.service_count) order by x.worker_name_snapshot),'[]'::jsonb)
    into commission from (select c.worker_id,c.worker_name_snapshot,sum(c.amount) amount,
      count(distinct c.simulation_id||':'||c.line_id) service_count
      from private.qa_pos_simulation_commissions c join private.qa_pos_simulation_sales s using(simulation_id)
      where s.branch_id=p_branch and s.actor_id=actor and s.state='paid_simulated'
      group by c.worker_id,c.worker_name_snapshot)x;
  select coalesce(jsonb_agg(jsonb_build_object('item_id',b.item_id,'opening_units',b.initial_quantity,
      'sold_units',coalesce(q.sold,0),'returned_units',coalesce(z.returned,0),
      'current_simulated_units',b.initial_quantity-coalesce(q.sold,0)+coalesce(z.returned,0),
      'fixture_label',b.fixture_label) order by b.item_id),'[]'::jsonb)
    into stock from private.qa_pos_simulation_inventory_baselines b
    left join lateral(select -sum(i.quantity_delta) sold from private.qa_pos_simulation_inventory i
      join private.qa_pos_simulation_sales s using(simulation_id) where i.item_id=b.item_id and s.branch_id=p_branch
      and s.actor_id=actor and s.state in ('paid_simulated','void')) q on true
    left join lateral(select sum(r.quantity_delta) returned from private.qa_pos_simulation_inventory_reversals r
      join private.qa_pos_simulation_sales s using(simulation_id) where r.item_id=b.item_id and s.branch_id=p_branch
      and s.actor_id=actor) z on true;
  select coalesce(jsonb_agg(jsonb_build_object('customer_id',x.customer_id,'full_name',x.full_name,
      'test_lookup',x.test_lookup,'identity_verified',x.identity_verified,'points_balance',x.points_balance,
      'redeem_allowed',x.identity_verified) order by x.full_name),'[]'::jsonb)
    into loyalty from (select c.customer_id,c.full_name,c.test_lookup,c.identity_verified,
      coalesce(sum(e.points_delta),0)::integer points_balance from private.qa_pos_simulation_customers c
      left join private.qa_pos_simulation_loyalty_events e using(customer_id)
      where c.branch_id=p_branch and c.actor_id=actor group by c.customer_id,c.full_name,c.test_lookup,c.identity_verified)x;
  select coalesce(jsonb_agg(jsonb_build_object('reference',s.simulation_reference,'state',s.state,
      'inventory_reversals',coalesce((select sum(r.quantity_delta) from private.qa_pos_simulation_inventory_reversals r where r.simulation_id=s.simulation_id),0),
      'commission_reversals',coalesce((select sum(c.amount) from private.qa_pos_simulation_commission_reversals c where c.simulation_id=s.simulation_id),0),
      'points_reversed',coalesce((select -sum(e.points_delta) from private.qa_pos_simulation_loyalty_events e where e.simulation_id=s.simulation_id and e.event_type='void_reversal'),0))
      order by s.updated_at desc),'[]'::jsonb) into reversals from private.qa_pos_simulation_sales s
    where s.branch_id=p_branch and s.actor_id=actor and s.state='void';
  return jsonb_build_object('qa_simulation_only',true,'real_sales_unchanged',true,'real_inventory_unchanged',true,
    'real_payments_unchanged',true,'sales',(select coalesce(sum(total),0) from private.qa_pos_simulation_sales where branch_id=p_branch and actor_id=actor and state='paid_simulated'),
    'discounts',(select coalesce(sum(discount),0) from private.qa_pos_simulation_sales where branch_id=p_branch and actor_id=actor and state='paid_simulated'),
    'count',(select count(*) from private.qa_pos_simulation_sales where branch_id=p_branch and actor_id=actor and state='paid_simulated'),
    'rows',rows,'chart',chart,'commissions',commission,'inventory',stock,'loyalty',loyalty,'reversals',reversals,
    'loyalty_test_rule','QA only: one point per 10 EGP paid; redemption blocked unless identity is verified');
end$$;
