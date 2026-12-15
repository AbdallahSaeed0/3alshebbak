-- عالشباك — feedback becomes a conversation. Run once in the Supabase SQL
-- editor. Safe to run again.
--
-- Each message sent from the app's feedback page opens a thread: the
-- developer answers from the stats dashboard (dashboard/server.mjs), the
-- sender sees the thread in the app and can write back (reply_feedback).
--
-- An answer also arrives as a notification. The dashboard finds the phone's
-- push token two ways: the token sent with the message (push_token), or the
-- phone's registration for alerts, which now carries the same random install
-- id as its feedback (devices.install_id). The second reaches people who
-- wrote before this version, once they update and open the app.

-- 1. Phones registered for alerts remember their install id.
alter table shebbak.devices add column if not exists install_id text;
create index if not exists devices_install on shebbak.devices (install_id);

-- Same as before (002_map_and_push.sql), plus the install id. Older apps
-- still call the four-argument version, which leaves it as it was.
create or replace function shebbak.register_device(
  p_token text, p_platform text, p_following text[], p_cinemas text[], p_install text)
returns void
language sql
security definer
set search_path = shebbak
as $$
  insert into devices (token, platform, following, cinemas, install_id)
  values (p_token, p_platform, coalesce(p_following, '{}'), coalesce(p_cinemas, '{}'),
          case when length(p_install) between 16 and 64 then p_install end)
  on conflict (token) do update
    set platform = excluded.platform,
        following = excluded.following,
        cinemas = excluded.cinemas,
        install_id = coalesce(excluded.install_id, devices.install_id),
        updated_at = now();
$$;

revoke all on function shebbak.register_device(text, text, text[], text[], text) from public;
grant execute on function shebbak.register_device(text, text, text[], text[], text) to anon, authenticated;

-- 2. The thread: every message after the first, from either side.
alter table shebbak.feedback add column if not exists push_token text;

create table if not exists shebbak.feedback_replies (
  id           bigint generated always as identity primary key,
  feedback_id  bigint not null references shebbak.feedback (id) on delete cascade,
  created_at   timestamptz not null default now(),
  body         text not null check (length(trim(body)) > 0 and length(body) <= 4000),
  from_user    boolean not null default false,  -- written in the app, not the dashboard
  pushed       boolean not null default false   -- an answer that went out as a notification
);
alter table shebbak.feedback_replies add column if not exists from_user boolean not null default false;
create index if not exists feedback_replies_feedback on shebbak.feedback_replies (feedback_id, created_at);

alter table shebbak.feedback_replies enable row level security;
revoke all on shebbak.feedback_replies from public, anon, authenticated;
grant all on shebbak.feedback_replies to service_role;

-- 3. Sending the first message: same checks as before, plus the token. Older
-- apps still call the six-argument version, which leaves push_token empty.
create or replace function shebbak.submit_feedback(
  p_kind text, p_message text, p_contact text,
  p_platform text, p_version text, p_install text, p_token text)
returns boolean
language plpgsql
security definer
set search_path = shebbak
as $$
begin
  if length(trim(coalesce(p_message, ''))) < 3 or length(p_message) > 4000
     or length(coalesce(p_contact, '')) > 200 or length(coalesce(p_token, '')) > 512 then
    return false;
  end if;
  if p_install is not null and (
       select count(*) from feedback
       where install_id = p_install and created_at > now() - interval '1 hour') >= 5 then
    return false;
  end if;
  insert into feedback (kind, message, contact, platform, version, install_id, push_token)
  values (
    case when p_kind in ('complaint', 'idea', 'showtimes', 'other') then p_kind else 'other' end,
    trim(p_message), nullif(trim(coalesce(p_contact, '')), ''),
    left(p_platform, 10), left(p_version, 20), left(p_install, 64),
    nullif(trim(coalesce(p_token, '')), ''));
  return true;
end;
$$;

revoke all on function shebbak.submit_feedback(text, text, text, text, text, text, text) from public;
grant execute on function shebbak.submit_feedback(text, text, text, text, text, text, text) to anon, authenticated;

-- 4. The sender writes back in a thread of their own. It opens the thread
-- again on the dashboard. At most 20 a hour from one phone.
create or replace function shebbak.reply_feedback(
  p_install text, p_feedback bigint, p_body text, p_token text)
returns boolean
language plpgsql
security definer
set search_path = shebbak
as $$
begin
  if length(coalesce(p_install, '')) not between 16 and 64
     or length(trim(coalesce(p_body, ''))) < 1 or length(p_body) > 4000
     or length(coalesce(p_token, '')) > 512 then
    return false;
  end if;
  if not exists (select 1 from feedback where id = p_feedback and install_id = p_install) then
    return false;
  end if;
  if (select count(*) from feedback_replies r join feedback f on f.id = r.feedback_id
      where f.install_id = p_install and r.from_user
        and r.created_at > now() - interval '1 hour') >= 20 then
    return false;
  end if;
  insert into feedback_replies (feedback_id, body, from_user)
  values (p_feedback, trim(p_body), true);
  update feedback
     set handled = false,
         push_token = coalesce(nullif(trim(coalesce(p_token, '')), ''), push_token)
   where id = p_feedback;
  return true;
end;
$$;

revoke all on function shebbak.reply_feedback(text, bigint, text, text) from public;
grant execute on function shebbak.reply_feedback(text, bigint, text, text) to anon, authenticated;

-- 5. A phone's own threads from the last 180 days, newest activity first.
-- The install id is a random id the app made and keeps to itself (only this
-- backend ever sees it), so it works as the phone's key here; a short or
-- empty one gets nothing.
drop function if exists shebbak.my_feedback(text);
create function shebbak.my_feedback(p_install text)
returns jsonb
language sql
stable
security definer
set search_path = shebbak
as $$
  select coalesce(jsonb_agg(t.m order by t.last_at desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
             'id', f.id, 'created_at', f.created_at, 'kind', f.kind, 'message', f.message,
             'replies', coalesce((
               select jsonb_agg(jsonb_build_object(
                        'created_at', r.created_at, 'body', r.body, 'from_user', r.from_user)
                      order by r.created_at)
               from feedback_replies r where r.feedback_id = f.id), '[]'::jsonb)) as m,
           greatest(f.created_at,
                    coalesce((select max(r.created_at) from feedback_replies r where r.feedback_id = f.id),
                             f.created_at)) as last_at
    from feedback f
    where length(coalesce(p_install, '')) between 16 and 64
      and f.install_id = p_install
      and f.created_at > now() - interval '180 days'
    order by f.created_at desc
    limit 50
  ) t;
$$;

revoke all on function shebbak.my_feedback(text) from public;
grant execute on function shebbak.my_feedback(text) to anon, authenticated;
