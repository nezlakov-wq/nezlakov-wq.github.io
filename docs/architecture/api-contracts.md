# Moonlit — логические API и контракты данных

**Статус:** целевые контракты для согласования. Это не утверждение, что перечисленные HTTP endpoints уже существуют. Реализацию привязывать к фактической схеме Supabase после read-only инвентаризации.

## 1. Общие правила

- Идентичность пользователя определяется только проверенной Supabase session/JWT.
- Клиент не передаёт user id как доказательство своей личности.
- Все операции ограничиваются RLS и серверной авторизацией.
- Времена передаются в UTC ISO 8601.
- Идентификаторы сущностей непрозрачные; клиент не должен предполагать последовательность UUID.
- Ошибки не раскрывают секреты, SQL, внутренние токены или чужие данные.
- Повторяемые операции используют idempotency key.

## 2. Логические домены

| Домен | Операции клиента | Обязательные серверные проверки |
|---|---|---|
| Authentication | sign in, sign out, refresh session | валидность сессии, ограничения auth |
| Profile | read/update own profile | allowlist изменяемых полей, запрет менять защищённые поля |
| Contacts | list, search, add/remove | права пользователя, приватность поиска |
| Chats | list, create, membership | подтверждение членства и прав участников |
| Messages | history, send, edit/delete own message | членство в чате, авторство, лимиты, идемпотентность |
| Media | upload, retrieve, delete own object | размер/тип файла, ownership, приватность Storage |
| Calls | initiate, accept, decline, end, signaling | участники, допустимое состояние вызова, rate limit |
| Gifts | catalog, purchase, send, inventory | цена, баланс, остаток тиража, уникальность номера |
| Plus | status, checkout, entitlement | проверенный платёж, серверное назначение entitlement |
| Push | register/unregister device token | принадлежность токена аккаунту, защита от утечки |

Эти операции описывают интерфейс поведения. Они могут быть реализованы через Supabase queries, RPC, Edge Functions и Realtime — конкретный транспорт выбирается после аудита существующего backend.

## 3. Минимальные формы данных (логические)

### Message
- `id`: стабильный идентификатор сообщения.
- `chat_id`: чат, к которому относится сообщение.
- `sender_id`: автор, устанавливается/проверяется сервером.
- `client_message_id`: уникальный идентификатор для идемпотентной отправки.
- `body`: текст или структурированное содержимое согласно существующей модели.
- `attachments`: ссылки/идентификаторы объектов Storage, доступ проверяется отдельно.
- `created_at`, `updated_at`: серверные timestamps.
- `status`: единая семантика статуса, согласованная для двух клиентов.

### Chat membership
- `chat_id`
- `user_id`
- `role` (если роли поддерживаются текущей моделью)
- `joined_at`

Клиент не может самостоятельно добавить себя в приватный чат или назначить себе роль.

### Call
- `id`
- `chat_id` или контекст участников согласно существующей модели
- `caller_id`
- `callee_id`
- `state`
- `created_at`, `updated_at`

Переходы состояния валидируются сервером; Realtime payload не является доверенным доказательством права принять вызов.

### Gift inventory
- `gift_id`
- `edition_id`
- `serial_number`
- `owner_id`
- `acquired_at`

Уникальность номера и остаток тиража должны обеспечиваться ограничениями/транзакциями backend. Имена полей предварительные, не заменяют реальную схему.

### Subscription entitlement
- `user_id`
- `plan_id`
- `status`
- `starts_at`
- `expires_at`
- `provider_reference`

Клиент может читать свой entitlement, но не создавать и не продлевать его самостоятельно.

## 4. Идемпотентность

Для операций отправки сообщения, покупки подарка и обработки платежного события:
1. Клиент/провайдер передаёт уникальный ключ операции.
2. Backend сохраняет результат операции атомарно вместе с ключом.
3. Повтор с тем же ключом возвращает исходный результат.
4. Повтор с тем же ключом, но другим содержимым отклоняется.
5. Списание баланса и выдача товара/entitlement выполняются в одной транзакции.

## 5. События синхронизации

Предлагаемые логические события:
- `message.created`
- `message.updated`
- `message.deleted`
- `chat.membership_changed`
- `contact.changed`
- `call.state_changed`
- `gift.inventory_changed`
- `subscription.entitlement_changed`

Каждое событие должно содержать идентификатор события, тип, время, версию/курсор и минимальный payload. Перед отправкой события клиенту backend проверяет, что пользователь имеет право видеть соответствующую сущность.

## 6. Что требуется подтвердить перед реализацией

- Фактические имена таблиц и колонок Supabase.
- Текущие RPC/Edge Function signatures.
- Правила RLS для каждого домена.
- Имеющиеся статусы сообщений и звонков.
- Storage bucket names и политики.
- Платёжный lifecycle YooKassa и существующая идемпотентность webhook.
- Текущая модель подарков, лимитов и сезонных выпусков.
- Есть ли уже согласованный формат E2EE и перенос ключей между устройствами.

До подтверждения этих пунктов не создавать новые таблицы и не менять существующие policies.


## 7. Подтверждённое соответствие текущей Supabase-схеме

По read-only инвентаризации backend (см. `backend-inventory.md`) логические сущности отображаются на реальные таблицы так:

| Логическая сущность | Реальная таблица / механизм |
|---|---|
| Profile | `public.profiles` |
| Chat | `public.conversations` |
| Chat membership | `public.conversation_members` |
| Message | `public.messages` |
| Contact | `public.contacts` |
| Story | `public.stories` |
| User/device key | `public.user_keys`, `public.user_devices` |
| Group key | `public.group_keys` |
| Push subscription | `public.push_subscriptions` (схема Web Push; Android FCM token — отдельная интеграция) |
| Payment | `public.payments` |
| Balance history | `public.token_ledger` |
| Plus entitlement | `public.profiles.plus_until` |
| Gift catalog | `public.gifts` |
| Gift release | `public.gift_releases`, `public.gift_release_items` |
| Owned gift instance | `public.gift_release_instances` |
| Media | Supabase Storage buckets: `avatars`, `chat-media`, `story-media`, `report-evidence`, `animation` |

### Подтверждённые server-side operations

Это существующие RPC/Edge Function names, не новые URL endpoints:

- Чаты/участники: `add_conversation_member`, `join_public_channel`, `mark_read`.
- Подарки: `send_gift`, `limited_release_purchase`, `limited_release_purchase_self`, `limited_release_my_instances`.
- Платежи: Edge Functions `yookassa-create` и `yookassa-webhook`; внутренние RPC `reserve_yookassa_checkout`, `complete_yookassa_checkout`, `settle_yookassa_payment`.
- Публичные профили: `get_public_profiles`, `get_public_profile_details`.
- Push: Edge Function `push` с серверным shared-secret, не клиентский API для произвольных вызовов.

Перед Android-клиентом необходимо проверить сигнатуры и поведение каждого вызываемого RPC, а не создавать одноимённые новые endpoints автоматически.

### Точечные замечания по контрактам

- В реальной `messages` таблице сейчас нет отдельного `client_message_id`; не реализовывать idempotency сообщений на клиенте как будто поле уже существует. Спроектировать её отдельно с миграцией и тестами, если она нужна.
- Статусы read/listened хранятся как UUID-массивы `read_by` и `listened_by`; новые клиенты должны сохранить совместимость либо согласовать отдельную модель статусов.
- В `messages` есть `key_version`, но wire-format шифрования должен быть описан отдельно.
- `push_subscriptions` содержит web push `endpoint`, `p256dh`, `auth`; Android FCM требует отдельной модели регистрации устройства или расширения после проверки существующих клиентских потоков.
- `profiles.plus_until` — фактическое поле срока Plus. Не создавать отдельную таблицу entitlement без доказанной необходимости.
- `group_keys` не вернул primary key в schema introspection; выяснить фактические уникальные индексы перед использованием upsert.
