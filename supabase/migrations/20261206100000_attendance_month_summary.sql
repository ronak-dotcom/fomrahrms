-- Attendance > Month summary (Ronak, 6 Dec 2026), HR and Management only for
-- now. For a pay cycle: per person, how many days they worked, how many
-- lates and what each was adjusted against (free / permission minutes / half
-- day LOP), permissions with dates, half days with the reason, CL / ML / EL
-- with dates, and LOP. Everything comes from the rules payroll uses
-- (late_deduction_detail, leave_applications, attendance_records, the
-- day-by-day absence count); the totals are payroll's own (_payslip_figures).

-- One row per day of the cycle for one person.
create or replace function public.attendance_day_detail(p_employee_id text, p_cycle_end date)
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
  lop numeric)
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
           else 1 end
    from days x
    left join att a on a.date_iso = x.d
    left join lates lt on lt.event_date = x.d
    left join perm_charge pc on pc.event_date = x.d
    left join perms pm on pm.d = x.d
    left join lv on lv.d = x.d
   order by x.d;
end;
$$;

-- One row per person for the cycle.
drop function if exists public.attendance_month_summary(date);
create function public.attendance_month_summary(p_cycle_end date)
returns table(
  employee_id text, employee_name text, department text,
  working_days integer, days_worked numeric, payable_days numeric, days_lost numeric,
  lates integer, lates_free integer, lates_adjusted integer, late_minutes_adjusted integer,
  lates_half_day integer, late_lop numeric, late_decision text,
  permissions integer, permission_minutes integer, permission_lop numeric,
  half_days integer,
  cl_used numeric, ml_used numeric, el_used numeric, comp_off_used numeric, unpaid_leave numeric,
  absent_days numeric,
  late_dates jsonb, permission_dates jsonb, half_day_dates jsonb, leave_dates jsonb,
  days_adjustment numeric, days_adjustment_reason text, days_adjustment_pending numeric)
language plpgsql
stable
security definer
set search_path to 'public'
as $$
#variable_conflict use_column
begin
  if not public.current_app_is_hr_or_mgmt() then
    raise exception 'Only HR or Management can see the month summary' using errcode = '42501';
  end if;
  return query
  with r as (select * from public.attendance_cycle_report(p_cycle_end, null)),
       f as (select * from public._payslip_figures(p_cycle_end))
  select r.employee_code, r.employee_name, r.department,
         r.total_working_days,
         coalesce(f.days_present, r.days_worked)::numeric,
         f.payable_days, f.days_lost,
         s.lates, s.lates_free, s.lates_adj, s.late_mins, s.lates_half,
         f.late_lop,
         (select d.action from public.late_lop_decisions d
           where d.employee_id = r.employee_code
             and d.cycle_label = public.attendance_cycle_label(public.attendance_cycle_end(p_cycle_end))
             and coalesce(d.status, 'approved') = 'approved' limit 1),
         s.perms, s.perm_mins, f.permission_lop,
         s.halfs,
         f.cl_used, f.ml_used, f.el_used, f.comp_off_used, f.leave_lop,
         s.absent,
         s.late_dates, s.perm_dates, s.half_dates, s.leave_dates,
         adj.lop_days, adj.reason, (cr.new_row->>'lop_days')::numeric
    from r
    left join f on f.employee_id = r.employee_code
    left join public.payroll_day_adjustments adj
      on adj.employee_id = r.employee_code
     and adj.cycle_label = public.attendance_cycle_label(public.attendance_cycle_end(p_cycle_end))
    left join lateral (
      select c.new_row from public.change_requests c
       where c.status = 'pending' and c.table_name = 'payroll_day_adjustments'
         and c.row_key->>'employee_id' = r.employee_code
         and c.row_key->>'cycle_label' = public.attendance_cycle_label(public.attendance_cycle_end(p_cycle_end))
       order by c.requested_at desc limit 1) cr on true
    cross join lateral (
      select count(*) filter (where dd.late_minutes is not null)::int as lates,
             count(*) filter (where dd.late_treatment = 'free')::int as lates_free,
             count(*) filter (where dd.late_treatment = 'permission')::int as lates_adj,
             coalesce(sum(dd.late_charged_minutes) filter (where dd.late_treatment = 'permission'), 0)::int as late_mins,
             count(*) filter (where dd.late_treatment = 'half_day_lop')::int as lates_half,
             count(*) filter (where dd.permission_minutes is not null)::int as perms,
             coalesce(sum(dd.permission_minutes), 0)::int as perm_mins,
             count(*) filter (where dd.half_day)::int as halfs,
             coalesce(sum(case when dd.day_type = 'absent' then 1 else 0 end), 0)::numeric as absent,
             coalesce(jsonb_agg(jsonb_build_object('d', dd.day, 'min', dd.late_minutes,
                        'how', dd.late_treatment, 'charged', dd.late_charged_minutes) order by dd.day)
                      filter (where dd.late_minutes is not null), '[]') as late_dates,
             coalesce(jsonb_agg(jsonb_build_object('d', dd.day, 'min', dd.permission_minutes,
                        'over', dd.permission_over) order by dd.day)
                      filter (where dd.permission_minutes is not null), '[]') as perm_dates,
             coalesce(jsonb_agg(jsonb_build_object('d', dd.day, 'why', dd.half_day_reason) order by dd.day)
                      filter (where dd.half_day), '[]') as half_dates,
             coalesce(jsonb_agg(jsonb_build_object('d', dd.day, 'bucket', dd.leave_bucket,
                        'portion', dd.leave_portion, 'lop', dd.leave_lop, 'type', dd.leave_type) order by dd.day)
                      filter (where dd.leave_bucket is not null), '[]') as leave_dates
        from public.attendance_day_detail(r.employee_code, p_cycle_end) dd
    ) s
   order by r.employee_name;
end;
$$;

revoke all on function public.attendance_day_detail(text, date) from public, anon;
grant execute on function public.attendance_day_detail(text, date) to authenticated;
revoke all on function public.attendance_month_summary(date) from public, anon;
grant execute on function public.attendance_month_summary(date) to authenticated;
