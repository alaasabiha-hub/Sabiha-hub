create index qa_pos_simulation_payments_simulation_created_idx
  on private.qa_pos_simulation_payments(simulation_id,created_at desc);
create index qa_pos_simulation_payments_actor_idx
  on private.qa_pos_simulation_payments(actor_id,created_at desc);
