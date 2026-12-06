begin;

-- Runtime flags for the mixed points program must be scoped to a branch.
-- The previous singleton was permanently false in Staging, but its shape
-- would allow a future activation for one branch to affect every branch.
create table private.mixed_points_branch_runtime(
  branch_id uuid primary key references public.business_branches(branch_id),
  earning_enabled boolean not null default false,
  redemption_enabled boolean not null default false,
  updated_at timestamptz not null default clock_timestamp(),
  check (not redemption_enabled or earning_enabled)
);
alter table private.mixed_points_branch_runtime enable row level security;
revoke all on private.mixed_points_branch_runtime from public,anon,authenticated,service_role;

-- Existing singleton settings are copied only as explicit branch state. The
-- production/Staging default is fail-closed; no migration activates a branch.
insert into private.mixed_points_branch_runtime(branch_id,earning_enabled,redemption_enabled)
select branch_id,false,false from public.business_branches
on conflict(branch_id) do nothing;

create function private.mixed_points_branch_earning_enabled(p_branch uuid)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
  select coalesce((select earning_enabled from private.mixed_points_branch_runtime where branch_id=p_branch),false)
$$;
create function private.mixed_points_branch_redemption_enabled(p_branch uuid)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
  select coalesce((select redemption_enabled from private.mixed_points_branch_runtime where branch_id=p_branch),false)
$$;
revoke all on function private.mixed_points_branch_earning_enabled(uuid),private.mixed_points_branch_redemption_enabled(uuid) from public,anon,authenticated,service_role;
grant execute on function private.mixed_points_branch_earning_enabled(uuid),private.mixed_points_branch_redemption_enabled(uuid) to authenticated;

-- Rewrite the existing guarded functions by exact source fragments and fail
-- this migration if the installed definitions differ from the reviewed base.
do $$
declare source text; changed text;
begin
  source:=pg_get_functiondef('private.capture_mixed_points_invoice_terms()'::regprocedure);
  changed:=replace(source,
    'select earning_enabled into enabled from private.mixed_points_runtime where singleton for share;',
    'enabled:=private.mixed_points_branch_earning_enabled(new.branch_id);');
  if changed=source then raise exception 'Mixed points capture runtime guard not found'; end if;
  execute changed;

  source:=pg_get_functiondef('private.reconcile_mixed_points_earning(text,uuid)'::regprocedure);
  changed:=replace(source,
    'select earning_enabled into enabled from private.mixed_points_runtime where singleton for share;if not coalesce(enabled,false)then return;end if;
 select *into terms from private.mixed_points_invoice_terms where invoice_id=p_invoice and earning_authorized_at_issue;if not found then return;end if;',
    'select *into terms from private.mixed_points_invoice_terms where invoice_id=p_invoice and earning_authorized_at_issue;if not found then return;end if;
 enabled:=private.mixed_points_branch_earning_enabled(terms.branch_id);if not coalesce(enabled,false)then return;end if;');
  if changed=source then raise exception 'Mixed points reconciliation runtime guard not found'; end if;
  execute changed;

  source:=pg_get_functiondef('private.get_cashier_mixed_points_context(uuid,uuid)'::regprocedure);
  changed:=replace(source,
    'not coalesce((select redemption_enabled from private.mixed_points_runtime where singleton),false)',
    'not private.mixed_points_branch_redemption_enabled(p_branch)');
  if changed=source then raise exception 'Mixed points cashier context runtime guard not found'; end if;
  execute changed;

  source:=pg_get_functiondef('private.require_cashier_points_enabled(uuid)'::regprocedure);
  changed:=replace(source,
    'perform 1 from private.mixed_points_runtime where singleton and redemption_enabled for share;
 if not found then raise exception ''Mixed points redemption is not activated''using errcode=''55000'';end if;',
    'if not private.mixed_points_branch_redemption_enabled(p_branch) then raise exception ''Mixed points redemption is not activated''using errcode=''55000'';end if;');
  if changed=source then raise exception 'Cashier points runtime guard not found'; end if;
  execute changed;

  source:=pg_get_functiondef('private.get_owner_mixed_points_operations(uuid,timestamptz,uuid)'::regprocedure);
  changed:=replace(source,
    '(select redemption_enabled from private.mixed_points_runtime where singleton)',
    'private.mixed_points_branch_redemption_enabled(p_branch)');
  changed:=replace(changed,
    '(select earning_enabled from private.mixed_points_runtime where singleton)',
    'private.mixed_points_branch_earning_enabled(p_branch)');
  if changed=source then raise exception 'Owner points operations runtime fields not found'; end if;
  execute changed;
end $$;

notify pgrst,'reload schema';
commit;
