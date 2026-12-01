-- When HR forwards a joining form to Management, Management is told
-- (1 Dec 2026: Eswari's form was forwarded on 30 Nov and Management got no
-- alert). The app's Forward button only changed the status; the alert is
-- made here so it can't be skipped.

create or replace function public.onboarding_forwarded_alert()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  if new.status = 'hr_approved' and old.status is distinct from 'hr_approved'
     and not coalesce(new.superseded, false) then
    insert into public.notifications(type, title, body, route, target_role, source_id)
    values ('onboarding_forwarded', 'Joining form to approve',
            coalesce(nullif(btrim(new.name), ''), 'A new joiner')
              || coalesce(' — ' || nullif(btrim(new.assigned_designation), ''), '')
              || coalesce(', ' || nullif(btrim(new.assigned_department), ''), '')
              || '. HR has checked it; approving creates the account.',
            '/management/employee-onboarding', 'Management', new.id::text);
  end if;
  return new;
end;
$$;

drop trigger if exists trg_onboarding_forwarded_alert on public.onboarding_forms;
create trigger trg_onboarding_forwarded_alert
  after update of status on public.onboarding_forms
  for each row execute function public.onboarding_forwarded_alert();

-- Eswari's form, forwarded before this existed.
insert into public.notifications(type, title, body, route, target_role, source_id)
select 'onboarding_forwarded', 'Joining form to approve',
       f.name || coalesce(' — ' || nullif(btrim(f.assigned_designation), ''), '')
         || coalesce(', ' || nullif(btrim(f.assigned_department), ''), '')
         || '. HR has checked it; approving creates the account.',
       '/management/employee-onboarding', 'Management', f.id::text
  from public.onboarding_forms f
 where f.status = 'hr_approved' and not coalesce(f.superseded, false)
   and not exists (select 1 from public.notifications n
                    where n.type = 'onboarding_forwarded' and n.source_id = f.id::text);
