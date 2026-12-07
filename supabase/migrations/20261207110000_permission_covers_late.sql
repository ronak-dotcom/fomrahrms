-- A late covered by a permission is not charged twice (Ronak, 7 Dec 2026).
-- Princy on 30 Oct came in at 09:38 with an approved permission for
-- 09:30-10:00: the late took 30 minutes from her allowance and the
-- permission another 30. From the November 2026 cycle, a late is not
-- counted (not charged, and not one of the 3 free lates) when an approved
-- permission that day starts at or before office time and ends no more than
-- the grace minutes before the check-in. The permission's own minutes still
-- come off the allowance. October is unchanged.

create temporary table _before on commit drop as
  select '2026-10-25'::date ce, employee_code, net_pay from public.generate_payroll('2026-10-25')
  union all select '2026-11-25'::date, employee_code, net_pay from public.generate_payroll('2026-11-25');

do $$
declare v text;
begin
  v := pg_get_functiondef('public.late_deduction_detail'::regproc);
  v := replace(v, $a$       and coalesce(a.on_duty, false) = false
$a$, $b$       and coalesce(a.on_duty, false) = false
       -- From the November 2026 cycle: a late covered by an approved
       -- permission for that morning is not charged again.
       and not (public.attendance_cycle_end(p_date) >= date '2026-11-25'
                and exists (select 1 from leave_applications pl
                             where pl.employee_id = a.employee_id and pl.leave_type = 'Permission'
                               and pl.from_date = a.date_iso
                               and case when pl.management_status <> 'pending'
                                        then pl.management_status else pl.manager_status end = 'approved'
                               and coalesce(pl.permission_start_time, '') <> ''
                               and pl.permission_start_time <= coalesce(o.check_in_time, '09:30')
                               and a.check_in_time <= to_char((pl.permission_end_time || ':00')::time
                                                      + make_interval(mins => coalesce(o.grace_minutes, 10)), 'HH24:MI')))
$b$);
  if v not like '%is not charged again%' then raise exception 'late_deduction_detail patch did not apply'; end if;
  execute v;
end $$;

do $$
declare n_oct int; v_moved text;
begin
  select count(*) into n_oct
    from _before b join public.generate_payroll('2026-10-25') a on a.employee_code = b.employee_code
   where b.ce = '2026-10-25' and a.net_pay is distinct from b.net_pay;
  if n_oct > 0 then raise exception 'October pay moved for % people; nothing applied', n_oct; end if;
  select string_agg(b.employee_code, ',' order by b.employee_code) into v_moved
    from _before b join public.generate_payroll('2026-11-25') a on a.employee_code = b.employee_code
   where b.ce = '2026-11-25' and a.net_pay is distinct from b.net_pay;
  if coalesce(v_moved, '') <> 'FD-04,FD-05,FHIPL-29' then
    raise exception 'Unexpected November changes (%); nothing applied', v_moved;
  end if;
end $$;

do $zzcheck$
declare v_fail text;
begin
  select string_agg(test_name, '; ') into v_fail from public.run_money_rule_tests() where not passed;
  if v_fail is not null then raise exception 'Money-rule tests failed: %', v_fail; end if;
end $zzcheck$;
