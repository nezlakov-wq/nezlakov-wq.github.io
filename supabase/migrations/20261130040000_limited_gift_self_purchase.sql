-- Self-purchase for limited Moonlit collectibles.
-- Self-owned editions use gift_release_instances with a NULL message_id.
create or replace function public.limited_release_purchase_self(p_release_item_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_release_status text;
  v_item public.gift_release_items%rowtype;
  v_balance numeric;
  v_serial integer;
begin
  if v_uid is null then raise exception 'Требуется вход'; end if;

  select r.status into v_release_status
  from public.gift_release_items i
  join public.gift_releases r on r.id = i.release_id
  where i.id = p_release_item_id
  for share of r;
  if not found or v_release_status <> 'published' then
    raise exception 'Выпуск больше не продаётся';
  end if;

  select i.* into v_item from public.gift_release_items i
  where i.id = p_release_item_id for update;
  if not found then raise exception 'Подарок не найден'; end if;
  if v_item.minted_count >= v_item.supply then raise exception 'SOLD OUT'; end if;

  select p.balance into v_balance from public.profiles p
  where p.id = v_uid for update;
  if not found then raise exception 'Профиль не найден'; end if;
  if coalesce(v_balance, 0) < v_item.price then raise exception 'Not enough tokens'; end if;

  v_serial := v_item.minted_count + 1;
  perform pg_catalog.set_config('app.balance_reason', 'limited_gift_send', true);
  update public.profiles set balance = coalesce(balance, 0) - v_item.price where id = v_uid;
  update public.gift_release_items set minted_count = v_serial where id = p_release_item_id;

  insert into public.gift_release_instances(
    release_item_id, serial_number, message_id, buyer_id, recipient_id
  ) values (p_release_item_id, v_serial, null, v_uid, v_uid);

  return pg_catalog.jsonb_build_object(
    'serial_number', v_serial, 'buyer_id', v_uid,
    'recipient_id', v_uid, 'remaining', v_item.supply - v_serial
  );
end;
$function$;

create or replace function public.limited_release_my_instances()
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare v_result jsonb;
begin
  if auth.uid() is null then raise exception 'Требуется вход'; end if;
  select coalesce(pg_catalog.jsonb_agg(
    pg_catalog.jsonb_build_object(
      'instance_id', x.id, 'serial_number', x.serial_number, 'minted_at', x.minted_at,
      'gift_id', i.gift_id, 'gift_name', g.name, 'emoji', g.emoji,
      'rarity', i.rarity, 'supply', i.supply, 'price', i.price,
      'release_name', r.name, 'season', r.season,
      'card_url', i.card_url, 'animation_url', i.animation_url
    ) order by x.minted_at desc
  ), '[]'::jsonb) into v_result
  from public.gift_release_instances x
  join public.gift_release_items i on i.id = x.release_item_id
  join public.gift_releases r on r.id = i.release_id
  join public.gifts g on g.id = i.gift_id
  where x.buyer_id = auth.uid()
    and x.recipient_id = auth.uid()
    and x.message_id is null;
  return v_result;
end;
$function$;

revoke all on function public.limited_release_purchase_self(uuid) from public, anon;
revoke all on function public.limited_release_my_instances() from public, anon;
grant execute on function public.limited_release_purchase_self(uuid) to authenticated;
grant execute on function public.limited_release_my_instances() to authenticated;


-- Attach the matching repository card art to existing exact-name gift IDs.
update public.gift_release_items
set card_url = 'assets/gifts/' || gift_id || '.jpg'
where gift_id in ('rose','heart','rocket')
  and card_url is null;

-- Expose optional card/animation assets to the store renderer.
create or replace function public.limited_release_list()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare v_result jsonb;
begin
  if auth.uid() is null then raise exception 'Требуется вход'; end if;

  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'id',r.id,'slug',r.slug,'name',r.name,'season',r.season,'status',r.status,
    'published_at',r.published_at,
    'items',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id',i.id,'gift_id',i.gift_id,'name',g.name,'emoji',g.emoji,
        'rarity',i.rarity,'supply',i.supply,'minted_count',i.minted_count,
        'price',i.price,'remaining',i.supply-i.minted_count,
        'card_url',i.card_url,'animation_url',i.animation_url
      ) order by i.sort_order,i.created_at)
      from public.gift_release_items i
      join public.gifts g on g.id=i.gift_id
      where i.release_id=r.id
    ),'[]'::jsonb)
  ) order by r.published_at desc),'[]'::jsonb)
  into v_result
  from public.gift_releases r
  where r.status in ('published','ended')
    and auth.uid() <> '852d1d07-897e-4fb0-af14-8530b2c4dd8a'::uuid;

  if auth.uid() = '852d1d07-897e-4fb0-af14-8530b2c4dd8a'::uuid then
    select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id',r.id,'slug',r.slug,'name',r.name,'season',r.season,'status',r.status,
      'published_at',r.published_at,
      'items',coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'id',i.id,'gift_id',i.gift_id,'name',g.name,'emoji',g.emoji,
          'rarity',i.rarity,'supply',i.supply,'minted_count',i.minted_count,
          'price',i.price,'remaining',i.supply-i.minted_count,
          'card_url',i.card_url,'animation_url',i.animation_url
        ) order by i.sort_order,i.created_at)
        from public.gift_release_items i
        join public.gifts g on g.id=i.gift_id
        where i.release_id=r.id
      ),'[]'::jsonb)
    ) order by r.created_at desc),'[]'::jsonb)
    into v_result from public.gift_releases r;
  end if;
  return v_result;
end;
$function$;

revoke all on function public.limited_release_list() from public, anon;
grant execute on function public.limited_release_list() to authenticated;
