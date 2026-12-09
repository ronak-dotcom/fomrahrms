-- Security advisor (9 Dec 2026): public._write_probe_tmp had RLS off and was
-- open to anon / authenticated. It is an empty leftover test table that
-- nothing uses. Locked down here; it can be dropped outright later.
alter table public._write_probe_tmp enable row level security;
revoke all on public._write_probe_tmp from anon, authenticated;
