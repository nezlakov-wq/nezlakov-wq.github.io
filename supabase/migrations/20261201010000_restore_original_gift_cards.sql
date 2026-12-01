-- Restore the 12 original neon gift cards from the user's gift sheet.
-- Only insert missing catalogue entries; existing prices and rows are preserved.
insert into public.gifts (id, name, emoji, price)
values
  ('bear', 'Мишка', '🧸', 35),
  ('star', 'Звезда', '⭐', 25),
  ('diamond', 'Алмаз', '💎', 45),
  ('cake', 'Торт', '🎂', 30),
  ('gift', 'Подарок', '🎁', 20),
  ('cat', 'Котик', '🐱', 30),
  ('bouquet', 'Букет', '💐', 35),
  ('potion', 'Зелье грёз', '🧪', 45),
  ('wand', 'Звёздная палочка', '🪄', 40)
on conflict (id) do nothing;
