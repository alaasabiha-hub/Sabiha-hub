begin;

-- Cover receipt-line relationships used by purchase history and cascade checks,
-- plus branch-local access to the immutable receipt log.
create index if not exists business_inventory_receipt_lines_purchase_item_idx
  on public.business_inventory_receipt_lines(purchase_id,item_id);
create index if not exists business_inventory_receipt_lines_item_idx
  on public.business_inventory_receipt_lines(item_id);
create index if not exists business_inventory_receipts_branch_received_at_idx
  on public.business_inventory_receipts(branch_id,received_at desc);

commit;
