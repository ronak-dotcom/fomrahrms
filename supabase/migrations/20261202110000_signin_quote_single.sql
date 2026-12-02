-- One sign-in quote that stays until Management changes it (Ronak, 2 Dec
-- 2026), instead of one per month. Kept in signin_quotes as row 0; the
-- monthly rows are removed. Starts with the December line.

alter table public.signin_quotes drop constraint if exists signin_quotes_month_check;
insert into public.signin_quotes(month, quote, updated_by)
values (0, 'Celebrate the year you helped build, and the people you built it with.', 'default')
on conflict (month) do nothing;
delete from public.signin_quotes where month <> 0;
alter table public.signin_quotes add constraint signin_quotes_month_check check (month = 0);
