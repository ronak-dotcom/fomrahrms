-- App usage (Ronak, 8 Dec 2026): which screens people open, so Management
-- can see what is used beyond check-in and check-out. Only the screen's path,
-- the person, their role and the time are kept; nothing typed on the screen.

create table if not exists public.screen_views (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  employee_id text,
  role text,
  screen text not null,
  platform text
);
create index if not exists screen_views_at_idx on public.screen_views (at);

alter table public.screen_views enable row level security;
revoke all on public.screen_views from public, anon, authenticated;

-- The app sends a batch: [{"screen": "/leave/apply", "at": "...", "platform": "android"}, ...]
create or replace function public.log_screen_views(p_events jsonb)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_emp text := public.current_app_employee_id();
  v_role text := public.current_app_role();
begin
  if auth.uid() is null or jsonb_typeof(p_events) <> 'array' then
    return;
  end if;
  insert into public.screen_views (at, employee_id, role, screen, platform)
  select least(now(), greatest(now() - interval '1 day',
                 coalesce((e->>'at')::timestamptz, now()))),
         v_emp, v_role,
         left(e->>'screen', 120),
         left(e->>'platform', 20)
    from jsonb_array_elements(p_events) e
   where coalesce(e->>'screen', '') <> ''
   limit 50;
end;
$$;
revoke all on function public.log_screen_views(jsonb) from public, anon;
grant execute on function public.log_screen_views(jsonb) to authenticated;

-- Management only: visits and people per screen and role in a date range.
create or replace function public.screen_usage_summary(p_from date, p_to date)
returns table(screen text, role text, visits bigint, people bigint)
language plpgsql
stable
security definer
set search_path to 'public'
as $$
begin
  if lower(coalesce(public.current_app_role(), '')) <> 'management' then
    raise exception 'Only Management can see app usage' using errcode = '42501';
  end if;
  return query
  select v.screen, coalesce(v.role, '?'), count(*), count(distinct v.employee_id)
    from public.screen_views v
   where (v.at at time zone 'Asia/Kolkata')::date between p_from and p_to
   group by 1, 2;
end;
$$;
revoke all on function public.screen_usage_summary(date, date) from public, anon;
grant execute on function public.screen_usage_summary(date, date) to authenticated;

-- People who opened the app on each day, for the headline numbers.
create or replace function public.screen_usage_daily(p_from date, p_to date)
returns table(day date, people bigint, visits bigint)
language plpgsql
stable
security definer
set search_path to 'public'
as $$
begin
  if lower(coalesce(public.current_app_role(), '')) <> 'management' then
    raise exception 'Only Management can see app usage' using errcode = '42501';
  end if;
  return query
  select (v.at at time zone 'Asia/Kolkata')::date, count(distinct v.employee_id), count(*)
    from public.screen_views v
   where (v.at at time zone 'Asia/Kolkata')::date between p_from and p_to
   group by 1 order by 1;
end;
$$;
revoke all on function public.screen_usage_daily(date, date) from public, anon;
grant execute on function public.screen_usage_daily(date, date) to authenticated;
