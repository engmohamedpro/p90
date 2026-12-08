-- Plus90 auth schema.
-- Source of truth for the database side of register/login. Already applied to
-- the live project on 2026-12-08; re-run this file (Supabase Dashboard >
-- SQL Editor) after a project reset. All statements are idempotent.
--
-- ONE MANUAL STEP, cannot be done in SQL on the current platform:
--   Dashboard > Authentication > Sign In / Providers > Email
--   -> turn "Confirm email" OFF.
--   Why: the free plan's built-in mailer allows ~2 emails/hour PROJECT-WIDE.
--   With confirmation ON, the third signup in an hour fails with
--   429 over_email_send_rate_limit. Hit live again on 2026-12-08: with the
--   toggle still ON, the project was refusing ALL new registrations.
--   DECISION (2026-12-08): keep confirmation OFF permanently.
--   - Zero emails per signup, the 429 failure class disappears entirely.
--   - Supabase implicitly confirms pre-existing unconfirmed users on sign-in,
--     so nobody who registered earlier gets locked out.
--   - The Godot client handles both states; the session envelope, auth
--     trigger and touch_last_login were verified end-to-end against the
--     live API on 2026-12-08 (probe user created, logged in, deleted).
--   Note: the Management API route (PATCH .../config/auth) needs a personal
--   access token (sbp_...), NOT the project keys -- 401 verified. So this
--   flip is dashboard-only unless such a token is provided.

-- Case-insensitive usernames (Player_1 and PLAYER_1 collide, as they should).
create extension if not exists citext with schema extensions;

-- One row per player. ~100 bytes each: 500 MB free-tier DB = millions of rows.
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username citext not null unique check (char_length(username) between 3 and 20),
  created_at timestamptz not null default now(),
  last_login timestamptz
);

alter table public.profiles enable row level security;

-- Public read (username checks, future leaderboards). The rows hold nothing
-- private: just username + timestamps.
drop policy if exists "profiles_select_public" on public.profiles;
create policy "profiles_select_public" on public.profiles for select using (true);

-- Players may update only their own row (display name later, stats...).
drop policy if exists "profiles_update_own" on public.profiles;
create policy "profiles_update_own" on public.profiles
  for update using (auth.uid() = id) with check (auth.uid() = id);
-- No insert policy: rows are created only by the trigger below, atomically.

-- Auto-create the profile on signup (security definer, so no client insert
-- rights are needed; fallback username if metadata is missing).
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, username)
  values (
    new.id,
    coalesce(nullif(new.raw_user_meta_data->>'username', ''), 'player_' || substr(new.id::text, 1, 8))
  );
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- DAU signal: the game calls this once right after login (fire-and-forget).
-- Delete this function and the matching call in supabase_auth.gd if unwanted.
create or replace function public.touch_last_login()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.profiles set last_login = now() where id = auth.uid();
end;
$$;

revoke execute on function public.handle_new_user() from public, anon, authenticated;
revoke execute on function public.touch_last_login() from public, anon;
grant execute on function public.touch_last_login() to authenticated;
