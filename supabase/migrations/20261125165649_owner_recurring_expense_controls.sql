begin;

-- Keep recurrence child due dates relative to the expense occurrence and audit
-- every materialized child. Stop commands only void unpaid future occurrences.
alter table private.owner_expense_audit
  drop constraint if exists owner_expense_audit_action_check;
alter table private.owner_expense_audit
  add constraint owner_expense_audit_action_check check (action in (
    'created','edited','paid','voided','recurrence_materialized','recurrence_stopped'
  ));

create or replace function private.owner_save_expense(p_request uuid,p_data jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); branch uuid; expense_id uuid; prior private.owner_expense_records%rowtype;
  before_value jsonb; result jsonb; recurrence text; start_date date; until_date date; occurrence date;
  group_id uuid; occurrence_id uuid; generated private.owner_expense_records%rowtype; amount_value numeric; status_value text; attachment text;
begin
 if actor is null or p_request is null or jsonb_typeof(p_data) is distinct from 'object' then raise exception 'Valid expense request required' using errcode='22023';end if;
 branch:=(p_data->>'branch_id')::uuid;
 if not coalesce(private.can_manage_finance_branch(branch,true),false) then raise exception 'Expense write access required' using errcode='42501';end if;
 if jsonb_typeof(p_data->'amount') is distinct from 'number' then raise exception 'Amount required' using errcode='22023';end if;
 amount_value:=(p_data->>'amount')::numeric;
 if amount_value<=0 or amount_value>=1000000000000 or amount_value<>round(amount_value,2) then raise exception 'Amount must be positive EGP with two decimals' using errcode='22023';end if;
 if length(trim(coalesce(p_data->>'note','')))>1000 or length(trim(coalesce(p_data->>'external_reference','')))>120 then raise exception 'Expense text exceeds allowed length' using errcode='22023';end if;
 if p_data->>'category' not in ('rent','electricity','water','salary','commission','washing_supplies','maintenance','internet_telecom','marketing','other') then raise exception 'Unknown expense category' using errcode='22023';end if;
 if p_data->>'category'='other' and length(trim(coalesce(p_data->>'custom_category','')))<2 then raise exception 'Custom category required' using errcode='22023';end if;
 start_date:=(p_data->>'expense_date')::date; recurrence:=coalesce(p_data->>'recurrence_rule','none'); until_date:=nullif(p_data->>'recurrence_until','')::date;
 if start_date is null or recurrence not in ('none','daily','weekly','monthly','yearly') then raise exception 'Valid date and recurrence required' using errcode='22023';end if;
 if recurrence='none' then until_date:=null;elsif until_date is null or until_date<start_date or until_date>start_date+interval '2 years' then raise exception 'Recurring expense horizon must be within two years' using errcode='22023';end if;
 attachment:=nullif(trim(coalesce(p_data->>'attachment_path','')),'');
 if attachment is not null and (split_part(attachment,'/',1)<>branch::text or not exists(
   select 1 from storage.objects o where o.bucket_id='owner-expense-receipts' and o.name=attachment
     and (o.metadata->>'mimetype') in ('application/pdf','image/jpeg','image/png')
     and (o.metadata->>'size')::bigint between 1 and 5242880)) then raise exception 'Receipt must be an authorized uploaded PDF or image up to 5 MB' using errcode='22023';end if;
 -- idempotent retry of an identical request only
  select q.result into result from private.owner_expense_requests q where q.request_id=p_request;
 if found then
   if (select actor_id from private.owner_expense_requests where request_id=p_request)<>actor
      or (select payload from private.owner_expense_requests where request_id=p_request)<>p_data then raise exception 'Expense request identity mismatch' using errcode='22023';end if;
   return result;
 end if;
 if exists(select 1 from private.branch_daily_closures where branch_id=branch and business_date=start_date) then raise exception 'Approved business day is immutable; record an owner correction instead' using errcode='55000';end if;
 expense_id:=nullif(p_data->>'expense_id','')::uuid;
 if expense_id is not null then
   select * into prior from private.owner_expense_records where owner_expense_records.expense_id=owner_save_expense.expense_id for update;
   if not found or prior.branch_id<>branch or prior.status<>'unpaid' then raise exception 'Only unpaid expenses can be edited' using errcode='55000';end if;
   if prior.revision<>(p_data->>'expected_revision')::integer then raise exception 'Expense changed; refresh before editing' using errcode='40001';end if;
   if exists(select 1 from private.branch_daily_closures where branch_id=branch and business_date=prior.expense_date) then raise exception 'Approved business day is immutable; record an owner correction instead' using errcode='55000';end if;
   before_value:=to_jsonb(prior);
   update private.owner_expense_records set category=p_data->>'category',custom_category=nullif(p_data->>'custom_category',''),amount=amount_value,
      expense_date=start_date,due_date=nullif(p_data->>'due_date','')::date,
      external_reference=nullif(trim(coalesce(p_data->>'external_reference','')),''),note=trim(coalesce(p_data->>'note','')),
      attachment_path=attachment,updated_by=actor,updated_at=clock_timestamp(),revision=revision+1
     where owner_expense_records.expense_id=expense_id returning to_jsonb(owner_expense_records.*) into result;
   insert into private.owner_expense_audit(expense_id,request_id,actor_id,action,before_data,after_data)
     values(expense_id,p_request,actor,'edited',before_value,result);
 else
   recurrence:=coalesce(p_data->>'recurrence_rule','none');group_id:=case when recurrence='none' then null else gen_random_uuid() end;
   status_value:='unpaid';
   occurrence:=start_date; occurrence_id:=gen_random_uuid();
   insert into private.owner_expense_records(expense_id,request_id,branch_id,category,custom_category,amount,expense_date,due_date,status,
     external_reference,note,attachment_path,recurrence_rule,recurrence_until,recurrence_group,created_by,updated_by)
   values(occurrence_id,p_request,branch,p_data->>'category',nullif(p_data->>'custom_category',''),amount_value,start_date,
     nullif(p_data->>'due_date','')::date,status_value,nullif(trim(coalesce(p_data->>'external_reference','')),''),
     trim(coalesce(p_data->>'note','')),attachment,recurrence,until_date,group_id,actor,actor)
   returning to_jsonb(owner_expense_records.*) into result;
   insert into private.owner_expense_audit(expense_id,request_id,actor_id,action,after_data)
     values(occurrence_id,p_request,actor,'created',result);
   if recurrence<>'none' then
     for occurrence in
       select d::date from generate_series(start_date::timestamp,until_date::timestamp,
         case recurrence when 'daily' then interval '1 day' when 'weekly' then interval '1 week' when 'monthly' then interval '1 month' else interval '1 year' end) d
       where d::date>start_date order by d
     loop
       if exists(select 1 from private.branch_daily_closures where branch_id=branch and business_date=occurrence) then continue;end if;
       insert into private.owner_expense_records(request_id,branch_id,category,custom_category,amount,expense_date,due_date,status,
         note,recurrence_rule,recurrence_until,recurrence_group,created_by,updated_by)
       values(gen_random_uuid(),branch,p_data->>'category',nullif(p_data->>'custom_category',''),amount_value,occurrence,
         case when nullif(p_data->>'due_date','') is null then occurrence
           else occurrence + (nullif(p_data->>'due_date','')::date-start_date) end, 'unpaid',trim(coalesce(p_data->>'note','')),
         recurrence,until_date,group_id,actor,actor) on conflict(recurrence_group,expense_date) where recurrence_group is not null do nothing
       returning * into generated;
       if found then
         insert into private.owner_expense_audit(expense_id,request_id,actor_id,action,after_data)
           values(generated.expense_id,p_request,actor,'recurrence_materialized',to_jsonb(generated));
       end if;
     end loop;
   end if;
 end if;
 insert into private.owner_expense_requests(request_id,actor_id,action,payload,result)
   values(p_request,actor,case when expense_id is null then 'create' else 'edit' end,p_data,result);
 return result;
end $$;

create function private.owner_stop_expense_recurrence(
  p_request uuid, p_group uuid, p_from_date date, p_reason text
) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare
  actor uuid:=auth.uid(); branch uuid; zone_name text; local_today date;
  request_payload jsonb; result jsonb; prior_result jsonb; item private.owner_expense_records%rowtype;
  before_value jsonb; after_value jsonb; voided integer:=0;
begin
  if actor is null or p_request is null or p_group is null or p_from_date is null
     or length(trim(coalesce(p_reason,'')))<5 or length(trim(p_reason))>500 then
    raise exception 'A valid request, series, future date and reason are required' using errcode='22023';
  end if;
  select e.branch_id into branch
  from private.owner_expense_records e
  where e.recurrence_group=p_group
  order by e.expense_date limit 1;
  if branch is null or exists(
    select 1 from private.owner_expense_records e
    where e.recurrence_group=p_group and e.branch_id<>branch
  ) then raise exception 'Recurring expense series is unavailable' using errcode='42501'; end if;
  if not coalesce(private.can_manage_finance_branch(branch,true),false) then
    raise exception 'Expense management access required' using errcode='42501';
  end if;
  select b.time_zone into zone_name from public.business_branches b
  where b.branch_id=branch and b.is_active;
  if zone_name is null then raise exception 'Active branch required' using errcode='42501'; end if;
  local_today:=(clock_timestamp() at time zone zone_name)::date;
  if p_from_date<local_today then raise exception 'Cannot stop a recurring series in the past' using errcode='22023'; end if;
  request_payload:=jsonb_build_object('recurrence_group',p_group,'from_date',p_from_date,'reason',trim(p_reason));
  select q.result into prior_result from private.owner_expense_requests q where q.request_id=p_request;
  if found then
    if (select actor_id from private.owner_expense_requests where request_id=p_request)<>actor
       or (select action from private.owner_expense_requests where request_id=p_request)<>'recurrence_stop'
       or (select q.payload from private.owner_expense_requests q where q.request_id=p_request)<>request_payload then
      raise exception 'Recurring stop request identity mismatch' using errcode='22023';
    end if;
    return prior_result;
  end if;
  perform e.expense_id from private.owner_expense_records e
    where e.recurrence_group=p_group and e.status='unpaid' and e.expense_date>=p_from_date
    order by e.expense_date for update;
  if exists(
    select 1 from private.owner_expense_records e
    join private.branch_daily_closures c on c.branch_id=e.branch_id and c.business_date=e.expense_date
    where e.recurrence_group=p_group and e.status='unpaid' and e.expense_date>=p_from_date
  ) then raise exception 'A targeted business day is approved; no occurrence was changed' using errcode='55000'; end if;
  for item in
    select e.* from private.owner_expense_records e
    where e.recurrence_group=p_group and e.status='unpaid' and e.expense_date>=p_from_date
    order by e.expense_date for update
  loop
    before_value:=to_jsonb(item);
    update private.owner_expense_records e
      set status='void',updated_by=actor,updated_at=clock_timestamp(),revision=e.revision+1
      where e.expense_id=item.expense_id returning to_jsonb(e.*) into after_value;
    insert into private.owner_expense_audit(expense_id,request_id,actor_id,action,before_data,after_data)
      values(item.expense_id,p_request,actor,'recurrence_stopped',before_value,
        after_value||jsonb_build_object('stop_reason',trim(p_reason),'stopped_from',p_from_date));
    voided:=voided+1;
  end loop;
  result:=jsonb_build_object('branch_id',branch,'recurrence_group',p_group,
    'from_date',p_from_date,'voided_count',voided,'state',
    case when voided=0 then 'no_unpaid_future_occurrences' else 'future_occurrences_stopped' end);
  insert into private.owner_expense_requests(request_id,actor_id,action,payload,result)
    values(p_request,actor,'recurrence_stop',request_payload,result);
  return result;
end $$;
revoke all on function private.owner_stop_expense_recurrence(uuid,uuid,date,text)
  from public,anon,authenticated,service_role;
grant execute on function private.owner_stop_expense_recurrence(uuid,uuid,date,text)
  to authenticated;
create function public.stop_owner_expense_recurrence(
  p_request uuid, p_group uuid, p_from_date date, p_reason text
) returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.owner_stop_expense_recurrence(p_request,p_group,p_from_date,p_reason)
$$;
revoke all on function public.stop_owner_expense_recurrence(uuid,uuid,date,text)
  from public,anon,service_role;
grant execute on function public.stop_owner_expense_recurrence(uuid,uuid,date,text)
  to authenticated;

notify pgrst,'reload schema';
commit;
