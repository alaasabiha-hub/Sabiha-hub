begin;
create index fleet_receivable_branch_date
 on private.fleet_receivable_events(branch_id,created_at desc);
commit;
