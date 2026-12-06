begin;

create or replace function private.operational_staff_admin_apply(p_actor uuid,p_action text,p_data jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare v_request_id uuid; prior private.operational_worker_admin_audit; w private.operational_workers;
        branch uuid; name text; title text; salary_value numeric; rate numeric; result jsonb;
        target_user uuid; item uuid; next_version integer; mode_value text; amount numeric; reason_value text;
begin
  if not exists(select 1 from public.staff_profiles s where s.user_id=p_actor and s.is_active and s.role='owner') then
    raise exception 'Active owner authorization required' using errcode='42501';
  end if;
  if p_data is null or jsonb_typeof(p_data)<>'object' then raise exception 'Invalid worker request' using errcode='22023';end if;
  if p_action='list' then
    return jsonb_build_object(
      'workers',(select coalesce(jsonb_agg(jsonb_build_object('worker_id',opw.worker_id,'branch_id',opw.branch_id,
        'full_name',opw.full_name,'job_title',opw.job_title,'phone',opw.phone,'salary',opw.salary,
        'commission_percent',opw.commission_percent,'currency',opw.currency,'linked_auth_user_id',opw.linked_auth_user_id,
        'is_active',opw.is_active,'is_test_fixture',opw.is_test_fixture,'created_at',opw.created_at)
        order by opw.full_name,opw.worker_id),'[]'::jsonb) from private.operational_workers opw),
      'branches',(select coalesce(jsonb_agg(jsonb_build_object('branch_id',b.branch_id,'name_ar',b.name_ar,'name_en',b.name_en)
        order by b.is_default desc,b.name_en),'[]'::jsonb) from public.business_branches b where b.is_active));
  end if;
  v_request_id:=nullif(p_data->>'request_id','')::uuid;
  if v_request_id is null then raise exception 'Idempotency request id required' using errcode='22023';end if;
  perform pg_advisory_xact_lock(hashtextextended('operational-worker:'||v_request_id,0));
  select * into prior from private.operational_worker_admin_audit where operational_worker_admin_audit.request_id=v_request_id;
  if found then
    if prior.actor_id<>p_actor or prior.action<>p_action or prior.request_payload<>p_data then raise exception 'Immutable worker request' using errcode='22023';end if;
    return prior.result;
  end if;
  if p_action in('create','update') then
    name:=btrim(coalesce(p_data->>'full_name','')); title:=btrim(coalesce(p_data->>'job_title',''));
    branch:=nullif(p_data->>'branch_id','')::uuid;
    salary_value:=coalesce((p_data->>'salary')::numeric,0);
    rate:=coalesce((p_data->>'commission_percent')::numeric,0);
    if length(name)<2 or length(name)>120 or length(title)<1 or length(title)>120 then raise exception 'Name and job title are required' using errcode='22023';end if;
    if salary_value<0 or salary_value::text in('NaN','Infinity','-Infinity') or rate<0 or rate>100 then raise exception 'Invalid salary or commission' using errcode='22023';end if;
    if not exists(select 1 from public.business_branches b where b.branch_id=branch and b.is_active) then raise exception 'Active branch required' using errcode='22023';end if;
    if p_action='create' then
      insert into private.operational_workers(branch_id,full_name,job_title,phone,salary,commission_percent,created_by,is_test_fixture)
      values(branch,name,title,nullif(btrim(p_data->>'phone'),''),salary_value,rate,p_actor,coalesce((p_data->>'is_test_fixture')::boolean,false)) returning * into w;
      result:=jsonb_build_object('worker_id',w.worker_id,'full_name',w.full_name,'is_active',w.is_active,'is_test_fixture',w.is_test_fixture);
    else
      select * into w from private.operational_workers where worker_id=(p_data->>'worker_id')::uuid for update;
      if not found then raise exception 'Operational worker not found' using errcode='P0002';end if;
      update private.operational_workers set branch_id=branch,full_name=name,job_title=title,
        phone=nullif(btrim(p_data->>'phone'),''),salary=salary_value,commission_percent=rate,updated_at=clock_timestamp()
        where worker_id=w.worker_id returning * into w;
      result:=jsonb_build_object('worker_id',w.worker_id,'full_name',w.full_name,'is_active',w.is_active);
    end if;
  elsif p_action in('archive','reactivate','link_auth') then
    select * into w from private.operational_workers where worker_id=(p_data->>'worker_id')::uuid for update;
    if not found then raise exception 'Operational worker not found' using errcode='P0002';end if;
    branch:=w.branch_id;
    if p_action='archive' then update private.operational_workers set is_active=false,updated_at=clock_timestamp() where worker_id=w.worker_id;
    elsif p_action='reactivate' then update private.operational_workers set is_active=true,updated_at=clock_timestamp() where worker_id=w.worker_id;
    else
      target_user:=nullif(p_data->>'linked_auth_user_id','')::uuid;
      if target_user is null or not exists(select 1 from public.staff_profiles s where s.user_id=target_user and s.is_active and(s.role='owner' or exists(select 1 from public.staff_branch_access a where a.user_id=target_user and a.branch_id=w.branch_id))) then
        raise exception 'An existing active employee account with branch access is required' using errcode='42501';
      end if;
      update private.operational_workers set linked_auth_user_id=target_user,updated_at=clock_timestamp() where worker_id=w.worker_id;
    end if;
    result:=jsonb_build_object('worker_id',w.worker_id,'action',p_action);
  elsif p_action='set_service_rule' then
    branch:=nullif(p_data->>'branch_id','')::uuid; item:=nullif(p_data->>'item_id','')::uuid;
    mode_value:=p_data->>'mode';amount:=(p_data->>'value')::numeric;reason_value:=btrim(coalesce(p_data->>'reason',''));
    if mode_value not in('percentage','fixed') or amount<0 or(mode_value='percentage' and amount>100) or length(reason_value)<3 then raise exception 'Valid service commission rule required' using errcode='22023';end if;
    if not exists(select 1 from public.business_catalog_items c where c.item_id=item and c.branch_id=branch and c.item_type='service') then raise exception 'Service in active branch required' using errcode='22023';end if;
    select coalesce(max(version),0)+1 into next_version from private.operational_service_commission_rules where branch_id=branch and item_id=item;
    insert into private.operational_service_commission_rules(branch_id,item_id,version,mode,value,reason,actor_id)values(branch,item,next_version,mode_value,amount,reason_value,p_actor) returning rule_id into target_user;
    result:=jsonb_build_object('rule_id',target_user,'version',next_version,'future_only',true,'basis','before_discount_ex_tax');
  else raise exception 'Unsupported operational worker action' using errcode='22023';end if;

  insert into private.operational_worker_admin_audit(request_id,actor_id,action,request_payload,result)
    values(v_request_id,p_actor,p_action,p_data,result);
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
    values(p_actor::text,p_actor,'operational_worker_'||p_action,'operational_worker',coalesce(result->>'worker_id',v_request_id::text),branch,
      jsonb_build_object('request_id',v_request_id,'result',result));
  return result;
end
$$;

revoke all on function private.operational_staff_admin_apply(uuid,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function private.operational_staff_admin_apply(uuid,text,jsonb) to service_role;
notify pgrst, 'reload schema';
commit;
