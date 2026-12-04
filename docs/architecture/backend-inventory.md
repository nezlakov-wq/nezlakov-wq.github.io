# Moonlit — фактическая инвентаризация backend

**Дата проверки:** 2026-12-04  
**Проект Supabase:** `cqhlkriyfgkhjjnxqvyv`  
**Тип проверки:** read-only introspection; схема и данные не изменялись.  
**Важно:** документ описывает снимок текущей базы, а не гарантирует, что каждая функция уже используется Android-клиентом.

## 1. Обзор схемы

В схеме `public` обнаружено 29 таблиц. У всех 29 таблиц включён RLS.

| Область | Таблицы |
|---|---|
| Аккаунты и приватность | `profiles`, `privacy_rules`, `username_aliases`, `contacts`, `user_devices`, `user_keys`, `user_badges` |
| Чаты и сообщения | `conversations`, `conversation_members`, `messages`, `group_keys` |
| Истории и медиа | `stories` |
| Подарки | `gifts`, `gift_sales`, `gift_releases`, `gift_release_items`, `gift_release_instances` |
| Баланс и платежи | `payments`, `token_ledger`, `promo_codes`, `promo_redemptions` |
| Push и конфигурация | `push_subscriptions`, `push_config`, `turn_config` |
| Модерация | `admin_log`, `user_bans`, `app_moderators`, `user_reports`, `ban_appeals` |

Также есть закрытая схема `private`, в которой находятся внутренние таблицы лимитов и платёжных checkout-intents. Их не следует использовать напрямую из клиентов.

## 2. Основные модели данных

### Профиль
`profiles` содержит:
- идентификатор аккаунта `id`, username и display name;
- avatar/banner/profile background URLs;
- bio, birthday и настройки приватности;
- `balance`, `plus_until`;
- публичный ключ `pub_key` и статус ghost mode.

Клиентская роль `authenticated` на уровне таблицы имеет только `SELECT`. Изменение профиля и защищённых полей должно идти через разрешённые узкие операции/RPC и соответствующие column grants. Android не должен напрямую обновлять баланс или Plus.

### Чаты
- `conversations`: тип чата, создатель, название, канал/группа, публичность, TTL и закреплённое сообщение.
- `conversation_members`: членство и пользовательские настройки чата.
- `messages`: автор, текст, время, реакции, reply, read/listened markers, удаление и тип voice/call.
- `group_keys`: обёрнутые ключи групп по участнику и версии.

У `conversation_members` составной primary key `(conversation_id, user_id)`. У `group_keys` introspection не вернул primary key; до реализации upsert в Android нужно отдельно проверить уникальные индексы/ограничения и использовать фактический conflict target.

### Подарки
- `gifts`: базовый каталог и цена.
- `gift_releases`: сезонный/ограниченный выпуск и статус.
- `gift_release_items`: конкретные позиции, тираж, выпущенное количество, цена, карточка/анимация и редкость.
- `gift_release_instances`: экземпляр, серийный номер, покупатель, получатель и связанное сообщение.

Ограниченная покупка реализована транзакционными RPC `limited_release_purchase` и `limited_release_purchase_self`: блокируется выпуск и позиция, проверяется остаток и баланс, серийный номер назначается в той же транзакции. Это серверная логика; не переносить её в Kotlin/UI.

### Платежи и Plus
- `payments`: provider payment id, user, product, amount, status, timestamps.
- `token_ledger`: история начислений/списаний.
- `profiles.plus_until`: entitlement Plus.
- `private.yookassa_checkout_intents`: durable idempotency state для создания checkout.
- `private.yookassa_payment_rate_limits` и `private.yookassa_webhook_rate_limits`: rate limits.

Текущие product codes в Edge Functions: `plus_month`, `plus_3m`, `plus_12m`, `tokens_50`, `tokens_100`, `tokens_200`, `tokens_500`, `tokens_1000`. Суммы и сроки задаются серверной логикой. Android должен запрашивать checkout через Edge Function и никогда не отправлять собственную сумму как источник истины.

## 3. Storage buckets

| Bucket | Public | Лимит | Допустимые типы |
|---|---:|---:|---|
| `avatars` | Да | 8 MiB | JPEG, PNG, WebP, GIF, AVIF, MP4, WebM, QuickTime |
| `animation` | Да | не задан в bucket metadata | не задан в bucket metadata |
| `chat-media` | Нет | ~10 MiB | application/octet-stream |
| `story-media` | Нет | 20 MiB | JPEG, MP4, WebM, QuickTime |
| `report-evidence` | Нет | 3 MiB | JPEG, PNG, WebP |

Проверенные Storage policies ограничивают приватные story-media по владельцу/доступу к историям, chat-media — членством в беседе и владельцем для удаления, report-evidence — загрузкой владельцем и чтением staff. Avatar bucket публичный: публичные URL доступны без проверки RLS на скачивание, поэтому нельзя помещать туда приватные материалы.

## 4. Edge Functions

Все перечисленные функции в снимке имеют статус ACTIVE.

| Function | verify_jwt | Назначение и замечания |
|---|---:|---|
| `yookassa-create` | Да | Проверяет bearer session через Auth, принимает только известный product code, создаёт durable checkout intent и использует idempotency key YooKassa. |
| `yookassa-webhook` | Нет | Публичный callback; ограничивает размер и частоту, запрашивает актуальный payment/refund у YooKassa server-to-server и передаёт settlement в атомарную RPC. |
| `push` | Нет | Вместо JWT использует отдельный shared secret; ограничивает push endpoint allowlist хостов. Секрет должен оставаться только в серверной конфигурации. |
| `preview` | Да | Требует JWT, ограничивает размер и время запроса, проверяет DNS/IP и повторно валидирует каждый redirect перед загрузкой HTML. |
| `username-check` | Нет | Публичная проверка username с ограничением частоты по хешу IP и серверным lookup RPC. |
| `spotify-search` | Да | Использует серверные Spotify credentials; query ограничивается длиной. |
| `cleanup-legacy-story-objects` | Да | Текущая версия отвечает 404; не считать активным публичным API. |

## 5. RLS и grants — важные наблюдения

- Все 29 таблиц `public` имеют RLS enabled.
- В снимке прав authenticated role не имеет прямого INSERT/UPDATE на `profiles`, `messages`, `payments`, `token_ledger`, `gift_sales` и основные таблицы выпуска подарков; доступ выдаётся точечно, а финансовые/служебные операции идут через серверные функции.
- 14 таблиц отмечены Advisor как RLS enabled / no policy. Среди них 9 в `public` и 5 в `private`. Для этих таблиц в проверенных grants клиентские роли не имеют прямых прав, а служебный доступ остаётся у `service_role`. Это похоже на намеренное закрытие, а не автоматически на уязвимость.
- `profiles` не предоставляет общий прямой SELECT всем пользователям; публичные сведения обслуживаются отдельными scoped RPC.
- Политики чатов/сообщений используют членство в `conversation_members`; политики Storage проверяются отдельно и не наследуют RLS таблиц приложения.

## 6. SECURITY DEFINER — интерпретация Advisor

Advisor сообщает 62 функции `SECURITY DEFINER`, исполняемые ролью `authenticated`. Сам факт такого предупреждения не доказывает 62 уязвимости: часть функций — намеренные RPC, RLS helpers или пользовательские действия.

Проверенные примеры:
- `admin_list_reports` и `admin_close_report` вызывают `require_mfa()` и проверяют `is_staff(auth.uid())`.
- `limited_release_purchase` и `limited_release_purchase_self` берут пользователя из `auth.uid()`, проверяют доступ/остаток/баланс и выполняют списание и выпуск экземпляра в одной транзакции.
- `send_gift` проверяет авторизацию, членство, тип чата, получателя и баланс.
- `mark_read` проверяет членство и учитывает ghost mode.
- `reserve_yookassa_checkout`, `complete_yookassa_checkout` и `settle_yookassa_payment` требуют service_role и валидируют product/amount/идентификаторы.
- `current_user_is_staff` возвращает staff статус для текущего `auth.uid()`; он не принимает произвольный user id.
- `count_my_stories` считает истории текущего пользователя через `auth.uid()`.

Это выборочная проверка тел функций, а не полный аудит всех 62. Следующая security-задача — пройти каждую вызываемую из API функцию, проверить аргументы, авторизацию, search_path, права EXECUTE и негативные тесты. Массово отзывать EXECUTE нельзя: приложение использует часть этих RPC.

## 7. Advisor findings

На момент проверки:
1. **Warning — Leaked Password Protection Disabled.** Supabase Auth не блокирует пароли, найденные в утечках. Это реальная настройка усиления защиты аккаунтов; её включение требует отдельного согласованного изменения в Auth settings.
2. **Warning — 62 authenticated SECURITY DEFINER functions executable.** Требует пофункционного review; не является доказательством, что все функции уязвимы.
3. **Info — 14 RLS enabled / no policy.** Сопоставление grants показывает закрытые клиентские таблицы; проверить повторно при изменении прав.

## 8. Что делать дальше перед Android implementation

1. Составить список RPC, реально вызываемых из Web-клиента, и связать их с конкретными пользовательскими сценариями.
2. Для каждого RPC зафиксировать входы, выходы, авторизацию, ошибки и idempotency.
3. Проверить полный список 62 SECURITY DEFINER функций и написать allow/deny тесты.
4. Зафиксировать поведение Auth: email/password, refresh, sign-out, MFA, удаление аккаунта и multi-device sessions.
5. Определить формат push token/device registration для Android; текущая таблица `push_subscriptions` хранит web push endpoint + p256dh/auth, а `user_devices` хранит device_id и pub_key.
6. Согласовать Web/Android E2EE wire format: user key, group key, message wraps, key version, device rotation/recovery. Не заявлять cross-platform E2EE до тестов совместимости.

## 9. Границы выполненной работы

Read-only introspection only. Не изменялись:
- таблицы, колонки, индексы, constraints и миграции;
- RLS policies и grants;
- Storage buckets;
- Edge Functions и secrets;
- Auth settings;
- TURN settings;
- платёжные данные и production records.
