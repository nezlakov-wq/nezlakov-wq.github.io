-- Limited gift releases: immutable owner-created editions with per-item supply caps.
-- This migration is staged in the feature branch; it is not applied to production.

create table if not exists public.gift_releases (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9][a-z0-9-]{1,63}$'),
  name text not null check (length(btrim(name)) between 2 and 80),
  season text,
  status text not null default 'draft' check (status in ('draft','published','ended')),
  created_by uuid not null,
  created_at timestamptz not null default now(),
  published_at timestamptz,
  ended_at timestamptz
);

create table if not exists public.gift_release_items (
  id uuid primary key default gen_random_uuid(),
  release_id uuid not null references public.gift_releases(id) on delete restrict,
  gift_id text not null references public.gifts(id) on update restrict on delete restrict,
  rarity text not null check (rarity in ('EPIC','LEGENDARY','LIMITED')),
  supply integer not null check (supply between 1 and 1000000),
  minted_count integer not null default 0 check (minted_count between 0 and supply),
  price numeric(12,2) not null check (price >= 0),
  card_url text,
  animation_url text,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  unique (release_id, gift_id)
);

create table if not exists public.gift_release_instances (
  id uuid primary key default gen_random_uuid(),
  release_item_id uuid not null references public.gift_release_items(id) on delete restrict,
  serial_number integer not null check (serial_number > 0),
  message_id uuid unique references public.messages(id) on delete restrict,
  buyer_id uuid not null references public.profiles(id) on delete restrict,
  recipient_id uuid not null references public.profiles(id) on delete restrict,
  minted_at timestamptz not null default now(),
  unique (release_item_id, serial_number)
);

alter table public.gift_releases enable row level security;
alter table public.gift_release_items enable row level security;
alter table public.gift_release_instances enable row level security;

revoke all on public.gift_releases, public.gift_release_items, public.gift_release_instances from anon, authenticated;
grant select on public.gift_releases, public.gift_release_items to authenticated;

drop policy if exists "published gift releases are readable" on public.gift_releases;
create policy "published gift releases are readable"
on public.gift_releases for select to authenticated
using (status in ('published','ended'));

drop policy if exists "items of published gift releases are readable" on public.gift_release_items;
create policy "items of published gift releases are readable"
on public.gift_release_items for select to authenticated
using (exists (
  select 1 from public.gift_releases r
  where r.id = release_id and r.status in ('published','ended')
));

-- Never expose individual ownership rows through the Data API.
revoke all on public.gift_release_instances from anon, authenticated;

create or replace function public.limited_release_create(
  p_name text,
  p_slug text,
  p_season text default null
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_id uuid;
begin
  if auth.uid() is distinct from '852d1d07-897e-4fb0-af14-8530b2c4dd8a'::uuid then
    raise exception 'Недостаточно прав';
  end if;
  insert into public.gift_releases(slug, name, season, created_by)
  values (lower(btrim(p_slug)), btrim(p_name), nullif(btrim(p_season), ''), auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.limited_release_add_item(
  p_release_id uuid,
  p_gift_id text,
  p_rarity text,
  p_supply integer,
  p_price numeric,
  p_card_url text default null,
  p_animation_url text default null,
  p_sort_order integer default 0
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_id uuid;
begin
  if auth.uid() is distinct from '852d1d07-897e-4fb0-af14-8530b2c4dd8a'::uuid then
    raise exception 'Недостаточно прав';
  end if;
  if not exists (select 1 from public.gift_releases r where r.id=p_release_id and r.status='draft') then
    raise exception 'Можно редактировать только черновик выпуска';
  end if;
  insert into public.gift_release_items(
    release_id,gift_id,rarity,supply,price,card_url,animation_url,sort_order
  ) values (
    p_release_id,p_gift_id,p_rarity,p_supply,p_price,p_card_url,p_animation_url,coalesce(p_sort_order,0)
  ) returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.limited_release_publish(p_release_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare v_count integer;
begin
  if auth.uid() is distinct from '852d1d07-897e-4fb0-af14-8530b2c4dd8a'::uuid then
    raise exception 'Недостаточно прав';
  end if;
  perform 1 from public.gift_releases where id=p_release_id and status='draft' for update;
  if not found then raise exception 'Черновик выпуска не найден'; end if;
  select count(*) into v_count from public.gift_release_items where release_id=p_release_id;
  if v_count=0 then raise exception 'Добавьте хотя бы один подарок'; end if;
  update public.gift_releases
  set status='published', published_at=now()
  where id=p_release_id and status='draft';
  return 'Выпуск опубликован';
end;
$$;

create or replace function public.limited_release_list()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_result jsonb;
begin
  if auth.uid() is null then raise exception 'Требуется вход'; end if;
  if auth.uid() is distinct from '852d1d07-897e-4fb0-af14-8530b2c4dd8a'::uuid then
    select coalesce(jsonb_agg(jsonb_build_object(
      'id',r.id,'slug',r.slug,'name',r.name,'season',r.season,'status',r.status,
      'published_at',r.published_at,'items',coalesce((
        select jsonb_agg(jsonb_build_object(
          'id',i.id,'gift_id',i.gift_id,'name',g.name,'emoji',g.emoji,
          'rarity',i.rarity,'supply',i.supply,'minted_count',i.minted_count,
          'price',i.price,'remaining',i.supply-i.minted_count
        ) order by i.sort_order,i.created_at)
        from public.gift_release_items i join public.gifts g on g.id=i.gift_id
        where i.release_id=r.id
      ),'[]'::jsonb)
    ) order by r.published_at desc),'[]'::jsonb)
    into v_result from public.gift_releases r where r.status in ('published','ended');
  else
    select coalesce(jsonb_agg(jsonb_build_object(
      'id',r.id,'slug',r.slug,'name',r.name,'season',r.season,'status',r.status,
      'published_at',r.published_at,'items',coalesce((
        select jsonb_agg(jsonb_build_object(
          'id',i.id,'gift_id',i.gift_id,'name',g.name,'emoji',g.emoji,
          'rarity',i.rarity,'supply',i.supply,'minted_count',i.minted_count,
          'price',i.price,'remaining',i.supply-i.minted_count
        ) order by i.sort_order,i.created_at)
        from public.gift_release_items i join public.gifts g on g.id=i.gift_id
        where i.release_id=r.id
      ),'[]'::jsonb)
    ) order by r.created_at desc),'[]'::jsonb)
    into v_result from public.gift_releases r;
  end if;
  return v_result;
end;
$$;

revoke all on function public.limited_release_create(text,text,text) from public, anon;
revoke all on function public.limited_release_add_item(uuid,text,text,integer,numeric,text,text,integer) from public, anon;
revoke all on function public.limited_release_publish(uuid) from public, anon;
revoke all on function public.limited_release_list() from public, anon;
grant execute on function public.limited_release_create(text,text,text) to authenticated;
grant execute on function public.limited_release_add_item(uuid,text,text,integer,numeric,text,text,integer) to authenticated;
grant execute on function public.limited_release_publish(uuid) to authenticated;
grant execute on function public.limited_release_list() to authenticated;
