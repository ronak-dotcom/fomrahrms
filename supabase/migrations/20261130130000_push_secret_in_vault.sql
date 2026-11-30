-- Phone notifications never went out (found 30 Nov 2026, Vasumathi's exit):
-- every call from notify_push() to the send-push function was refused with
-- 401. The trigger sends the Vault secret 'push_trigger_secret', which had
-- never been created, and the function demanded a signed-in user's token,
-- which a database trigger doesn't have.
--
-- The secret is now created here, inside the database (its value never
-- leaves it), and send-push checks the secret it receives against it through
-- push_secret_ok(), which only the service role can call. send-push is
-- redeployed without the sign-in check (verify_jwt off).

do $$
begin
  if not exists (select 1 from vault.secrets where name = 'push_trigger_secret') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'push_trigger_secret',
                                'Shared by notify_push() and the send-push function');
  end if;
end $$;

create or replace function public.push_secret_ok(p_secret text)
returns boolean
language sql
stable
security definer
set search_path to 'public', 'vault'
as $$
  select coalesce(p_secret, '') <> ''
     and exists (select 1 from vault.decrypted_secrets
                  where name = 'push_trigger_secret' and decrypted_secret = p_secret);
$$;

revoke all on function public.push_secret_ok(text) from public, anon, authenticated;
grant execute on function public.push_secret_ok(text) to service_role;

-- send-push can take ~6 s to start after a quiet spell; the default 5 s wait
-- logged those as timeouts although the push went out.
do $$
declare v text;
begin
  v := pg_get_functiondef('public.notify_push'::regproc);
  if v not like '%timeout_milliseconds%' then
    v := replace(v, $a$body := jsonb_build_object('record', row_to_json(new))$a$,
                    $b$body := jsonb_build_object('record', row_to_json(new)),
    timeout_milliseconds := 15000$b$);
    if v not like '%timeout_milliseconds%' then raise exception 'notify_push patch did not apply'; end if;
    execute v;
  end if;
end $$;
