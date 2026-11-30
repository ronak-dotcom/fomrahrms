-- HR's weekly report #10 (Ronak, 30 Nov 2026): what happens when someone
-- doesn't check out.
--   * 7 PM: anyone still checked in for today gets a reminder.
--   * Just after midnight: a day still open is closed at the office end time
--     (or the check-in time, if later) and marked "check-out missing" for HR
--     to review. HR confirms it, or corrects the time; a correction is an HR
--     edit, so Management approves it.
-- The day counts as present either way, as it did before. Days from the
-- November cycle (from 26 Oct 2026) that are already open are closed now.

alter table public.attendance_records
  add column if not exists check_out_auto boolean not null default false,
  add column if not exists check_out_reviewed_by text not null default '',
  add column if not exists check_out_reviewed_at timestamptz;

create or replace function public.office_end_time(p_employee_id text)
returns text
language sql
stable
security definer
set search_path to 'public'
as $$
  select coalesce(
    (select nullif(o.check_out_time, '')
       from public.app_users u
       join public.department_office_timings dt on dt.department = u.department
       join public.office_timings o on o.id = dt.office_timing_id
      where u.employee_id = p_employee_id and not coalesce(o.no_fixed_timing, false)
      limit 1),
    (select nullif(o.check_out_time, '') from public.office_timings o
      where o.is_default and not coalesce(o.no_fixed_timing, false) limit 1),
    '18:30');
$$;

create or replace function public.remind_missing_checkouts()
returns integer
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  n integer;
begin
  insert into public.notifications(type, title, body, route, target_email, source_id)
  select 'checkout_reminder', 'Did you forget to check out?',
         'You checked in at ' || a.check_in_time || ' today and haven''t checked out yet. '
           || 'Please check out when you finish work.',
         case u.role when 'Manager' then '/manager/attendance/check-out'
                     when 'HR' then '/hr/attendance/check-in-out'
                     when 'Management' then '/management/attendance/check-out'
                     else '/employee/attendance/check-out' end,
         lower(u.email), a.id
    from public.attendance_records a
    join public.app_users u on u.employee_id = a.employee_id and u.active
   where a.date_iso = v_today
     and coalesce(a.check_in_time, '') <> ''
     and coalesce(a.check_out_time, '') = ''
     and not coalesce(u.exempt_from_attendance, false);
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace function public.close_missing_checkouts(p_from date default null, p_notify boolean default true)
returns integer
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  n integer;
begin
  update public.attendance_records a
     set check_out_time = greatest(public.office_end_time(a.employee_id), a.check_in_time),
         check_out_note = trim(both ' ' from coalesce(a.check_out_note, '') || ' '
                          || 'Check-out missing: closed automatically at the office end time. HR to review.'),
         check_out_auto = true
   where a.date_iso < v_today
     and a.date_iso >= coalesce(p_from, v_today - 7)
     and coalesce(a.check_in_time, '') <> ''
     and coalesce(a.check_out_time, '') = '';
  get diagnostics n = row_count;
  if n > 0 and p_notify then
    insert into public.notifications(type, title, body, route, target_role, source_id)
    values ('checkout_missing', 'Check-outs missing',
            n || case when n = 1 then ' day was' else ' days were' end
              || ' closed automatically because nobody checked out. Please review them.',
            '/hr/missing-checkouts', 'HR', 'missing-checkouts/' || v_today);
  end if;
  return n;
end;
$$;

revoke all on function public.remind_missing_checkouts() from public, anon, authenticated;
revoke all on function public.close_missing_checkouts(date, boolean) from public, anon, authenticated;

-- 7:00 PM and 12:05 AM India time.
do $$ begin
  perform cron.unschedule(jobid) from cron.job where jobname in ('checkout-reminder-7pm', 'close-missing-checkouts');
end $$;
select cron.schedule('checkout-reminder-7pm', '30 13 * * *', 'select public.remind_missing_checkouts()');
select cron.schedule('close-missing-checkouts', '35 18 * * *', 'select public.close_missing_checkouts()');

-- The November cycle's open days, once. Pay must not move.
create temporary table _before on commit drop as
  select '2026-10-25'::date ce, employee_code, net_pay from public.generate_payroll('2026-10-25')
  union all
  select '2026-11-25'::date, employee_code, net_pay from public.generate_payroll('2026-11-25');
select public.close_missing_checkouts('2026-10-26', false);
do $$
declare n int;
begin
  select count(*) into n
    from _before b
    full join (select '2026-10-25'::date ce, employee_code, net_pay from public.generate_payroll('2026-10-25')
               union all
               select '2026-11-25'::date, employee_code, net_pay from public.generate_payroll('2026-11-25')) a
      on a.ce = b.ce and a.employee_code = b.employee_code
   where a.net_pay is distinct from b.net_pay;
  if n > 0 then raise exception 'Pay moved for % people; nothing applied', n; end if;
end $$;
