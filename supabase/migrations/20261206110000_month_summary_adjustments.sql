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

revoke all on function public.attendance_month_summary(date) from public, anon;
grant execute on function public.attendance_month_summary(date) to authenticated;
