-- The line on the sign-in screen, one per month, editable by Management in
-- Settings > Sign-in quotes without a code change (Ronak, 2 Dec 2026). It
-- replaces the fixed "You are infinity itself" tagline. The sign-in screen is
-- shown before anyone is signed in, so the quotes (and nothing else) are
-- readable with the public key.

create table if not exists public.signin_quotes (
  month smallint primary key check (month between 1 and 12),
  quote text not null check (char_length(btrim(quote)) between 1 and 160),
  updated_by text not null default '',
  updated_at timestamptz not null default now()
);

alter table public.signin_quotes enable row level security;
drop policy if exists signin_quotes_read on public.signin_quotes;
create policy signin_quotes_read on public.signin_quotes
  for select to anon, authenticated using (true);
drop policy if exists signin_quotes_write on public.signin_quotes;
create policy signin_quotes_write on public.signin_quotes
  for all to authenticated
  using (public.is_management_authority(coalesce(public.current_app_role(), '')))
  with check (public.is_management_authority(coalesce(public.current_app_role(), '')));
revoke all on public.signin_quotes from anon, authenticated;
grant select on public.signin_quotes to anon, authenticated;
grant insert, update, delete on public.signin_quotes to authenticated;

insert into public.signin_quotes(month, quote, updated_by) values
  (1,  'Every great layout starts with people who believe in it. Thank you for being one of them.', 'default'),
  (2,  'Your work today helps a family find their plot of land tomorrow.', 'default'),
  (3,  'Every new layout we open is a new chance for you to grow with us.', 'default'),
  (4,  'Good teams, like good land, grow stronger with care.', 'default'),
  (5,  'Take pride in your work. Families remember the people who helped them.', 'default'),
  (6,  'Your ideas shape our layouts as much as the plans do.', 'default'),
  (7,  'Look after yourself. A rested team builds better communities.', 'default'),
  (8,  'Every plot we hand over carries a little of your effort.', 'default'),
  (9,  'Learn something new this month. Growth is the best layout of all.', 'default'),
  (10, 'Thank you for showing up. Our customers'' dreams rest on your work.', 'default'),
  (11, 'Small things done well every day make a lasting community.', 'default'),
  (12, 'Celebrate the year you helped build, and the people you built it with.', 'default')
on conflict (month) do nothing;
