-- Per-post "like" counts for til.metzner.uk.
-- Lives in its OWN schema `til` on the shared Supabase project (Verso owns `public`;
-- every app owns its own schema). `til` must be listed in the project's exposed API
-- schemas (Settings → API → Exposed schemas); the site sends Accept-Profile /
-- Content-Profile: til. Re-running is safe (idempotent).
--
-- Security model: the publishable key may only READ the counts. All writes go through
-- til.bump_like(), a SECURITY DEFINER function that clamps the delta to ±1.
--
-- Row creation is bounded twice: the slug must match the slug grammar (length) AND a new
-- slug is refused once the table holds 500 rows (count) — so the public key cannot fill
-- the shared project. The blog has well under 100 posts; raise the cap if it ever nears it.

create schema if not exists til;
grant usage on schema til to anon, authenticated;

create table if not exists til.likes (
  slug  text primary key,
  likes integer not null default 0
);

alter table til.likes enable row level security;

revoke all on table til.likes from anon, authenticated;
grant select on table til.likes to anon, authenticated;

drop policy if exists "anyone reads like counts" on til.likes;
create policy "anyone reads like counts"
  on til.likes for select
  to anon, authenticated
  using (true);

create or replace function til.bump_like(post_slug text, dir integer)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  step integer := case when dir < 0 then -1 else 1 end;
  new_count integer;
begin
  if post_slug !~ '^[a-z0-9]+(?:[-/][a-z0-9]+)*$' or length(post_slug) > 120 then
    raise exception 'invalid slug';
  end if;

  update til.likes set likes = greatest(0, likes + step)
    where slug = post_slug
    returning likes into new_count;
  if found then
    return new_count;
  end if;

  if (select count(*) from til.likes) >= 500 then
    raise exception 'like table full';
  end if;

  insert into til.likes as t (slug, likes)
    values (post_slug, greatest(0, step))
  on conflict (slug)
    do update set likes = greatest(0, t.likes + step)
  returning t.likes into new_count;
  return new_count;
end;
$$;

revoke all on function til.bump_like(text, integer) from public;
grant execute on function til.bump_like(text, integer) to anon, authenticated;
