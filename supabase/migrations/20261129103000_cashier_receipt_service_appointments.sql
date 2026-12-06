begin;

-- Keep the immutable invoice builder intact and append the service appointment
-- facts bound to this cashier invoice. This is captured at issuance time;
-- previously issued invoice snapshots remain unchanged.
alter function private.invoice_snapshot(text)
  rename to invoice_snapshot_before_service_appointments;
revoke all on function private.invoice_snapshot_before_service_appointments(text)
  from public,anon,authenticated,service_role;

create function private.invoice_snapshot(p_invoice text)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare snapshot jsonb; appointments jsonb;
begin
  snapshot:=private.invoice_snapshot_before_service_appointments(p_invoice);
  if snapshot is null then return null; end if;

  select coalesce(jsonb_agg(jsonb_build_object(
      'service_name',b.service_name,
      'service_date',b.booking_date,
      'service_time',b.booking_time,
      'booking_source',b.booking_source
    ) order by w.unit_number,w.line_id),'[]'::jsonb)
    into appointments
  from private.cashier_service_worklines w
  join public.bookings b on b.id=w.booking_id
  where w.invoice_id=p_invoice;

  if jsonb_array_length(appointments)=0 then return snapshot; end if;
  return snapshot||jsonb_build_object('service_appointments',appointments);
end
$$;

revoke all on function private.invoice_snapshot(text) from public,anon,authenticated,service_role;
notify pgrst,'reload schema';
commit;
