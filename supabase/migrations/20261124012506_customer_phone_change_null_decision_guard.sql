begin;

create or replace function private.decide_customer_phone_change(
 p_request uuid,p_decision text,p_evidence_type text,p_reason text
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r private.customer_phone_change_requests; u auth.users; v_result jsonb;
begin
 if private.active_staff_role() is distinct from 'owner' then
   raise exception 'Active owner required' using errcode='42501';
 end if;
 if p_request is null or p_decision is null or p_decision not in ('approve','reject')
    or length(trim(coalesce(p_reason,''))) not between 10 and 500 then
   raise exception 'Decision and review reason required' using errcode='22023';
 end if;
 if p_decision='approve' and p_evidence_type is distinct from 'in_person_customer_control' then
   raise exception 'Independent in-person number-control review required' using errcode='22023';
 end if;
 if p_decision='reject' and p_evidence_type is not null then
   raise exception 'Evidence is only recorded on approval' using errcode='22023';
 end if;
 perform pg_advisory_xact_lock(hashtextextended('customer-phone-review:'||p_request::text,0));
 select * into r from private.customer_phone_change_requests where request_id=p_request for update;
 if not found or r.status<>'pending' or r.expires_at<=clock_timestamp() then
   raise exception 'Pending request unavailable or expired' using errcode='55000';
 end if;
 perform pg_advisory_xact_lock(hashtextextended('customer-phone-number:'||r.requested_phone,0));
 select * into u from auth.users where id=r.customer_id for share;
 if u.email_confirmed_at is null or u.email_confirmed_at is distinct from r.email_confirmed_at
    or extensions.digest(lower(trim(u.email)),'sha256') is distinct from r.email_hash
    or u.deleted_at is not null or (u.banned_until is not null and u.banned_until>clock_timestamp()) then
   raise exception 'Customer account changed; submit a fresh request' using errcode='55000';
 end if;
 if p_decision='approve' then
   if exists(select 1 from public.customers c where c.phone=r.requested_phone and c.id<>r.customer_id) then
     raise exception 'Phone number became unavailable' using errcode='23505';
   end if;
   -- Email/re-authentication only authorizes the request. The owner attests
   -- separately to the customer's in-person control of the proposed number.
   update public.customers set phone=r.requested_phone where id=r.customer_id;
 end if;
 v_result:=jsonb_build_object('request_id',r.request_id,'status',p_decision,
   'phone_changed',p_decision='approve','phone_ownership_evidence',p_evidence_type);
 update private.customer_phone_change_requests
   set status=case when p_decision='approve' then 'approved' else 'rejected' end,
       reviewed_by=auth.uid(),reviewed_at=clock_timestamp(),evidence_type=p_evidence_type,
       review_reason=trim(p_reason),result=v_result
   where request_id=p_request;
 insert into private.customer_phone_change_audit(request_id,actor_id,action,reason,evidence_type)
 values(p_request,auth.uid(),case when p_decision='approve' then 'approved' else 'rejected' end,
   trim(p_reason),p_evidence_type);
 return v_result;
end$$;

revoke all on function private.decide_customer_phone_change(uuid,text,text,text)
 from public,anon,authenticated,service_role;
grant execute on function private.decide_customer_phone_change(uuid,text,text,text)
 to authenticated;
notify pgrst,'reload schema';
commit;
