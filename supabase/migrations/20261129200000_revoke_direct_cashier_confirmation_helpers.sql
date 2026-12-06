begin;

-- Cashier payment/refund writes must enter through the public guarded wrappers.
-- The public wrappers are SECURITY DEFINER and call cashier_cart_actor before
-- invoking these SECURITY DEFINER implementations; their owner retains
-- execution rights. Authenticated users must not be able to call the lower
-- level helpers directly and bypass the wrapper's branch/session/audit guard.
revoke all on function private.confirm_cashier_refund(uuid,uuid,text,jsonb,text,text)
  from public, anon, authenticated, service_role;

revoke all on function private.confirm_cashier_terminal_payment(uuid,uuid,text,text,text,boolean,text,numeric,text)
  from public, anon, authenticated, service_role;

notify pgrst, 'reload schema';
commit;
