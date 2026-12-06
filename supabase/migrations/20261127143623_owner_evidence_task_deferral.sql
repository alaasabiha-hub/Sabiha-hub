begin;

-- Deferral is a terminal disposition for the immutable snapshot. To resume a
-- review, an owner must create a fresh proposal and capture current evidence.
alter table private.owner_evidence_tasks
  drop constraint if exists owner_evidence_tasks_state_check;
alter table private.owner_evidence_tasks
  add constraint owner_evidence_tasks_state_check
  check (state in ('proposed','approved','dismissed','completed','deferred'));

create or replace function private.save_owner_evidence_task(
  p_request uuid,p_action text,p_from date,p_to date,p_task uuid default null,
  p_expected_version integer default null,p_state text default 'proposed',p_reason text default null
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  actor uuid:=private.evidence_task_owner();
  payload jsonb;
  old_command private.owner_evidence_task_commands;
  task private.owner_evidence_tasks;
  prior_state text;
  result jsonb;
  evidence jsonb;
  branch uuid;
begin
  if p_request is null or p_reason is null or length(trim(p_reason)) not between 3 and 1000 then
    raise exception 'Request and review reason required' using errcode='22023';
  end if;
  payload:=jsonb_build_object(
    'action',p_action,'from',p_from,'to',p_to,'task',p_task,
    'expected_version',p_expected_version,'state',p_state,'reason',trim(p_reason)
  );
  perform pg_advisory_xact_lock(hashtextextended('owner-evidence-task:'||p_request::text,0));
  select * into old_command from private.owner_evidence_task_commands where request_id=p_request;
  if found then
    if old_command.actor_id<>actor or old_command.payload<>payload then
      raise exception 'Review request already used' using errcode='22023';
    end if;
    return old_command.result;
  end if;

  if p_task is null then
    if p_expected_version is not null or p_state is distinct from 'proposed'
      or p_action is null or p_action not in (
        'reconcile_invoices','review_expense_records','verify_stock_counts',
        'review_appointment_workload','review_feedback_coverage'
      ) or p_from is null or p_to is null or p_to<p_from or p_to-p_from>366 then
      raise exception 'Invalid review proposal' using errcode='22023';
    end if;
    -- Evidence is captured from the authoritative owner reader and is never
    -- edited along with the disposition.
    evidence:=public.get_owner_business_insights(p_from,p_to);
    if jsonb_typeof(evidence->'metrics') is distinct from 'array'
      or jsonb_array_length(evidence->'metrics')=0 then
      raise exception 'Insufficient recorded evidence' using errcode='55000';
    end if;
    branch:=public.default_branch_id();
    insert into private.owner_evidence_tasks(
      task_id,action,period_from,period_to,branch_id,evidence,evidence_hash,
      state,version,created_by,updated_by
    ) values (
      p_request,p_action,p_from,p_to,branch,evidence,md5(evidence::text),
      'proposed',1,actor,actor
    ) returning * into task;
  else
    select * into task from private.owner_evidence_tasks where task_id=p_task for update;
    if not found then raise exception 'Review task unavailable' using errcode='42501'; end if;
    if p_expected_version is distinct from task.version then
      raise exception 'Review task changed; reload' using errcode='40001';
    end if;
    if p_action is distinct from task.action or p_from is distinct from task.period_from
      or p_to is distinct from task.period_to then
      raise exception 'Proposal evidence is immutable' using errcode='22023';
    end if;
    if not (
      (task.state='proposed' and p_state in ('approved','dismissed','deferred'))
      or (task.state='approved' and p_state in ('completed','dismissed','deferred'))
    ) then
      raise exception 'Invalid review transition' using errcode='22023';
    end if;
    prior_state:=task.state;
    update private.owner_evidence_tasks
      set state=p_state,version=version+1,updated_by=actor,updated_at=clock_timestamp()
      where task_id=p_task returning * into task;
  end if;

  result:=private.owner_evidence_task_snapshot(task);
  insert into private.owner_evidence_task_events(
    request_id,task_id,version,actor_id,before_state,after_state,reason
  ) values (p_request,task.task_id,task.version,actor,prior_state,task.state,trim(p_reason));
  insert into private.owner_evidence_task_commands(request_id,actor_id,payload,result)
    values(p_request,actor,payload,result);
  return result;
end
$$;

revoke all on function private.save_owner_evidence_task(uuid,text,date,date,uuid,integer,text,text)
  from public,anon,authenticated,service_role;
grant execute on function private.save_owner_evidence_task(uuid,text,date,date,uuid,integer,text,text)
  to authenticated;
notify pgrst,'reload schema';
commit;
