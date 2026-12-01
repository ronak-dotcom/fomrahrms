-- Privacy fix (1 Dec 2026). Found while checking Eswari's joining form:
--   * Database views ran with their owner's rights, so the table rules didn't
--     apply to them, and the public (anon) key could read them. Anyone with
--     the app's public key could read every joining form (Aadhaar, address,
--     phone), the employee table (salary, date of birth, address, password
--     hashes, reset and activation codes) and gross pay.
--   * Every signed-in user could read and change every joining form.
-- Now: views follow the rules of the tables they read (security_invoker) and
-- the public key has no access to them; joining forms are visible to HR and
-- Management, the person themselves and their manager, and changed only by
-- HR / Management (and the person, for their own photo and activation).
-- New joiners still fill in the form through the existing token functions,
-- which are unaffected.

do $$
declare r record;
begin
  for r in
    select c.relname
      from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind = 'v'
  loop
    execute format('alter view public.%I set (security_invoker = on)', r.relname);
    execute format('revoke all on public.%I from anon', r.relname);
  end loop;
end $$;

drop policy if exists authenticated_full_access on public.onboarding_forms;
drop policy if exists onboarding_forms_read on public.onboarding_forms;
drop policy if exists onboarding_forms_insert on public.onboarding_forms;
drop policy if exists onboarding_forms_update on public.onboarding_forms;
drop policy if exists onboarding_forms_delete on public.onboarding_forms;

create policy onboarding_forms_read on public.onboarding_forms
  for select to authenticated
  using (public.current_app_is_hr_or_mgmt()
         or lower(coalesce(assigned_email, '')) = public.current_app_email()
         or (coalesce(assigned_emp_id, '') <> '' and assigned_emp_id = public.current_app_employee_id())
         or public.app_manages(name));

create policy onboarding_forms_insert on public.onboarding_forms
  for insert to authenticated
  with check (public.current_app_is_hr_or_mgmt());

create policy onboarding_forms_update on public.onboarding_forms
  for update to authenticated
  using (public.current_app_is_hr_or_mgmt()
         or lower(coalesce(assigned_email, '')) = public.current_app_email()
         or (coalesce(assigned_emp_id, '') <> '' and assigned_emp_id = public.current_app_employee_id()))
  with check (public.current_app_is_hr_or_mgmt()
         or lower(coalesce(assigned_email, '')) = public.current_app_email()
         or (coalesce(assigned_emp_id, '') <> '' and assigned_emp_id = public.current_app_employee_id()));

create policy onboarding_forms_delete on public.onboarding_forms
  for delete to authenticated
  using (public.current_app_is_hr_or_mgmt());

revoke all on public.onboarding_forms from anon;

-- Birthdays on everyone's home screen came from joining forms; only the name
-- and date of birth are needed for that.
create or replace function public.onboarding_birthdays()
returns table(name text, assigned_emp_id text, date_of_birth text, submitted_at timestamptz)
language sql
stable
security definer
set search_path to 'public'
as $$
  select f.name, f.assigned_emp_id,
         coalesce(nullif(f.form_data->>'date_of_birth', ''), f.date_of_birth::text),
         f.submitted_at
    from public.onboarding_forms f
   where f.status = 'access_granted'
     and auth.role() = 'authenticated'
   order by f.submitted_at desc;
$$;
revoke all on function public.onboarding_birthdays() from public, anon;
grant execute on function public.onboarding_birthdays() to authenticated;
