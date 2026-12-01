-- Moonlit 3000-piece collection. Historical gifts and purchases are retained.
begin;

insert into public.gifts (id, name, emoji, price) values
  ('moon_crystal', 'Лунный кристалл', '💎', 249),
  ('star_orb', 'Звёздный шар', '🔮', 299),
  ('comet', 'Комета', '☄️', 349),
  ('planet', 'Планета', '🪐', 499),
  ('night_lantern', 'Ночной фонарь', '🏮', 279),
  ('moon_butterfly', 'Лунная бабочка', '🦋', 599),
  ('night_crown', 'Корона', '👑', 699),
  ('hourglass', 'Песочные часы', '⌛', 899),
  ('moon_key', 'Лунный ключ', '🗝️', 549),
  ('dream_cloud', 'Облако', '☁️', 329),
  ('wish_star', 'Звезда', '🌟', 999),
  ('dream_potion', 'Зелье', '🧪', 799)
on conflict (id) do update set
  name=excluded.name, emoji=excluded.emoji, price=excluded.price;

insert into public.gift_releases (slug, name, season, status, created_by, published_at)
values (
  'moonlit-3000-drop-2026',
  'MOONLIT COLLECTION — 3000 DROP',
  '2026 · LIMITED SERIES',
  'published',
  '852d1d07-897e-4fb0-af14-8530b2c4dd8a'::uuid,
  now()
)
on conflict (slug) do nothing;

with release as (
  select id from public.gift_releases where slug='moonlit-3000-drop-2026'
)
insert into public.gift_release_items
  (release_id, gift_id, rarity, supply, price, card_url, animation_url, sort_order)
select release.id, x.gift_id, x.rarity, x.supply, x.price, null, null, x.sort_order
from release
cross join (values
  ('moon_crystal','EPIC',250,249::numeric,1),
  ('star_orb','EPIC',250,299::numeric,2),
  ('comet','EPIC',250,349::numeric,3),
  ('planet','LEGENDARY',300,499::numeric,4),
  ('night_lantern','EPIC',250,279::numeric,5),
  ('moon_butterfly','LEGENDARY',300,599::numeric,6),
  ('night_crown','LEGENDARY',300,699::numeric,7),
  ('hourglass','LIMITED',200,899::numeric,8),
  ('moon_key','EPIC',250,549::numeric,9),
  ('dream_cloud','EPIC',250,329::numeric,10),
  ('wish_star','LIMITED',200,999::numeric,11),
  ('dream_potion','LIMITED',200,799::numeric,12)
) as x(gift_id,rarity,supply,price,sort_order)
on conflict (release_id,gift_id) do update set
  rarity=excluded.rarity, supply=excluded.supply, price=excluded.price,
  sort_order=excluded.sort_order;

-- Retire the previous public drop without deleting its purchase history.
update public.gift_releases
set status='ended', ended_at=coalesce(ended_at, now())
where slug='moonlit-first-drop-2026' and status='published';

commit;
