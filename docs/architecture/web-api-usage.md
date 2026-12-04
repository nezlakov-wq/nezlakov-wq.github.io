# Moonlit Web — карта фактических backend-вызовов

**Источник:** `index.html` из `main`  
**Проверенный blob SHA:** `e6a76e97191b57120bfda1bacff0e32d6ac33b11`  
**Метод:** статический поиск вызовов Supabase JS; runtime-поведение не тестировалось.

## 1. Клиентские Edge Function invocations

Вызовы через `supabase.functions.invoke`:
- `username-check`
- `yookassa-create`
- `preview`

Дополнительные функции вызываются серверными триггерами/внутренними интеграциями и не найдены как прямые `functions.invoke` вызовы в HTML:
- `push`
- `yookassa-webhook`

Не создавать Android HTTP endpoints для webhook или push-dispatch. Это backend-to-backend flows.

## 2. RPC, вызываемые Web

Ниже — уникальные имена RPC, найденные в исходнике. Частота — число статических вхождений в `index.html`, не число реальных сетевых запросов.

| RPC | Вхождений |
|---|---:|
| `get_public_profiles` | 4 |
| `limited_release_list` | 3 |
| `mark_read` | 3 |
| `admin_role` | 2 |
| `set_chat_flags` | 2 |
| `sync_group_keys` | 2 |
| `delete_my_account` | 1 |
| `limited_release_purchase_self` | 1 |
| `limited_release_purchase` | 1 |
| `sell_gift` | 1 |
| `add_username` | 1 |
| `remove_username` | 1 |
| `redeem_promo_code` | 1 |
| `send_gift` | 1 |
| `toggle_reaction` | 1 |
| `set_pinned` | 1 |
| `edit_message` | 1 |
| `limited_release_my_instances` | 1 |
| `set_privacy_rule` | 1 |
| `get_public_profile_details` | 1 |
| `gift_count_for` | 1 |
| `gift_received_for` | 1 |
| `get_ice_servers` | 1 |
| `mark_listened` | 1 |
| `join_public_channel` | 1 |
| `join_channel` | 1 |
| `limited_release_create` | 1 |
| `limited_release_add_item` | 1 |
| `limited_release_publish` | 1 |
| `limited_release_end` | 1 |
| `admin_set_mod` | 1 |
| `admin_list_mods` | 1 |
| `admin_stats` | 1 |
| `admin_list_badges` | 1 |
| `admin_list_log` | 1 |
| `admin_set_badge` | 1 |
| `admin_list_bans` | 1 |
| `admin_set_ban` | 2 |
| `report_user` | 1 |
| `admin_list_reports` | 1 |
| `admin_list_appeals` | 1 |
| `admin_close_report` | 1 |
| `admin_close_appeal` | 1 |
| `submit_appeal` | 1 |
| `set_channel_avatar` | 1 |
| `rename_group` | 1 |
| `update_channel` | 1 |
| `channel_stats` | 1 |
| `add_conversation_member` | 1 |
| `set_chat_pinned` | 1 |
| `set_chat_label` | 1 |
| `set_chat_ttl` | 1 |
| `purge_expired` | 1 |
| `set_message_deleted` | 1 |

Всего: 55 уникальных RPC names, 66 статических вызовов.

## 3. Таблицы, к которым обращается Web напрямую

Найденные `.from(...)` источники:
- `contacts`
- `conversation_members`
- `conversations`
- `gift_sales`
- `gifts`
- `group_keys`
- `messages`
- `privacy_rules`
- `profiles`
- `push_subscriptions`
- `stories`
- `user_badges`
- `user_bans`
- `user_devices`
- `user_keys`
- `username_aliases`

Найденные Storage buckets:
- `avatars`
- `chat-media`
- `report-evidence`
- `story-media`

Прямые обращения должны сохранять действующие grants/RLS; Android не должен получать более широкие права, чем Web.

## 4. Приоритетные домены Android API

### Auth / profile
- Supabase Auth session.
- `profiles` + `get_public_profiles` / `get_public_profile_details`.
- `contacts`, `username_aliases`, `user_devices`.

### Messaging
- `conversations`, `conversation_members`, `messages`.
- RPC: `mark_read`, `mark_listened`, `edit_message`, `set_message_deleted`, `toggle_reaction`, `set_pinned`.
- Не добавлять произвольные update-права в Android: использовать существующие ограниченные операции.

### E2EE
- `user_keys`, `group_keys`.
- RPC: `sync_group_keys`, `sync_message_wraps`.
- Перед реализацией Android согласовать сериализацию ключей, алгоритмы, версионирование, recovery и multi-device.

### Gifts / economy
- RPC: `send_gift`, `sell_gift`, `limited_release_list`, `limited_release_purchase`, `limited_release_purchase_self`, `limited_release_my_instances`, promo RPC.
- Не списывать баланс и не увеличивать minted_count на клиенте.

### Calls
- `get_ice_servers` — получение ICE configuration.
- Проверить отдельно signaling flow и Realtime события. Вызовы и signaling не моделировать как сообщения без подтверждения текущей схемы.

### Payments / Plus
- `yookassa-create` — единственная найденная клиентская точка создания checkout.
- `yookassa-webhook` — серверная верификация и settlement, не клиентский endpoint.
- Клиент после возврата платежа должен перечитать актуальный профиль/Plus status; не доверять query параметру `payment=done`.

## 5. Ограничения анализа

- Поиск статический и охватывает только текущий `index.html` из `main`.
- Динамически собранные RPC имена и вызовы внутри внешних скриптов могут быть не обнаружены.
- Список не заменяет проверку runtime network traces.
- Не проверены здесь каждый аргумент RPC, каждый обработчик Realtime и все пути обновления таблиц.
- Никаких изменений Web-кода, backend или production settings не выполнялось.

## 6. Следующий технический шаг

Сопоставить все 55 RPC с фактическими SQL-сигнатурами и телами, затем сделать единый контракт для Android. Особое внимание: админские RPC, пользовательские key-sync RPC, вызовы и изменения сообщений. Для каждого метода добавить позитивные и негативные тесты авторизации.
