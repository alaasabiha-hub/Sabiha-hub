begin;

create index if not exists hr_payroll_branch_allocation_actor
  on private.hr_payroll_branch_allocation_overrides(actor_id,event_id desc);

commit;
