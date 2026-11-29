-- Supporting indexes for Limited Edition gift lookup and ownership queries.
create index if not exists gift_release_items_gift_id_idx
  on public.gift_release_items(gift_id);
create index if not exists gift_release_instances_buyer_id_idx
  on public.gift_release_instances(buyer_id);
create index if not exists gift_release_instances_recipient_id_idx
  on public.gift_release_instances(recipient_id);
