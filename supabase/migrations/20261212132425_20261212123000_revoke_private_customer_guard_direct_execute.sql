-- Internal guard used by SECURITY DEFINER API wrappers. Authenticated clients
-- must not invoke this helper directly, even if the private schema is exposed.
revoke execute on function private.require_current_customer_actor()
  from public, anon, authenticated;
