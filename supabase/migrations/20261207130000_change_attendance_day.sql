-- Change one day from the Month summary calendar (Ronak, 7 Dec 2026): count
-- an absent day as CL / ML / EL / comp off or as on duty, waive a late, make
-- an unpaid leave paid (or a paid one unpaid, or another type). HR and
-- Management only. It writes the same records as everything else, so an HR
-- change is held for Management's approval by hold_hr_edit() and a
-- Management change applies at once. Returns 'applied' or 'sent'.
--
-- p_action: 'leave'       count the day as leave (p_bucket CL/ML/EL/COMP,
--                         p_portion full/first/second)
--           'on_duty'     count the day as worked (on duty)
--           'waive_late'  no late for the day
--           'leave_paid'  the leave covering the day becomes paid from
--                         p_bucket (CL/ML/EL), for the day or the whole leave
--           'leave_unpaid' the leave covering the day becomes unpaid
--           'leave_type'  the leave covering the day draws from p_bucket

create or replace function public.change_attendance_day(
  p_employee_id text, p_day date, p_action text, p_bucket text default null,
  p_portion text default 'full', p_scope text default 'day', p_reason text default '')
returns text
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  u public.app_users%rowtype;
  v_mgmt boolean := public.is_management_authority(coalesce(public.current_app_role(), ''));
  v_who text := coalesce(public.current_app_name(), '');
  v_reason text := btrim(coalesce(p_reason, ''));
  v_rec_id text := p_employee_id || '_' || to_char(p_day, 'DD-MM-YYYY');
  l public.leave_applications%rowtype;
  v_half boolean := coalesce(p_portion, 'full') <> 'full';
  v_type text;
  v_new_lop numeric;
  v_day_part numeric;
begin
  if not public.current_app_is_hr_or_mgmt() then
    raise exception 'Only HR or Management can change a day.' using errcode = '42501';
  end if;
  if v_reason = '' then
    raise exception 'A reason is needed.' using errcode = 'check_violation';
  end if;
  select * into u from public.app_users where employee_id = p_employee_id order by active desc limit 1;
  if not found then raise exception 'No employee %', p_employee_id; end if;

  if p_action = 'leave' then
    if p_bucket not in ('CL', 'ML', 'EL', 'COMP') then raise exception 'Choose CL, ML, EL or comp off.'; end if;
    if exists (select 1 from public.leave_applications x
                where x.employee_id = p_employee_id and x.granted and x.leave_type <> 'Permission'
                  and p_day between x.from_date and x.to_date) then
      raise exception 'There is already a leave on this day; change that leave instead.';
    end if;
    v_type := case p_bucket when 'CL' then 'Casual Leave' when 'ML' then 'Medical / Sick Leave'
                            when 'EL' then 'Earned Leave' else 'Comp Off' end;
    insert into public.leave_applications
      (id, employee_name, employee_id, department, leave_type, leave_bucket, from_date, to_date, days,
       is_half_day, reason, manager_status, decided_by, management_status, management_decided_by)
    values
      ('LV-' || replace(p_employee_id, '-', '') || '-' || upper(substr(md5(random()::text), 1, 10)),
       u.name, p_employee_id, coalesce(u.department, ''), v_type,
       case when p_bucket = 'COMP' then '' else p_bucket end, p_day, p_day,
       case when v_half then 0.5 else 1 end, v_half,
       v_reason || case p_portion when 'first' then ' (first half)' when 'second' then ' (second half)' else '' end
         || ' — entered by ' || v_who,
       'approved', v_who, 'approved', v_who);
    -- A half-day leave taken for a late arrival replaces that late.
    if v_half and exists (select 1 from public.attendance_records a
                           where a.id = v_rec_id and coalesce(a.check_in_time, '') <> '') then
      update public.attendance_records
         set late_waived = true, late_waiver_reason = v_reason || ' (½ ' || p_bucket || ' instead)',
             late_waived_by = v_who, late_waived_at = now()
       where id = v_rec_id;
    end if;

  elsif p_action = 'on_duty' then
    insert into public.attendance_records (id, employee_id, employee_name, date, on_duty, on_duty_reason, on_duty_set_by)
    values (v_rec_id, p_employee_id, u.name, to_char(p_day, 'DD/MM/YYYY'), true, v_reason, v_who)
    on conflict (id) do update
      set on_duty = true, on_duty_reason = excluded.on_duty_reason, on_duty_set_by = excluded.on_duty_set_by;

  elsif p_action = 'waive_late' then
    update public.attendance_records
       set late_waived = true, late_waiver_reason = v_reason, late_waived_by = v_who, late_waived_at = now()
     where id = v_rec_id;
    if not found then raise exception 'No attendance record for that day.'; end if;

  elsif p_action in ('leave_paid', 'leave_unpaid', 'leave_type') then
    select * into l from public.leave_applications x
     where x.employee_id = p_employee_id and x.granted and x.leave_type <> 'Permission'
       and p_day between x.from_date and x.to_date
     order by x.applied_on desc limit 1;
    if not found then raise exception 'No leave on this day.'; end if;
    if p_action <> 'leave_unpaid' and p_bucket not in ('CL', 'ML', 'EL') then
      raise exception 'Choose CL, ML or EL.';
    end if;
    v_day_part := case when l.is_half_day then 0.5 else 1 end;
    v_new_lop := case
      when p_action = 'leave_type' then coalesce(l.lop_days, 0)
      when p_action = 'leave_paid' and p_scope = 'leave' then 0
      when p_action = 'leave_paid' then greatest(0, coalesce(l.lop_days, 0) - v_day_part)
      when p_scope = 'leave' then l.days
      else least(l.days, coalesce(l.lop_days, 0) + v_day_part) end;
    perform public.set_leave_lop_split(
      l.id, v_new_lop,
      case when p_action = 'leave_unpaid' then null
           when l.leave_bucket = 'LOP' or p_action = 'leave_type' then p_bucket
           else coalesce(nullif(p_bucket, ''), l.leave_bucket) end,
      v_reason || ' — ' || to_char(p_day, 'DD Mon') || ' (' || v_who || ')');

  else
    raise exception 'Unknown change %', p_action;
  end if;

  return case when v_mgmt then 'applied' else 'sent' end;
end;
$$;

revoke all on function public.change_attendance_day(text, date, text, text, text, text, text) from public, anon;
grant execute on function public.change_attendance_day(text, date, text, text, text, text, text) to authenticated;
