begin;

-- A cashier must be able to bind a customer and classified vehicle before a
-- service can be added: server pricing is vehicle-class specific. This creates
-- only an empty, quote-only shell; it cannot issue an invoice or collect money.
create function private.start_cashier_reviewed_draft(
  p_request uuid,
  p_draft uuid,
  p_branch uuid
) returns jsonb
language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  actor uuid;
  prior private.cashier_reviewed_commands;
  existing private.cashier_reviewed_drafts;
  payload jsonb;
  quote jsonb;
  result jsonb;
begin
  actor:=private.cashier_cart_actor(p_branch);
  if p_request is null or p_draft is null then
    raise exception 'Exact request and draft identifiers required' using errcode='22023';
  end if;
  payload:=jsonb_build_object('operation','start_empty_quote_only_draft','draft',p_draft,'branch',p_branch);
  perform pg_advisory_xact_lock(hashtextextended('cashier-reviewed-request:'||p_request,0));
  select * into prior from private.cashier_reviewed_commands where request_id=p_request;
  if found then
    if prior.actor_id<>actor then raise exception 'Request unavailable' using errcode='42501'; end if;
    if prior.payload<>payload then raise exception 'Immutable request' using errcode='22023'; end if;
    return prior.result;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('cashier-reviewed-draft:'||p_draft,0));
  select * into existing from private.cashier_reviewed_drafts where draft_id=p_draft for update;
  if found then
    if existing.actor_id<>actor or existing.branch_id<>p_branch then
      raise exception 'Draft unavailable' using errcode='42501';
    end if;
    raise exception 'Draft already exists; reopen it instead' using errcode='23505';
  end if;
  quote:=jsonb_build_object(
    'kind','cashier_cart_reviewed_quote_v2',
    'branch_id',p_branch,
    'currency','EGP',
    'lines','[]'::jsonb,
    'vehicle_pricing_ready',false,
    'quote_only',true,
    'can_issue',false,
    'earned_commission',false,
    'empty_draft',true
  );
  result:=jsonb_build_object('draft_id',p_draft,'version',1,'quote',quote,'quote_only',true,'can_issue',false);
  insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote)
    values(p_draft,actor,p_branch,1,jsonb_build_object('draft',p_draft,'version',0,'branch',p_branch,'items','[]'::jsonb,'discount_mode','fixed','discount_value',0),quote);
  insert into private.cashier_reviewed_commands(request_id,actor_id,payload,result) values(p_request,actor,payload,result);
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,before_data,after_data)
    values(actor::text,actor,'cashier_empty_reviewed_draft_started','cashier_reviewed_draft',p_draft::text,p_branch,'{}'::jsonb,jsonb_build_object('version',1,'quote_only',true,'can_issue',false));
  return result;
end
$$;

create function public.start_cashier_reviewed_draft(p_request uuid,p_draft uuid,p_branch uuid)
returns jsonb language sql security invoker set search_path=pg_catalog
as $$select private.start_cashier_reviewed_draft(p_request,p_draft,p_branch)$$;
revoke all on function private.start_cashier_reviewed_draft(uuid,uuid,uuid),public.start_cashier_reviewed_draft(uuid,uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function private.start_cashier_reviewed_draft(uuid,uuid,uuid),public.start_cashier_reviewed_draft(uuid,uuid,uuid) to authenticated;

notify pgrst,'reload schema';
commit;
