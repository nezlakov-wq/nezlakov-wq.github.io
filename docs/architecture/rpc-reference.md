# Moonlit — текущий RPC reference

**Снимок:** 2026-12-04. Получено из каталога PostgreSQL; 55 RPC names, найденных статическим анализом Web `index.html`. Сигнатуры — фактические в БД на момент чтения.

> Все перечисленные функции в снимке — `SECURITY DEFINER` и имеют EXECUTE для `authenticated`. Это требует проверки реализации и прав на уровне каждого тела; не считать разрешение вызова доказательством безопасности.

| RPC | Аргументы | Возвращает | EXECUTE ACL |
|---|---|---|---|
| `add_conversation_member` | `conv uuid, member uuid` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `add_username` | `name text` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `admin_close_appeal` | `aid uuid` | `text` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `admin_close_report` | `rid uuid` | `text` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `admin_list_appeals` | `—` | `json` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `admin_list_badges` | `—` | `json` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `admin_list_bans` | `—` | `json` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `admin_list_log` | `lim integer DEFAULT 100` | `json` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `admin_list_mods` | `—` | `json` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `admin_list_reports` | `—` | `json` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `admin_role` | `—` | `text` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `admin_set_badge` | `target_username text, badge text, color text DEFAULT 'green'::text` | `text` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `admin_set_ban` | `target_username text, reason text, days integer DEFAULT NULL::integer` | `text` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `admin_set_mod` | `target_username text, make boolean` | `text` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `admin_stats` | `—` | `json` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `channel_stats` | `conv uuid` | `json` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `delete_my_account` | `—` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `edit_message` | `msg uuid, new_text text` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `get_ice_servers` | `—` | `json` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `get_public_profile_details` | `target uuid` | `TABLE(bio text, birthday date, hide_bio boolean, hide_birthday boolean, plus_until timestamp with time zone)` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `get_public_profiles` | `target_ids uuid[] DEFAULT NULL::uuid[], search_text text DEFAULT NULL::text` | `TABLE(id uuid, username text, display_name text, avatar_color text, created_at timestamp with time zone, pub_key text, hide_online boolean, hide_gifts boolean, last_seen timestamp with time zone, avatar_url text, banner_url text, profile_bg_url text, plus_active boolean)` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `gift_count_for` | `owner uuid` | `integer` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `gift_received_for` | `owner uuid` | `json` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `join_channel` | `—` | `uuid` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `join_public_channel` | `conv uuid` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `limited_release_add_item` | `p_release_id uuid, p_gift_id text, p_rarity text, p_supply integer, p_price numeric, p_card_url text DEFAULT NULL::text, p_animation_url text DEFAULT NULL::text, p_sort_order integer DEFAULT 0` | `uuid` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `limited_release_create` | `p_name text, p_slug text, p_season text DEFAULT NULL::text` | `uuid` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `limited_release_end` | `p_release_id uuid` | `text` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `limited_release_list` | `—` | `jsonb` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `limited_release_my_instances` | `—` | `jsonb` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `limited_release_publish` | `p_release_id uuid` | `text` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `limited_release_purchase` | `p_release_item_id uuid, p_conv uuid` | `jsonb` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `limited_release_purchase_self` | `p_release_item_id uuid` | `jsonb` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `mark_listened` | `msg uuid` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `mark_read` | `conv uuid` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `purge_expired` | `conv uuid` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `redeem_promo_code` | `p_code text` | `jsonb` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `remove_username` | `name text` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `rename_group` | `conv uuid, new_name text` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `report_user` | `target_username text, reason text, evidence text[] DEFAULT '{}'::text[]` | `text` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `sell_gift` | `msg uuid` | `numeric` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `send_gift` | `conv uuid, gift text` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `set_channel_avatar` | `conv uuid, url text` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `set_chat_flags` | `conv uuid, mute boolean, arch boolean` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `set_chat_label` | `conv uuid, lbl text, color text` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `set_chat_pinned` | `conv uuid, val boolean` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `set_chat_ttl` | `conv uuid, secs integer` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `set_message_deleted` | `msg uuid, del boolean` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `set_pinned` | `conv uuid, msg uuid` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `set_privacy_rule` | `viewer uuid, hide_avatar boolean, hide_gifts boolean` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `submit_appeal` | `text_in text` | `text` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `sync_group_keys` | `items jsonb` | `integer` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `sync_message_wraps` | `items jsonb` | `integer` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `toggle_reaction` | `msg uuid, emoji text` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |
| `update_channel` | `conv uuid, new_name text, new_description text` | `void` | `postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres` |

## Рекомендации по Android

1. Не генерировать API слой из одних только имен. Сигнатура не описывает правила доступа, ограничения и побочные эффекты.
2. Сохранять аргументы и типы без потери UUID/nullability/defaults.
3. Не предоставлять admin RPC в обычном пользовательском UI. Серверные MFA/staff проверки должны быть покрыты тестами.
4. Денежные, token и limited-gift RPC считать критичными: тестировать конкурентные и повторные запросы, неверного пользователя и подмену аргументов.
5. E2EE RPC (`sync_group_keys`, `sync_message_wraps`) тестировать на подмену user/device/conversation, дубликаты и версии ключей.
6. Это API inventory, не SDK implementation. Сначала добавить contract tests и негативные проверки.
