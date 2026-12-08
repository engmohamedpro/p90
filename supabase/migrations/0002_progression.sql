-- P90 progression: xp + coins columns, welcome bonus, sync_profile RPC.
-- Applied to the live project on 2026-12-08; idempotent, safe to re-run.
--
-- Design notes:
--   * Level is NOT stored. The server keeps the raw totals (xp, coins);
--     the client derives the level from data/progression.json so there is
--     exactly one source of truth and no drift between them.
--   * sync_profile replaces touch_last_login: same single round trip per
--     login (the DAU tick), now carrying the player's stats back so the
--     home HUD gets real numbers without any extra request.

alter table public.profiles
  add column if not exists xp int not null default 0,
  add column if not exists coins int not null default 0;

-- Welcome bonus: every new account starts with 500 coins. The amount lives
-- HERE (server-side) on purpose: the client only displays what the server
-- returns, so there is nothing to forge client-side.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, username, coins)
  values (
    new.id,
    coalesce(nullif(new.raw_user_meta_data->>'username', ''), 'player_' || substr(new.id::text, 1, 8)),
    500
  );
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- One call per login: ticks last_login AND returns {xp, coins}.
create or replace function public.sync_profile()
returns json
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
begin
  if uid is null then
    return null;
  end if;
  update public.profiles set last_login = now() where id = uid;
  return (select json_build_object('xp', p.xp, 'coins', p.coins)
          from public.profiles p where p.id = uid);
end;
$$;

revoke execute on function public.handle_new_user() from public, anon, authenticated;
revoke execute on function public.sync_profile() from public, anon;
grant execute on function public.sync_profile() to authenticated;

-- Retired: replaced by sync_profile (same tick, plus the stats payload).
drop function if exists public.touch_last_login();
