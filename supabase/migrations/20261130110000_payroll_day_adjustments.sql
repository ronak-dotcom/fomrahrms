-- HR's weekly report #3 (Ronak, 30 Nov 2026): HR can adjust a person's paid
-- or LOP days for a cycle directly on the salary master sheet, with a
-- reason; like every HR edit it takes effect once Management approves.
--
-- lop_days > 0 adds LOP days (fewer paid days); < 0 takes LOP days off (more
-- paid days). Payroll adds it to the days lost, never going below 0 or past
-- the days the person was employed in the cycle. One adjustment per person
-- per cycle; editing it replaces it. No adjustments exist for October, so
-- October's figures cannot move.

create table if not exists public.payroll_day_adjustments (
  employee_id text not null,
  cycle_label text not null,
  lop_days numeric not null check (lop_days between -31 and 31 and lop_days * 2 = round(lop_days * 2)),
  reason text not null check (btrim(reason) <> ''),
  created_by text not null default '',
  created_at timestamptz not null default now(),
  primary key (employee_id, cycle_label)
);

alter table public.payroll_day_adjustments enable row level security;
drop policy if exists payroll_day_adjustments_read on public.payroll_day_adjustments;
create policy payroll_day_adjustments_read on public.payroll_day_adjustments
  for select to authenticated using (public.current_app_is_hr_or_mgmt());
drop policy if exists payroll_day_adjustments_write on public.payroll_day_adjustments;
create policy payroll_day_adjustments_write on public.payroll_day_adjustments
  for all to authenticated
  using (public.current_app_is_hr_or_mgmt()) with check (public.current_app_is_hr_or_mgmt());
revoke all on public.payroll_day_adjustments from anon;
grant select, insert, update, delete on public.payroll_day_adjustments to authenticated;

drop trigger if exists trg_0_hold_hr_edit on public.payroll_day_adjustments;
create trigger trg_0_hold_hr_edit before insert or update or delete on public.payroll_day_adjustments
  for each row execute function public.hold_hr_edit('*', '-', 'INSERT,UPDATE,DELETE', 'reason');

-- Draft payslips follow it, as they follow Late Review.
do $$
declare v text;
begin
  v := pg_get_functiondef('public.trg_payslip_drafts_follow'::regproc);
  v := replace(v, $a$elsif tg_table_name = 'late_lop_decisions' then$a$,
                  $b$elsif tg_table_name in ('late_lop_decisions', 'payroll_day_adjustments') then$b$);
  if v not like '%payroll_day_adjustments%' then raise exception 'drafts-follow patch did not apply'; end if;
  execute v;
end $$;
drop trigger if exists trg_payslip_drafts_follow on public.payroll_day_adjustments;
create trigger trg_payslip_drafts_follow after insert or update or delete on public.payroll_day_adjustments
  for each row execute function public.trg_payslip_drafts_follow();

create or replace function public.payroll_day_adjustment(p_employee_id text, p_cycle_end date)
returns numeric
language sql
stable
security definer
set search_path to 'public'
as $$
  select coalesce((select a.lop_days from public.payroll_day_adjustments a
                    where a.employee_id = p_employee_id
                      and a.cycle_label = public.attendance_cycle_label(p_cycle_end)), 0);
$$;

-- Engine: add it to the days lost; the master sheet keeps it out of the
-- absence column so it shows on its own.
create temporary table _before on commit drop as
  select '2026-10-25'::date ce, employee_code, net_pay, days_lost from public.generate_payroll('2026-10-25')
  union all
  select '2026-11-25'::date, employee_code, net_pay, days_lost from public.generate_payroll('2026-11-25');

do $$
declare v text;
begin
  v := pg_get_functiondef('public.generate_payroll'::regproc);
  v := replace(v,
    $a$           + c.lop_days + c.perm_lop + c.late_lop as days_lost$a$,
    $b$           + c.lop_days + c.perm_lop + c.late_lop
           -- HR's adjustment for the cycle, once Management approved it.
           + public.payroll_day_adjustment(c.employee_code, c.cycle_end_) as days_lost$b$);
  v := replace(v,
    $a$final as (select l.*, greatest(0, l.eligible_days - l.days_lost) as nowd from lost l)$a$,
    $b$final as (select l.*, greatest(0, least(l.eligible_days, l.eligible_days - l.days_lost)) as nowd from lost l)$b$);
  if v not like '%payroll_day_adjustment(c.employee_code%' or v not like '%least(l.eligible_days%' then
    raise exception 'generate_payroll patch did not apply';
  end if;
  execute v;

  v := pg_get_functiondef('public._salary_master_sheet'::regproc);
  v := replace(v,
    $a$case when k.on_payroll or k.pub then v.lost - v.llop - v.ltlop - v.pmlop end,$a$,
    $b$case when k.on_payroll or k.pub
              then v.lost - v.llop - v.ltlop - v.pmlop
                   - case when k.pub then 0 else public.payroll_day_adjustment(r.employee_code, b.ce) end end,$b$);
  if v not like '%payroll_day_adjustment(r.employee_code%' then
    raise exception '_salary_master_sheet patch did not apply';
  end if;
  execute v;
end $$;

do $$
declare n int;
begin
  select count(*) into n
    from _before b
    full join (select '2026-10-25'::date ce, employee_code, net_pay, days_lost from public.generate_payroll('2026-10-25')
               union all
               select '2026-11-25'::date, employee_code, net_pay, days_lost from public.generate_payroll('2026-11-25')) a
      on a.ce = b.ce and a.employee_code = b.employee_code
   where (a.net_pay, a.days_lost) is distinct from (b.net_pay, b.days_lost);
  if n > 0 then raise exception 'Payroll figures moved for % people; nothing applied', n; end if;
end $$;

-- Master sheet: the adjustment in force, and one waiting for Management.
drop function if exists public.salary_master_sheet(date);
create function public.salary_master_sheet(p_cycle_end date)
returns table(
  employee_id text, employee_name text, designation text, department text, date_of_joining text,
  bank_account text, ifsc text, pf_number text, esi_number text,
  cycle_start date, cycle_end date, cycle_days integer, working_days integer, days_present integer,
  cl_used numeric, ml_used numeric, el_used numeric, comp_off_used numeric, lop_leave numeric,
  absence_lop numeric, leave_lop numeric, late_lop numeric, permission_lop numeric,
  days_lost numeric, payable_days numeric,
  monthly_gross numeric, fixed_basic numeric, fixed_da numeric, fixed_hra numeric,
  fixed_conveyance numeric, fixed_other_allowance numeric, fixed_educational numeric, fixed_lta numeric,
  basic numeric, da numeric, hra numeric, conveyance numeric, other_allowance numeric,
  educational numeric, lta numeric, gross_earned numeric, lop_amount numeric,
  epf numeric, esi numeric, professional_tax numeric, tds numeric, total_deductions numeric,
  rounded_off numeric, net_pay numeric,
  payslip_status text, payslip_version integer, live_net_pay numeric, records_changed boolean,
  absence_counted_to date,
  cl_opening numeric, cl_availed numeric, cl_closing numeric,
  ml_opening numeric, ml_availed numeric, ml_closing numeric,
  el_opening numeric, el_availed numeric, el_closing numeric,
  permission_count integer, permission_minutes integer,
  days_adjustment numeric, days_adjustment_reason text,
  days_adjustment_pending numeric, days_adjustment_pending_reason text, days_adjustment_pending_by text)
language plpgsql
stable
security definer
set search_path to 'public'
as $$
#variable_conflict use_column
begin
  if not public.current_app_is_hr_or_mgmt() then
    raise exception 'Only HR or Management can see the salary master sheet' using errcode = '42501';
  end if;
  return query
    with f as (select x.employee_id as eid, x.leave_details as ld,
                      x.permission_count as pc, x.permission_minutes as pm
                 from public._payslip_figures(p_cycle_end) x),
         ps as (select distinct on (y.employee_id) y.employee_id as eid, y.leave_details as ld,
                       y.permission_count as pc, y.permission_minutes as pm
                  from public.payslips y
                 where y.month_year = public.attendance_cycle_label(public.attendance_cycle_end(p_cycle_end))
                   and y.status = 'published'
                 order by y.employee_id, y.version desc)
    select m.*,
           (b.cl->>'opening')::numeric, (b.cl->>'taken')::numeric,
           (b.cl->>'opening')::numeric - (b.cl->>'taken')::numeric,
           (b.ml->>'opening')::numeric, (b.ml->>'taken')::numeric,
           (b.ml->>'opening')::numeric - (b.ml->>'taken')::numeric,
           (b.el->>'opening')::numeric, (b.el->>'taken')::numeric,
           (b.el->>'opening')::numeric - (b.el->>'taken')::numeric,
           case when m.payslip_status = 'published' and ps.eid is not null then ps.pc else f.pc end,
           case when m.payslip_status = 'published' and ps.eid is not null then ps.pm else f.pm end,
           adj.lop_days, adj.reason,
           (cr.new_row->>'lop_days')::numeric, cr.reason, cr.requested_by
      from public._salary_master_sheet(p_cycle_end) m
      left join f on f.eid = m.employee_id
      left join ps on ps.eid = m.employee_id
      left join public.payroll_day_adjustments adj
        on adj.employee_id = m.employee_id
       and adj.cycle_label = public.attendance_cycle_label(public.attendance_cycle_end(p_cycle_end))
      left join lateral (
        select c.new_row, c.reason, c.requested_by
          from public.change_requests c
         where c.status = 'pending' and c.table_name = 'payroll_day_adjustments'
           and c.row_key->>'employee_id' = m.employee_id
           and c.row_key->>'cycle_label' = public.attendance_cycle_label(public.attendance_cycle_end(p_cycle_end))
         order by c.requested_at desc limit 1) cr on true
      cross join lateral (
        select case when m.payslip_status = 'published' and coalesce(ps.ld, '') like '[%'
                    then ps.ld::jsonb else f.ld end as ld) k
      cross join lateral (
        select (select e from jsonb_array_elements(coalesce(k.ld, '[]'::jsonb)) e where e->>'type' = 'CL' limit 1) as cl,
               (select e from jsonb_array_elements(coalesce(k.ld, '[]'::jsonb)) e where e->>'type' = 'ML' limit 1) as ml,
               (select e from jsonb_array_elements(coalesce(k.ld, '[]'::jsonb)) e where e->>'type' = 'EL' limit 1) as el) b
     order by m.employee_id;
end;
$$;

revoke all on function public.salary_master_sheet(date) from public, anon;
grant execute on function public.salary_master_sheet(date) to authenticated;

do $zzcheck$
declare v_fail text;
begin
  select string_agg(test_name, '; ') into v_fail from public.run_money_rule_tests() where not passed;
  if v_fail is not null then raise exception 'Money-rule tests failed: %', v_fail; end if;
end $zzcheck$;
