begin;

-- Fix the test-only simulation save RPC: PL/pgSQL's local class_code shadowed
-- private.business_service_vehicle_prices.class_code, causing PostgreSQL 42702.
create or replace function private.save_qa_pos_simulation(
  p_request uuid,p_simulation uuid,p_expected_version integer,p_branch uuid,
  p_action text,p_items jsonb default null,p_discount_percent numeric default 0
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; old private.qa_pos_simulation_sales; prior private.qa_pos_simulation_commands;
        payload jsonb; result jsonb; item jsonb; ci public.business_catalog_items; workers uuid[];
        line jsonb; lines jsonb:='[]'::jsonb; subtotal numeric:=0; discount_value numeric:=0;
        total_value numeric:=0; idx integer:=0; qty integer; unit_price numeric;
        v_class_code text; item_total numeric; ref text; branch jsonb; worker uuid;
        commission jsonb; base_value numeric; rate numeric; amount numeric;
begin
  if p_branch <> 'cdfebc95-f914-46a7-af66-25feb5e472ee'::uuid then
    raise exception 'QA simulation branch only' using errcode='42501';
  end if;
  actor := private.require_owner_tax_branch(p_branch);
  if p_request is null or p_simulation is null or p_expected_version is null
     or p_expected_version < 0 or p_action not in ('save','confirm_cash','void') then
    raise exception 'Valid simulation request required' using errcode='22023';
  end if;
  if (select registration_status from private.owner_tax_registration_status where branch_id=p_branch)
       is distinct from 'not_registered' then
    raise exception 'QA owner declaration must remain not registered' using errcode='55000';
  end if;
  if p_action='save' and (jsonb_typeof(p_items) is distinct from 'array'
     or jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>50
     or p_discount_percent is null or p_discount_percent<0 or p_discount_percent>100
     or p_discount_percent::text in ('NaN','Infinity','-Infinity')) then
    raise exception 'Valid simulation lines and discount required' using errcode='22023';
  end if;
  payload:=jsonb_build_object('simulation',p_simulation,'version',p_expected_version,
    'branch',p_branch,'action',p_action,'items',case when p_action='save' then p_items else null end,
    'discount_percent',case when p_action='save' then p_discount_percent else null end);
  perform pg_advisory_xact_lock(hashtextextended('qa-pos-simulation:'||p_request,0));
  select * into prior from private.qa_pos_simulation_commands where request_id=p_request;
  if found then
    if prior.actor_id<>actor or prior.simulation_id<>p_simulation or prior.payload<>payload then
      raise exception 'Immutable simulation request' using errcode='22023';
    end if;
    return prior.result;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('qa-pos-simulation-row:'||p_simulation,0));
  select * into old from private.qa_pos_simulation_sales where simulation_id=p_simulation for update;
  if old.simulation_id is not null and (old.actor_id<>actor or old.branch_id<>p_branch) then
    raise exception 'Simulation unavailable' using errcode='42501';
  end if;
  if coalesce(old.version,0)<>p_expected_version then
    raise exception 'Simulation version conflict' using errcode='40001';
  end if;
  if p_action='save' then
    if old.state is not null and old.state<>'open' then
      raise exception 'Only an open simulation can be edited' using errcode='55000';
    end if;
    for item in select value from jsonb_array_elements(p_items) loop
      idx:=idx+1;
      if jsonb_typeof(item) is distinct from 'object'
         or (select count(*) from jsonb_object_keys(item))<>4
         or not (item ?& array['item_id','quantity','vehicle_class_code','worker_ids'])
         or jsonb_typeof(item->'worker_ids') is distinct from 'array'
         or (item->>'quantity') !~ '^[1-9][0-9]{0,2}$' then
        raise exception 'Invalid simulation item' using errcode='22023';
      end if;
      select * into ci from public.business_catalog_items c
       where c.item_id=(item->>'item_id')::uuid and c.branch_id=p_branch
         and c.is_active and c.is_public
         and c.item_id in ('49f44701-d862-4dcd-a305-7833fed9bd3e'::uuid,
                           '1ff94497-fcd6-4364-a26f-cbe182e50ebe'::uuid);
      if not found then raise exception 'Only the two labeled QA catalog fixtures are allowed' using errcode='42501';end if;
      qty:=(item->>'quantity')::integer;
      v_class_code:=nullif(item->>'vehicle_class_code','');
      if ci.item_type='service' then
        if v_class_code not in ('sedan','suv') then raise exception 'Choose Sedan or SUV for each service' using errcode='22023';end if;
        select p.price into unit_price from private.business_service_vehicle_prices p
          where p.branch_id=p_branch and p.item_id=ci.item_id and p.class_code=v_class_code;
        if unit_price is null or unit_price<0 then raise exception 'Vehicle class price unavailable' using errcode='55000';end if;
      elsif ci.item_type='product' then
        if v_class_code is not null then raise exception 'Products do not use vehicle classes' using errcode='22023';end if;
        unit_price:=ci.price;
      else raise exception 'Unsupported QA fixture type' using errcode='22023';end if;
      select coalesce(array_agg(value::uuid order by value::uuid),'{}'::uuid[])
       into workers from jsonb_array_elements_text(item->'worker_ids');
      if cardinality(workers)<>(select count(distinct w) from unnest(workers) w)
         or (ci.item_type='product' and cardinality(workers)>0) then
        raise exception 'Invalid QA worker assignment' using errcode='22023';end if;
      foreach worker in array workers loop
        if not exists(select 1 from private.operational_workers w where w.worker_id=worker
          and w.branch_id=p_branch and w.is_active and w.is_test_fixture and w.linked_auth_user_id is null) then
          raise exception 'Only active no-login QA workers can be assigned' using errcode='42501';end if;
      end loop;
      if ci.item_type='service' and cardinality(workers)=0 then
        raise exception 'Assign a QA worker to each service line' using errcode='22023';end if;
      item_total:=round(unit_price*qty,2); subtotal:=subtotal+item_total;
      line:=jsonb_build_object('line_id',lpad(idx::text,4,'0'),'item_id',ci.item_id,
        'name',ci.name,'name_en',ci.name_en,'item_type',ci.item_type,'quantity',qty,
        'unit_price',unit_price,'subtotal',item_total,'vehicle_class_code',v_class_code,
        'worker_ids',to_jsonb(workers));
      if ci.item_type='service' then
        commission:='[]'::jsonb;
        foreach worker in array workers loop
          select private.cashier_worker_commission_estimate(worker,p_branch,ci.item_id,item_total,cardinality(workers)) into result;
          rate:=(result->>'rate_percent')::numeric; amount:=(result->>'amount')::numeric;
          commission:=commission||jsonb_build_array(jsonb_build_object('worker_id',worker,
            'worker_name',(select w.full_name from private.operational_workers w where w.worker_id=worker),
            'rate_percent',rate,'amount',amount,'basis','original_service_price_before_discount'));
        end loop;
        line:=line||jsonb_build_object('commission_estimates',commission);
      end if;
      lines:=lines||jsonb_build_array(line);
    end loop;
    discount_value:=round(subtotal*p_discount_percent/100,2);
    total_value:=greatest(0,subtotal-discount_value);
    select jsonb_build_object('name_ar',b.name_ar,'name_en',b.name_en,
      'address_ar',b.address_ar,'address_en',b.address_en) into branch
      from public.business_branches b where b.branch_id=p_branch;
    ref:=coalesce(old.simulation_reference,
      'QA-SIM-'||to_char(clock_timestamp() at time zone 'Africa/Cairo','YYYYMMDD')||'-'||
      lpad(nextval('private.qa_pos_simulation_reference_seq')::text,6,'0'));
    result:=jsonb_build_object('kind','qa_simulation_receipt_v1','document_kind','commercial_sales_receipt',
      'qa_simulation',true,'simulation_only_label','QA SIMULATION — NOT A REAL SALE OR TAX DOCUMENT',
      'invoice_number',ref,'document_token',p_simulation,'issued_at',clock_timestamp(),
      'payment_status','unpaid','payment_method','not_recorded','paid_amount',0,'amount_outstanding',total_value,
      'tax_status','not_charged_owner_attested_not_registered','tax_configuration','qa_simulation_no_tax',
      'branch',branch,'currency','EGP','lines',lines,'subtotal',subtotal,
      'discount',discount_value,'tax_amount',0,'total',total_value,
      'walk_in',true,'canonical_invoice_created',false,'canonical_payment_created',false,
      'canonical_inventory_changed',false,'earned_commission_created',false);
    insert into private.qa_pos_simulation_sales(simulation_id,branch_id,simulation_reference,actor_id,
      version,state,subtotal,discount,total,snapshot,created_at,updated_at)
    values(p_simulation,p_branch,ref,actor,p_expected_version+1,'open',subtotal,discount_value,total_value,
      result,clock_timestamp(),clock_timestamp())
    on conflict(simulation_id) do update set version=excluded.version,state='open',subtotal=excluded.subtotal,
      discount=excluded.discount,total=excluded.total,snapshot=excluded.snapshot,updated_at=clock_timestamp();
    result:=result||jsonb_build_object('simulation_id',p_simulation,'version',p_expected_version+1,'state','open');
  elsif p_action='confirm_cash' then
    if old.simulation_id is null or old.state<>'open' then raise exception 'Open simulation required' using errcode='55000';end if;
    result:=old.snapshot||jsonb_build_object('simulation_id',p_simulation,'version',old.version+1,
      'state','paid_simulated','payment_status','sandbox_succeeded','payment_method','cash_simulated',
      'paid_amount',old.total,'amount_outstanding',0,'simulated_paid_at',clock_timestamp(),
      'payment_event_recorded',false,'canonical_payment_created',false);
    update private.qa_pos_simulation_sales set state='paid_simulated',version=old.version+1,
      snapshot=result,updated_at=clock_timestamp(),simulated_paid_at=clock_timestamp()
      where simulation_id=p_simulation;
    for line in select value from jsonb_array_elements(old.snapshot->'lines') loop
      if line->>'item_type'='product' then
        insert into private.qa_pos_simulation_inventory(simulation_id,line_id,item_id,quantity_delta)
        values(p_simulation,line->>'line_id',(line->>'item_id')::uuid,-((line->>'quantity')::integer))
        on conflict(simulation_id,line_id) do nothing;
      elsif line->>'item_type'='service' then
        base_value:=(line->>'subtotal')::numeric;
        for commission in select value from jsonb_array_elements(line->'commission_estimates') loop
          insert into private.qa_pos_simulation_commissions(simulation_id,line_id,worker_id,service_item_id,
            base_before_discount,rate_percent,amount,worker_name_snapshot)
          values(p_simulation,line->>'line_id',(commission->>'worker_id')::uuid,(line->>'item_id')::uuid,
            base_value,(commission->>'rate_percent')::numeric,(commission->>'amount')::numeric,
            commission->>'worker_name') on conflict do nothing;
        end loop;
      end if;
    end loop;
  else
    if old.simulation_id is null or old.state='paid_simulated' then
      raise exception 'Unpaid simulation required' using errcode='55000';end if;
    result:=old.snapshot||jsonb_build_object('simulation_id',p_simulation,'version',old.version+1,'state','void');
    update private.qa_pos_simulation_sales set state='void',version=old.version+1,snapshot=result,updated_at=clock_timestamp()
      where simulation_id=p_simulation;
  end if;
  insert into private.qa_pos_simulation_commands(request_id,simulation_id,actor_id,payload,result)
    values(p_request,p_simulation,actor,payload,result);
  return result;
end$$;

commit;
