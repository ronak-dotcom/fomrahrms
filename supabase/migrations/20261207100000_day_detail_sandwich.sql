-- Month summary calendar (7 Dec 2026): attendance_day_detail() also says
-- which days are sandwich days, a weekly off or holiday counted as leave.

drop function if exists public.attendance_day_detail(text, date);
create function public.attendance_day_detail(p_employee_id text, p_cycle_end date)
returns table(
  day date, weekday text, check_in text, check_out text,
  day_type text,              -- present / on_duty / leave / absent / off / holiday / not_employed / upcoming
  late_minutes integer,       -- minutes late, when late
  late_treatment text,        -- free / permission / half_day_lop / waived
  late_charged_minutes integer,
  permission_minutes integer, -- permission taken that day
  permission_over boolean,    -- taken after the 2-hour allowance ran out
  leave_type text, leave_bucket text, leave_portion numeric, leave_lop numeric,
  half_day boolean, half_day_reason text,
  lop numeric,
  sandwich boolean)           -- a weekly off / holiday counted as leave
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  v_cs date := public.attendance_cycle_start(p_cycle_end);
  v_ce date := public.attendance_cycle_end(p_cycle_end);
  v_name text;
  v_doj date;
  v_lwd date;
  v_until date;
begin
  if not public.current_app_is_hr_or_mgmt() then
    raise exception 'Only HR or Management can see the month summary' using errcode = '42501';
  end if;
  select u.name, nullif(u.date_of_joining, '')::date into v_name, v_doj
    from public.app_users u where u.employee_id = p_employee_id
   order by u.active desc limit 1;
  v_lwd := public.employee_last_working_day(p_employee_id);
  v_until := public.payroll_absence_until(v_cs, v_ce);

  return query
  with days as (
    select g::date as d from generate_series(v_cs, v_ce, interval '1 day') g
  ),
  att as (
    select distinct on (a.date_iso) a.date_iso, a.check_in_time, a.check_out_time,
           coalesce(a.on_duty, false) as on_duty, coalesce(a.late_waived, false) as waived
      from public.attendance_records a
     where a.employee_id = p_employee_id and a.date_iso between v_cs and v_ce
     order by a.date_iso, (coalesce(a.check_in_time, '') <> '') desc
  ),
  ld as (select * from public.late_deduction_detail(p_employee_id, v_ce)),
  lates as (select x.event_date, x.minutes_late, x.charged_minutes, x.half_day_lop
              from ld x where x.kind = 'late'),
  perm_charge as (select x.event_date, sum(x.charged_minutes)::int as charged
                    from ld x where x.kind = 'permission' group by x.event_date),
  perms as (
    select l.from_date as d, sum(coalesce(l.permission_minutes, 0))::int as mins
      from public.leave_applications l
     where l.employee_id = p_employee_id and l.granted and l.leave_type = 'Permission'
       and l.from_date between v_cs and v_ce
     group by l.from_date
  ),
  lv as (
    select x.d,
           string_agg(l.leave_type, ', ') as ltype,
           string_agg(distinct case when l.leave_type ilike '%comp%off%' then 'Comp off'
                                    when l.leave_bucket in ('CL', 'ML', 'EL', 'LOP') then l.leave_bucket
                                    when l.leave_type ilike '%medical%' or l.leave_type ilike '%sick%' then 'ML'
                                    when l.leave_type ilike '%earned%' then 'EL'
                                    when l.leave_type ilike '%lop%' then 'LOP'
                                    else 'CL' end, '+') as bucket,
           least(1, sum(case when l.is_half_day then 0.5 else 1 end))::numeric as portion,
           least(1, sum(case when l.is_half_day then 0.5 else 1 end
                        * least(1, coalesce(l.lop_days, 0) / nullif(l.days, 0))))::numeric as lopp
      from days x
      join public.leave_applications l
        on l.employee_id = p_employee_id and l.granted and l.leave_type <> 'Permission'
       and x.d between l.from_date and l.to_date
     group by x.d
  )
  select x.d,
         to_char(x.d, 'Dy'),
         nullif(a.check_in_time, ''),
         nullif(a.check_out_time, ''),
         case
           when (v_doj is not null and x.d < v_doj) or (v_lwd is not null and x.d > v_lwd) then 'not_employed'
           when coalesce(a.check_in_time, '') <> '' then 'present'
           when a.on_duty then 'on_duty'
           when lv.d is not null then 'leave'
           when exists (select 1 from public.holidays h where h.holiday_date = x.d) then 'holiday'
           when public.is_non_working_day(v_name, x.d) then 'off'
           when x.d > v_until then 'upcoming'
           else 'absent' end,
         lt.minutes_late,
         case when lt.event_date is null then (case when a.waived then 'waived' end)
              when lt.half_day_lop then 'half_day_lop'
              when lt.charged_minutes > 0 then 'permission'
              else 'free' end,
         lt.charged_minutes,
         pm.mins,
         (pm.mins is not null and coalesce(pc.charged, 0) < pm.mins),
         lv.ltype, lv.bucket, lv.portion, lv.lopp,
         -- Half a day: half-day leave, or a late after the allowance ran out.
         (lv.portion = 0.5 or coalesce(lt.half_day_lop, false)),
         case when lv.portion = 0.5 then '½ ' || lv.bucket
              when coalesce(lt.half_day_lop, false) then '½ LOP (late)' end,
         -- Unpaid for the day, as payroll counts it.
         case
           when (v_doj is not null and x.d < v_doj) or (v_lwd is not null and x.d > v_lwd) then 0
           when coalesce(a.check_in_time, '') <> '' or a.on_duty then
             coalesce(lv.lopp, 0) + case when coalesce(lt.half_day_lop, false) then 0.5 else 0 end
           when lv.d is not null then
             coalesce(lv.lopp, 0)
             + case when lv.portion < 1 and not public.is_non_working_day(v_name, x.d) and x.d <= v_until
                    then 1 - lv.portion else 0 end
           when public.is_non_working_day(v_name, x.d) or x.d > v_until then 0
           else 1 end,
         (lv.d is not null and coalesce(a.check_in_time, '') = '' and public.is_non_working_day(v_name, x.d))
    from days x
    left join att a on a.date_iso = x.d
    left join lates lt on lt.event_date = x.d
    left join perm_charge pc on pc.event_date = x.d
    left join perms pm on pm.d = x.d
    left join lv on lv.d = x.d
   order by x.d;
end;
$$;

revoke all on function public.attendance_day_detail(text, date) from public, anon;
grant execute on function public.attendance_day_detail(text, date) to authenticated;
