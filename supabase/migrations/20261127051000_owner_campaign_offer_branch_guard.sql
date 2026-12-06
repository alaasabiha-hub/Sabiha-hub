begin;

-- A branch-targeted campaign must not point to an offer owned by another
-- branch. Global/non-branch campaigns keep their existing behavior.
create or replace function private.validate_marketing_campaign_offer_branch()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
declare
  v_branch uuid;
  v_offer_branch uuid;
begin
  if new.offer_id is null
     or new.target_segment->>'type' is distinct from 'branch' then
    return new;
  end if;

  begin
    v_branch := nullif(new.target_segment->>'branch_id', '')::uuid;
  exception when others then
    raise exception 'A valid target branch is required for a linked offer';
  end;
  if v_branch is null then
    raise exception 'A valid target branch is required for a linked offer';
  end if;

  select o.branch_id into v_offer_branch
    from public.business_offers o
   where o.offer_id = new.offer_id;
  if not found or v_offer_branch is distinct from v_branch then
    raise exception 'Campaign offer must belong to the targeted branch';
  end if;
  return new;
end;
$$;

revoke all on function private.validate_marketing_campaign_offer_branch()
  from public, anon, authenticated, service_role;

drop trigger if exists validate_marketing_campaign_offer_branch
  on public.marketing_campaigns;
create trigger validate_marketing_campaign_offer_branch
before insert or update of offer_id, target_segment
on public.marketing_campaigns
for each row execute function private.validate_marketing_campaign_offer_branch();

notify pgrst, 'reload schema';
commit;
