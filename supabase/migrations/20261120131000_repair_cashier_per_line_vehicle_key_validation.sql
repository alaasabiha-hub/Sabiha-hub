begin;

-- The initial QA migration added an optional vehicle class to each cart line.
-- PostgreSQL exposes jsonb_object_keys() under that function's name, so alias
-- its output column before validating the allow-list.
do $$
declare
  function_signature text;
  definition text;
  repaired_definition text;
begin
  foreach function_signature in array array[
    'private.quote_cashier_cart(uuid,jsonb,text,numeric)',
    'private.save_cashier_preliminary_draft(uuid,uuid,integer,uuid,jsonb,text,numeric,text)'
  ] loop
    definition := pg_get_functiondef(function_signature::regprocedure);
    repaired_definition := regexp_replace(
      definition,
      'from jsonb_object_keys\(item\)\s+where\s+key not in',
      'from jsonb_object_keys(item) as keys(key) where key not in',
      'g'
    );
    if repaired_definition <> definition then
      execute repaired_definition;
    elsif position('keys(key)' in definition) = 0 then
      raise exception 'Expected cashier JSON key validator not found in %', function_signature;
    end if;
  end loop;
end $$;

notify pgrst, 'reload schema';
commit;
