begin;

-- Preserve the authorization context of a service return in owner/authorized
-- manager history. The historical permissions are derived from the service
-- state the return was approved against; customer views remain redacted.
do $$
declare definition text; needle text; replacement text;
begin
  definition:=pg_get_functiondef('private.customer_booking_service_returns_reader(text)'::regprocedure);
  needle:=$s$'expected_status',r.expected_status,'cancelled',r.cancelled,$s$;
  replacement:=needle||$s$
    'physical_clearance_confirmed',case when manager_view then r.physical_clearance_confirmed else null end,
    'required_permissions',case when manager_view then
      case when r.expected_status in('received','in_progress')
        then jsonb_build_array('booking_management','refunds','cancel')
        else jsonb_build_array('booking_management','refunds') end
      else null end,
    'manager_approval_required',case when manager_view then true else null end,$s$;
  if position(needle in definition)=0 then
    raise exception 'Return-history JSON shape changed; preserve approval context explicitly';
  end if;
  execute replace(definition,needle,replacement);
end $$;

notify pgrst,'reload schema';
commit;
