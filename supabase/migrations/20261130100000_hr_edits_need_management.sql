-- HR's edits take effect only after Management approves (Ronak, 30 Nov 2026:
-- "whatever editing HR makes then the same should be approved by
-- management").
--
-- Applies to the records that decide attendance, leave and pay. When HR (not
-- Management) writes one of them directly, the write is held back: nothing
-- changes, the proposed change is saved in change_requests, and Management
-- is notified. Management approves (the change is then made, exactly as HR
-- proposed it) or rejects it.
--
-- Not held:
--   * HR's own attendance, leave, on-duty and attendance issues.
--   * Decisions on requests raised by employees (approving or rejecting leave,
--     on duty, attendance issues): those are approvals, not edits.
--   * Writes made by the system: nightly jobs, and the records an approval
--     itself creates (a trigger inside the approved change).
--   * Columns that don't affect attendance, leave or pay (address, phone,
--     selfie checks, notes) and new employee records.
--   * Payslips: they are worked out from the records above; publishing stays
--     with HR.
-- Late Review has its own approval (20261127130000) and is not covered here.

create table if not exists public.change_requests (
  id uuid primary key default gen_random_uuid(),
  table_name text not null,
  op text not null check (op in ('INSERT', 'UPDATE', 'DELETE')),
  row_key jsonb not null,
  old_row jsonb,
  new_row jsonb,
  changed_columns text[],
  employee_id text,
  employee_name text,
  summary text not null default '',
  reason text not null default '',
  requested_by text not null default '',
  requested_by_email text not null default '',
  requested_at timestamptz not null default now(),
  status text not null default 'pending'
    check (status in ('pending', 'approved', 'rejected', 'cancelled', 'superseded', 'failed')),
  decided_by text not null default '',
  decided_at timestamptz,
  decision_note text not null default ''
);

create index if not exists change_requests_pending_idx
  on public.change_requests (status, requested_at desc);
create index if not exists change_requests_key_idx
  on public.change_requests (table_name, row_key) where status = 'pending';

alter table public.change_requests enable row level security;
drop policy if exists change_requests_read on public.change_requests;
create policy change_requests_read on public.change_requests
  for select to authenticated using (public.current_app_is_hr_or_mgmt());
revoke all on public.change_requests from anon;
grant select on public.change_requests to authenticated;

do $$ begin
  if not exists (select 1 from pg_publication_tables
                  where pubname = 'supabase_realtime' and tablename = 'change_requests') then
    alter publication supabase_realtime add table public.change_requests;
  end if;
end $$;

-- True when the write in progress is an HR edit that must wait.
create or replace function public._hr_edit_must_wait()
returns boolean
language plpgsql
stable
security definer
set search_path to 'public'
as $$
begin
  return public.current_app_email() is not null
     and coalesce(current_setting('app.applying_change_request', true), '') <> 'on'
     and pg_trigger_depth() <= 1
     and public.current_app_is_hr_or_mgmt()
     and not public.is_management_authority(coalesce(public.current_app_role(), ''));
end;
$$;

create or replace function public._pk_columns(p_table regclass)
returns text[]
language sql
stable
as $$
  select array_agg(a.attname::text order by array_position(i.indkey::int2[], a.attnum))
    from pg_index i
    join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any(i.indkey)
   where i.indrelid = p_table and i.indisprimary;
$$;

create or replace function public._pk_where(p_pk text[], p_key jsonb)
returns text
language sql
immutable
as $$
  select string_agg(format('t.%I::text = %L', c, p_key->>c), ' and ')
    from unnest(p_pk) c;
$$;

create or replace function public._row_by_key(p_table regclass, p_key jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare v jsonb;
begin
  execute format('select to_jsonb(t) from %s t where %s limit 1',
                 p_table, public._pk_where(public._pk_columns(p_table), p_key))
     into v;
  return v;
end;
$$;

-- Friendly names for the summary Management reads.
create or replace function public._change_table_label(p_table text)
returns text
language sql
immutable
as $$
  select case p_table
    when 'attendance_records' then 'attendance'
    when 'leave_applications' then 'leave'
    when 'leave_adjustments' then 'leave balance adjustment'
    when 'salary_structures' then 'salary structure'
    when 'holidays' then 'holiday'
    when 'office_timings' then 'office timing'
    when 'department_office_timings' then 'department timing'
    when 'app_users' then 'employee record'
    when 'on_duty_requests' then 'on duty'
    when 'attendance_confirmations' then 'attendance issue'
    when 'payroll_day_adjustments' then 'paid/LOP days adjustment'
    else replace(p_table, '_', ' ') end;
$$;

-- Trigger arguments:
--   0: columns that matter on UPDATE, comma separated, or '*' for all
--   1: 'own_ok' when HR's own rows (employee_id = theirs) are not held, else '-'
--   2: operations held, e.g. 'INSERT,UPDATE,DELETE'
--   3: column holding HR's reason, or '-'
create or replace function public.hold_hr_edit()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_watch text[] := case when tg_argv[0] = '*' then null else string_to_array(tg_argv[0], ',') end;
  v_own_ok boolean := tg_argv[1] = 'own_ok';
  v_ops text[] := string_to_array(tg_argv[2], ',');
  v_reason_col text := nullif(tg_argv[3], '-');
  v_op text := tg_op;
  v_old jsonb := case when tg_op <> 'INSERT' then to_jsonb(old) end;
  v_new jsonb := case when tg_op <> 'DELETE' then to_jsonb(new) end;
  v_row jsonb;
  v_key jsonb;
  v_pk text[];
  v_changed text[];
  v_emp text;
  v_name text;
  v_who text;
  v_summary text;
  v_reason text;
  v_detail text;
  v_label text := public._change_table_label(tg_table_name);
begin
  if not (tg_op = any(v_ops)) or not public._hr_edit_must_wait() then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  v_row := coalesce(v_new, v_old);
  v_emp := nullif(v_row->>'employee_id', '');
  if v_own_ok and v_emp is not null and v_emp = public.current_app_employee_id() then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  v_pk := public._pk_columns(tg_relid);
  select jsonb_object_agg(c, v_row->c) into v_key from unnest(v_pk) c;

  -- An upsert of a row that already exists is a change to that row.
  if tg_op = 'INSERT' then
    v_old := public._row_by_key(tg_relid, v_key);
    if v_old is not null then v_op := 'UPDATE'; end if;
  end if;

  if v_op = 'UPDATE' then
    select array_agg(k order by k) into v_changed
      from jsonb_object_keys(v_new) k
     where (v_new->k) is distinct from (v_old->k)
       and (v_watch is null or k = any(v_watch))
       and k not in ('created_at', 'updated_at', 'updated_by', 'created_by');
    if v_changed is null then
      -- Nothing that matters changed: let it through as written.
      return new;
    end if;
  end if;

  select coalesce(nullif(u.name, ''), public.current_app_email()) into v_who
    from public.app_users u where lower(u.email) = public.current_app_email() limit 1;
  v_who := coalesce(v_who, public.current_app_email(), 'HR');
  v_name := coalesce(nullif(v_row->>'employee_name', ''),
                     (select u.name from public.app_users u where u.employee_id = v_emp limit 1),
                     case when tg_table_name = 'app_users' then v_row->>'name' end);
  if tg_table_name = 'app_users' then v_emp := coalesce(v_emp, v_row->>'email'); end if;
  v_reason := coalesce(btrim(v_new->>v_reason_col), '');

  if v_op = 'UPDATE' then
    select string_agg(format('%s: %s → %s', replace(c, '_', ' '),
                             coalesce(nullif(v_old->>c, ''), '(blank)'),
                             coalesce(nullif(v_new->>c, ''), '(blank)')), '; ')
      into v_detail from unnest(v_changed) c;
  end if;
  v_summary := case v_op when 'INSERT' then 'Add ' when 'UPDATE' then 'Change ' else 'Remove ' end
            || v_label
            || coalesce(' for ' || v_name, '')
            || coalesce(' — ' || coalesce(v_row->>'date', v_row->>'date_iso', v_row->>'from_date',
                                          v_row->>'cycle_label', v_row->>'holiday_date', v_row->>'name'), '')
            || coalesce(' (' || v_detail || ')', '');

  -- A newer proposal for the same record replaces the one still waiting.
  update public.change_requests
     set status = 'superseded', decided_at = now(), decision_note = 'Replaced by a newer request'
   where status = 'pending' and table_name = tg_table_name and row_key = v_key;

  insert into public.change_requests
    (table_name, op, row_key, old_row, new_row, changed_columns, employee_id, employee_name,
     summary, reason, requested_by, requested_by_email)
  values
    (tg_table_name, v_op, v_key, v_old, v_new, v_changed, v_emp, v_name,
     v_summary, v_reason, v_who, coalesce(public.current_app_email(), ''));

  -- One alert per HR person per kind of record every few minutes, so saving
  -- a list doesn't send twenty.
  if not exists (
    select 1 from public.notifications n
     where n.type = 'hr_change_request' and n.target_role = 'Management'
       and n.source_id = coalesce(public.current_app_email(), '') || '/' || tg_table_name
       and n.created_at > now() - interval '3 minutes') then
    insert into public.notifications(type, title, body, route, target_role, source_id)
    values ('hr_change_request', 'HR change needs approval',
            v_who || ': ' || v_summary || coalesce(' Reason: ' || nullif(v_reason, ''), ''),
            '/management/hr-changes', 'Management',
            coalesce(public.current_app_email(), '') || '/' || tg_table_name);
  end if;

  -- Hold the write. An UPDATE writes the row back unchanged, so the screen
  -- that saved it gets its row back rather than an error.
  return case when tg_op = 'UPDATE' then old else null end;
end;
$$;

-- Management's answer. Applies the change exactly as HR proposed it, unless
-- the record has changed since, in which case nothing is applied.
create or replace function public.decide_change_request(
  p_id uuid, p_approve boolean, p_note text default '')
returns text
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  r public.change_requests%rowtype;
  v_tbl regclass;
  v_cur jsonb;
  v_who text;
  v_err text;
  v_cols text;
  c text;
begin
  if not public.is_management_authority(coalesce(public.current_app_role(), '')) then
    raise exception 'Only Management can approve HR''s changes.' using errcode = '42501';
  end if;
  select * into r from public.change_requests where id = p_id for update;
  if not found then raise exception 'That request no longer exists.'; end if;
  if r.status <> 'pending' then raise exception 'That request has already been decided (%).', r.status; end if;
  select coalesce(nullif(u.name, ''), public.current_app_email()) into v_who
    from public.app_users u where lower(u.email) = public.current_app_email() limit 1;
  v_who := coalesce(v_who, 'Management');

  if not p_approve then
    update public.change_requests
       set status = 'rejected', decided_by = v_who, decided_at = now(), decision_note = coalesce(p_note, '')
     where id = p_id;
    insert into public.notifications(type, title, body, route, target_email, source_id)
    values ('hr_change_decided', 'Change rejected',
            'Management rejected: ' || r.summary || coalesce(' — ' || nullif(btrim(p_note), ''), ''),
            '/hr/sent-for-approval', r.requested_by_email, p_id::text);
    return 'rejected';
  end if;

  v_tbl := ('public.' || quote_ident(r.table_name))::regclass;
  begin
    perform set_config('app.applying_change_request', 'on', true);
    v_cur := public._row_by_key(v_tbl, r.row_key);
    if r.op = 'INSERT' then
      if v_cur is not null then
        raise exception 'This record has been added since the request was made.';
      end if;
      execute format('insert into %s select * from jsonb_populate_record(null::%s, $1)', v_tbl, v_tbl)
        using r.new_row;
    elsif r.op = 'UPDATE' then
      if v_cur is null then raise exception 'This record no longer exists.'; end if;
      foreach c in array r.changed_columns loop
        if (v_cur->c) is distinct from (r.old_row->c) then
          raise exception 'This record has changed since the request was made (%). Ask HR to make the change again.',
            replace(c, '_', ' ');
        end if;
      end loop;
      select string_agg(format('%I', x), ', ') into v_cols from unnest(r.changed_columns) x;
      execute format('update %s t set (%s) = (select %s from jsonb_populate_record(null::%s, $1)) where %s',
                     v_tbl, v_cols, v_cols, v_tbl,
                     public._pk_where(public._pk_columns(v_tbl), r.row_key))
        using r.new_row;
    else
      if v_cur is not null then
        execute format('delete from %s t where %s', v_tbl,
                       public._pk_where(public._pk_columns(v_tbl), r.row_key));
      end if;
    end if;
    perform set_config('app.applying_change_request', 'off', true);
  exception when others then
    v_err := sqlerrm;
    perform set_config('app.applying_change_request', 'off', true);
  end;

  if v_err is not null then
    update public.change_requests
       set status = 'failed', decided_by = v_who, decided_at = now(), decision_note = v_err
     where id = p_id;
    return 'failed: ' || v_err;
  end if;

  update public.change_requests
     set status = 'approved', decided_by = v_who, decided_at = now(), decision_note = coalesce(p_note, '')
   where id = p_id;
  insert into public.notifications(type, title, body, route, target_email, source_id)
  values ('hr_change_decided', 'Change approved',
          'Management approved: ' || r.summary, '/hr/sent-for-approval', r.requested_by_email, p_id::text);
  perform public.log_audit_event('hr_change_approved', r.table_name, coalesce(r.employee_id, ''),
    jsonb_build_object('request', p_id, 'summary', r.summary));
  return 'approved';
end;
$$;

-- HR can withdraw a request that is still waiting.
create or replace function public.cancel_change_request(p_id uuid)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  if not public.current_app_is_hr_or_mgmt() then
    raise exception 'Only HR or Management can withdraw a change.' using errcode = '42501';
  end if;
  update public.change_requests
     set status = 'cancelled', decided_at = now(), decided_by = coalesce(public.current_app_name(), '')
   where id = p_id and status = 'pending';
  return found;
end;
$$;

revoke all on function public.decide_change_request(uuid, boolean, text) from public, anon;
grant execute on function public.decide_change_request(uuid, boolean, text) to authenticated;
revoke all on function public.cancel_change_request(uuid) from public, anon;
grant execute on function public.cancel_change_request(uuid) to authenticated;
revoke all on function public.hold_hr_edit() from public, anon;

-- Which records, and which of their columns. '0' sorts first, so the hold
-- runs before any other trigger acts on the row.
do $$
declare t record;
begin
  for t in select * from (values
    ('attendance_records',
     'date,date_iso,check_in_time,check_out_time,on_duty,employee_id,late_waived', 'own_ok',
     'INSERT,UPDATE,DELETE', 'check_out_note'),
    ('leave_applications',
     'leave_type,leave_bucket,from_date,to_date,days,is_half_day,lop_days_override,permission_minutes,permission_start_time,permission_end_time,employee_id,cancelled_at',
     'own_ok', 'INSERT,UPDATE,DELETE', 'lop_override_note'),
    ('leave_adjustments', '*', '-', 'INSERT,UPDATE,DELETE', 'reason'),
    ('salary_structures', '*', '-', 'INSERT,UPDATE,DELETE', '-'),
    ('holidays', '*', '-', 'INSERT,UPDATE,DELETE', '-'),
    ('office_timings', '*', '-', 'INSERT,UPDATE,DELETE', '-'),
    ('department_office_timings', '*', '-', 'INSERT,UPDATE,DELETE', '-'),
    ('app_users',
     'date_of_joining,onroll_confirmed_at,el_eligible_at,leave_allocation,gross_pay,active,role,exempt_from_timing,exempt_from_leave_rules,exempt_from_attendance,payroll_eligible,oversight_only,permission_minutes_quota,leave_accrual_from,weekly_off_day,employee_id,department',
     '-', 'UPDATE,DELETE', '-'),
    ('on_duty_requests', '*', 'own_ok', 'INSERT,DELETE', 'reason'),
    ('attendance_confirmations', '*', 'own_ok', 'INSERT,DELETE', 'employee_note')
  ) v(tbl, cols, own, ops, reason_col)
  loop
    execute format('drop trigger if exists trg_0_hold_hr_edit on public.%I', t.tbl);
    execute format('create trigger trg_0_hold_hr_edit before insert or update or delete on public.%I '
                   'for each row execute function public.hold_hr_edit(%L, %L, %L, %L)',
                   t.tbl, t.cols, t.own, t.ops, t.reason_col);
  end loop;
end $$;

do $zzcheck$
declare v_fail text;
begin
  select string_agg(test_name, '; ') into v_fail from public.run_money_rule_tests() where not passed;
  if v_fail is not null then raise exception 'Money-rule tests failed: %', v_fail; end if;
end $zzcheck$;
