-- Columns the database works out itself (attendance_records.date_iso) are
-- blank while a write is being checked, so they looked changed, and they
-- cannot be written when an approved addition is made. Leave them out of
-- both.

create or replace function public._generated_columns(p_table regclass)
returns text[]
language sql
stable
as $$
  select coalesce(array_agg(attname::text), '{}')
    from pg_attribute
   where attrelid = p_table and attnum > 0 and not attisdropped and attgenerated <> '';
$$;

create or replace function public._writable_columns(p_table regclass)
returns text
language sql
stable
as $$
  select string_agg(format('%I', attname), ', ' order by attnum)
    from pg_attribute
   where attrelid = p_table and attnum > 0 and not attisdropped and attgenerated = '';
$$;

do $$
declare v text;
begin
  v := pg_get_functiondef('public.hold_hr_edit'::regproc);
  v := replace(v,
    $a$       and k not in ('created_at', 'updated_at', 'updated_by', 'created_by');$a$,
    $b$       and k not in ('created_at', 'updated_at', 'updated_by', 'created_by')
       and not (k = any(public._generated_columns(tg_relid)));$b$);
  if v not like '%_generated_columns%' then raise exception 'hold_hr_edit patch did not apply'; end if;
  execute v;

  v := pg_get_functiondef('public.decide_change_request'::regproc);
  v := replace(v,
    $a$execute format('insert into %s select * from jsonb_populate_record(null::%s, $1)', v_tbl, v_tbl)$a$,
    $b$execute format('insert into %s (%s) select %s from jsonb_populate_record(null::%s, $1)',
                     v_tbl, public._writable_columns(v_tbl), public._writable_columns(v_tbl), v_tbl)$b$);
  if v not like '%_writable_columns%' then raise exception 'decide_change_request patch did not apply'; end if;
  execute v;
end $$;
