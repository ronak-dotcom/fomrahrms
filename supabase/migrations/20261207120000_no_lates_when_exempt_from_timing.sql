-- No lates for people exempt from office timing (Ronak, 7 Dec 2026: "For
-- Ronak there is no late applicable"). late_deduction_detail() ignored the
-- exempt_from_timing flag that the late-coming report already respects.
-- Today this affects only Ronak, who is not on payroll, so no pay moves.

create temporary table _before on commit drop as
  select '2026-10-25'::date ce, employee_code, net_pay from public.generate_payroll('2026-10-25')
  union all select '2026-11-25'::date, employee_code, net_pay from public.generate_payroll('2026-11-25');

do $$
declare v text;
begin
  v := pg_get_functiondef('public.late_deduction_detail'::regproc);
  v := replace(v, $a$       and coalesce(a.on_duty, false) = false
$a$, $b$       and coalesce(a.on_duty, false) = false
       and not coalesce(u.exempt_from_timing, false)   -- no office timing, no lates
$b$);
  if v not like '%no office timing, no lates%' then raise exception 'patch did not apply'; end if;
  execute v;
end $$;

do $$
declare n int;
begin
  select count(*) into n
    from _before b
    join (select '2026-10-25'::date ce, employee_code, net_pay from public.generate_payroll('2026-10-25')
          union all select '2026-11-25'::date, employee_code, net_pay from public.generate_payroll('2026-11-25')) a
      on a.ce = b.ce and a.employee_code = b.employee_code
   where a.net_pay is distinct from b.net_pay;
  if n > 0 then raise exception 'Pay moved for % people; nothing applied', n; end if;
end $$;

do $zzcheck$
declare v_fail text;
begin
  select string_agg(test_name, '; ') into v_fail from public.run_money_rule_tests() where not passed;
  if v_fail is not null then raise exception 'Money-rule tests failed: %', v_fail; end if;
end $zzcheck$;
