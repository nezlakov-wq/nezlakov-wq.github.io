-- Limited Edition atomic purchase, serial minting, and one-way seasonal closure.
-- This migration is staged for review and is not applied to production.

create or replace function public.limited_release_purchase(
  p_release_item_id uuid,
  p_conv uuid
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_recipient uuid;
  v_member_count integer;
  v_group boolean;
  v_channel boolean;
  v_release_status text;
  v_item public.gift_release_items%rowtype;
  v_balance numeric;
  v_message_id uuid;
  v_serial integer;
begin
  if v_uid is null then raise exception 'Требуется вход'; end if;

  if not exists (
    select 1 from public.conversation_members
    where conversation_id = p_conv and user_id = v_uid
  ) then raise exception 'Not a member'; end if;

  select coalesce(c.is_group,false), coalesce(c.is_channel,false)
    into v_group, v_channel
  from public.conversations c where c.id = p_conv;
  if not found then raise exception 'Чат не найден'; end if;
  if v_group or v_channel then raise exception 'Ограниченные подарки доступны только в личном чате'; end if;

  select count(*) into v_member_count
  from public.conversation_members where conversation_id = p_conv;
  if v_member_count <> 2 then raise exception 'Подарки доступны только в чате один на один'; end if;

  select cm.user_id into v_recipient
  from public.conversation_members cm
  where cm.conversation_id = p_conv and cm.user_id <> v_uid
  limit 1;
  if v_recipient is null then raise exception 'Получатель не найден'; end if;

  select r.status into v_release_status
  from public.gift_release_items i
  join public.gift_releases r on r.id = i.release_id
  where i.id = p_release_item_id;
  if not found or v_release_status <> 'published' then
    raise exception 'Выпуск больше не продаётся';
  end if;

  -- Serialize all purchases of this edition; the last serial can only be minted once.
  select i.* into v_item
  from public.gift_release_items i
  where i.id = p_release_item_id
  for update;
  if not found then raise exception 'Подарок не найден'; end if;

  select r.status into v_release_status
  from public.gift_releases r where r.id = v_item.release_id;
  if v_release_status <> 'published' then raise exception 'Выпуск больше не продаётся'; end if;
  if v_item.minted_count >= v_item.supply then raise exception 'SOLD OUT'; end if;

  select p.balance into v_balance
  from public.profiles p where p.id = v_uid for update;
  if not found then raise exception 'Профиль не найден'; end if;
  if coalesce(v_balance,0) < v_item.price then raise exception 'Not enough tokens'; end if;

  v_serial := v_item.minted_count + 1;

  perform set_config('app.balance_reason', 'limited_gift_send', true);
  update public.profiles
  set balance = coalesce(balance,0) - v_item.price
  where id = v_uid;

  insert into public.messages(conversation_id,sender_id,text)
  values (p_conv,v_uid,'[gift:' || v_item.gift_id || ']')
  returning id into v_message_id;

  update public.gift_release_items
  set minted_count = v_serial
  where id = p_release_item_id;

  insert into public.gift_release_instances(
    release_item_id,serial_number,message_id,buyer_id,recipient_id
  ) values (
    p_release_item_id,v_serial,v_message_id,v_uid,v_recipient
  );

  return jsonb_build_object(
    'message_id',v_message_id,
    'serial_number',v_serial,
    'buyer_id',v_uid,
    'recipient_id',v_recipient,
    'remaining',v_item.supply-v_serial
  );
end;
$$;

revoke all on function public.limited_release_purchase(uuid,uuid) from public, anon;
grant execute on function public.limited_release_purchase(uuid,uuid) to authenticated;

create or replace function public.limited_release_end(p_release_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is distinct from '852d1d07-897e-4fb0-af14-8530b2c4dd8a'::uuid then
    raise exception 'Недостаточно прав';
  end if;
  update public.gift_releases
  set status='ended', ended_at=now()
  where id=p_release_id and status='published';
  if not found then raise exception 'Можно завершить только опубликованный выпуск'; end if;
  return 'Выпуск завершён. Повторная публикация невозможна.';
end;
$$;
revoke all on function public.limited_release_end(uuid) from public, anon;
grant execute on function public.limited_release_end(uuid) to authenticated;

-- An ended release cannot be republished or edited through the owner RPCs.
