-- Тайный Санта: схема базы для Supabase.
-- Запусти целиком в Supabase → SQL Editor → New query → Run.
-- Админ (кто может менять рингтон) задаётся в функции is_site_admin() ниже.

-- ---------- таблицы ----------
create table if not exists public.rooms (
  code        text primary key check (code ~ '^[A-Z0-9]{4,8}$'),
  name        text not null check (char_length(name) between 1 and 60),
  budget      integer not null check (budget between 1 and 100000000),
  draw_date   date,
  gift_date   date,
  owner       uuid not null default auth.uid() references auth.users(id) on delete cascade,
  drawn       boolean not null default false,
  created_at  timestamptz not null default now()
);

create table if not exists public.members (
  room     text not null references public.rooms(code) on delete cascade,
  user_id  uuid not null default auth.uid() references auth.users(id) on delete cascade,
  name     text not null check (char_length(name) between 1 and 30),
  tg       text not null default '',
  joined   timestamptz not null default now(),
  primary key (room, user_id)
);

create table if not exists public.wishes (
  room     text not null,
  user_id  uuid not null default auth.uid(),
  items    jsonb not null default '[]'::jsonb
           check (jsonb_typeof(items) = 'array' and jsonb_array_length(items) <= 15 and pg_column_size(items) < 20000),
  primary key (room, user_id),
  foreign key (room, user_id) references public.members(room, user_id) on delete cascade
);

create table if not exists public.pairs (
  id        uuid primary key default gen_random_uuid(),
  room      text not null references public.rooms(code) on delete cascade,
  giver     uuid not null,
  receiver  uuid not null,
  unique (room, giver),
  unique (room, receiver)
);

create table if not exists public.messages (
  id          bigint generated always as identity primary key,
  thread      uuid not null references public.pairs(id) on delete cascade,
  from_santa  boolean not null,
  body        text not null check (char_length(body) between 1 and 500),
  created_at  timestamptz not null default now()
);
create index if not exists messages_thread_idx on public.messages(thread, created_at);

create table if not exists public.settings (
  key    text primary key,
  value  jsonb not null
);

-- ---------- помощники ----------
-- Админ сайта: Telegram @nurba_zh (username кладёт в токен функция telegram-auth, пользователь его подделать не может)
create or replace function public.is_site_admin() returns boolean
language sql stable as $$
  select lower(coalesce(auth.jwt() -> 'app_metadata' ->> 'tg_username', '')) = 'nurba_zh'
$$;

-- Telegram-ник участника берётся из токена, а не из формы
create or replace function public.members_from_token() returns trigger
language plpgsql as $$
begin
  if auth.uid() is not null then
    new.user_id := auth.uid();
    new.tg := coalesce(auth.jwt() -> 'app_metadata' ->> 'tg_username', '');
  end if;
  return new;
end $$;
drop trigger if exists members_from_token on public.members;
create trigger members_from_token before insert or update on public.members
  for each row execute function public.members_from_token();

-- Флаг drawn меняет только функция жеребьёвки
create or replace function public.rooms_guard() returns trigger
language plpgsql as $$
begin
  if new.drawn is distinct from old.drawn and coalesce(current_setting('santa.drawing', true), '') <> 'on' then
    new.drawn := old.drawn;
  end if;
  new.owner := old.owner;
  new.code := old.code;
  return new;
end $$;
drop trigger if exists rooms_guard on public.rooms;
create trigger rooms_guard before update on public.rooms
  for each row execute function public.rooms_guard();

create or replace function public.can_see_thread(t uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from pairs where id = t and (giver = auth.uid() or receiver = auth.uid()))
$$;

create or replace function public.is_santa_of(t uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from pairs where id = t and giver = auth.uid())
$$;

-- Жеребьёвка: делает сервер, создатель комнаты пары не видит
create or replace function public.draw_room(p_code text) returns void
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not exists (select 1 from rooms where code = p_code and owner = auth.uid()) then
    raise exception 'not owner';
  end if;
  if exists (select 1 from rooms where code = p_code and drawn) then
    raise exception 'already drawn';
  end if;
  select count(*) into n from members where room = p_code;
  if n < 3 then raise exception 'need 3'; end if;

  with m as materialized (
    select user_id, row_number() over (order by random()) as rn from members where room = p_code
  )
  insert into pairs (room, giver, receiver)
  select p_code, a.user_id, b.user_id from m a join m b on b.rn = (a.rn % n) + 1;

  perform set_config('santa.drawing', 'on', true);
  update rooms set drawn = true where code = p_code;
end $$;

-- Кому я дарю + его вишлист (видит только Санта)
create or replace function public.my_assignment(p_code text)
returns table (thread uuid, receiver uuid, name text, tg text, items jsonb)
language sql stable security definer set search_path = public as $$
  select p.id, p.receiver, m.name, m.tg, coalesce(w.items, '[]'::jsonb)
  from pairs p
  join members m on m.room = p.room and m.user_id = p.receiver
  left join wishes w on w.room = p.room and w.user_id = p.receiver
  where p.room = p_code and p.giver = auth.uid()
$$;

-- Чат с моим Сантой: отдаём только id переписки, не самого Санту
create or replace function public.my_santa_thread(p_code text) returns uuid
language sql stable security definer set search_path = public as $$
  select id from pairs where room = p_code and receiver = auth.uid()
$$;

revoke all on function public.draw_room(text), public.my_assignment(text), public.my_santa_thread(text),
  public.can_see_thread(uuid), public.is_santa_of(uuid) from public, anon;
grant execute on function public.draw_room(text), public.my_assignment(text), public.my_santa_thread(text),
  public.can_see_thread(uuid), public.is_santa_of(uuid) to authenticated;

-- ---------- права (RLS) ----------
alter table public.rooms    enable row level security;
alter table public.members  enable row level security;
alter table public.wishes   enable row level security;
alter table public.pairs    enable row level security;  -- политик нет: читать пары можно только через функции выше
alter table public.messages enable row level security;
alter table public.settings enable row level security;

drop policy if exists rooms_select on public.rooms;
drop policy if exists rooms_insert on public.rooms;
drop policy if exists rooms_update on public.rooms;
drop policy if exists rooms_delete on public.rooms;
create policy rooms_select on public.rooms for select to authenticated using (true);
create policy rooms_insert on public.rooms for insert to authenticated with check (owner = auth.uid() and drawn = false);
create policy rooms_update on public.rooms for update to authenticated using (owner = auth.uid()) with check (owner = auth.uid());
create policy rooms_delete on public.rooms for delete to authenticated using (owner = auth.uid());

drop policy if exists members_select on public.members;
drop policy if exists members_insert on public.members;
drop policy if exists members_update on public.members;
drop policy if exists members_delete on public.members;
create policy members_select on public.members for select to authenticated using (true);
create policy members_insert on public.members for insert to authenticated
  with check (user_id = auth.uid() and exists (select 1 from public.rooms r where r.code = room and not r.drawn));
create policy members_update on public.members for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy members_delete on public.members for delete to authenticated
  using (user_id = auth.uid() and exists (select 1 from public.rooms r where r.code = room and not r.drawn));

drop policy if exists wishes_select on public.wishes;
drop policy if exists wishes_insert on public.wishes;
drop policy if exists wishes_update on public.wishes;
create policy wishes_select on public.wishes for select to authenticated using (user_id = auth.uid());
create policy wishes_insert on public.wishes for insert to authenticated with check (user_id = auth.uid());
create policy wishes_update on public.wishes for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists messages_select on public.messages;
drop policy if exists messages_insert on public.messages;
create policy messages_select on public.messages for select to authenticated using (public.can_see_thread(thread));
create policy messages_insert on public.messages for insert to authenticated
  with check (public.can_see_thread(thread) and from_santa = public.is_santa_of(thread));

drop policy if exists settings_select on public.settings;
drop policy if exists settings_insert on public.settings;
drop policy if exists settings_update on public.settings;
create policy settings_select on public.settings for select to anon, authenticated using (true);
create policy settings_insert on public.settings for insert to authenticated with check (public.is_site_admin());
create policy settings_update on public.settings for update to authenticated using (public.is_site_admin()) with check (public.is_site_admin());

-- ---------- живые обновления ----------
do $$ begin
  begin alter publication supabase_realtime add table public.rooms;    exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.members;  exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.wishes;   exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.messages; exception when duplicate_object then null; end;
end $$;

-- ---------- хранилище рингтона ----------
insert into storage.buckets (id, name, public) values ('ringtones', 'ringtones', true) on conflict (id) do nothing;
drop policy if exists ringtones_insert on storage.objects;
drop policy if exists ringtones_update on storage.objects;
drop policy if exists ringtones_delete on storage.objects;
create policy ringtones_insert on storage.objects for insert to authenticated with check (bucket_id = 'ringtones' and public.is_site_admin());
create policy ringtones_update on storage.objects for update to authenticated using (bucket_id = 'ringtones' and public.is_site_admin());
create policy ringtones_delete on storage.objects for delete to authenticated using (bucket_id = 'ringtones' and public.is_site_admin());
