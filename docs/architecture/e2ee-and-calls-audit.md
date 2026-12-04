# Moonlit — E2EE и звонки: аудит Web-клиента

**Дата:** 2026-12-04  
**Область:** статический анализ `index.html` из `main` + read-only проверка Supabase policies/indexes.  
**Статус:** findings и спецификация для Android; production не изменялся.

## Краткий вывод

В Web-клиенте реализованы два поколения личного шифрования (`e1`, `e2`), отдельные групповые ключи с версиями и WebRTC-звонки с Supabase Realtime broadcast signaling. Это не готовый cross-platform протокол: Android должен воспроизвести точные форматы и семантику, а до этого пройти совместные тест-векторы.

Есть подтверждённые риски хранения ключей и восстановления, потенциальная утечка истории новым участникам группы по текущему поведению ключей, а также слишком широкое право отправки Realtime call-сигналов.

## 1. Фактический E2EE wire format

### 1.1 Ключ аккаунта

- Алгоритм пары ключей: ECDH P-256 (JWK).
- Публичный ключ хранится в `profiles.pub_key`.
- Приватный ключ сериализуется в JWK и оборачивается AES-GCM-256.
- Ключ обёртки выводится из пользовательского секрета через PBKDF2-HMAC-SHA-256, 200 000 итераций, соль 16 байт.
- AES-GCM IV — 12 байт.
- `user_keys.enc_priv` хранит JSON `{s,i,d}` в base64.
- Web-клиент использует отдельный account private key в `localStorage` под ключом `moonlit-priv-<userId>`.

### 1.2 Устройство

- `getDeviceId()` сохраняет UUID в `localStorage` как `moonlit-device-id`.
- `ensureDevice()` генерирует ECDH P-256 keypair для устройства.
- Публичная часть записывается в `user_devices.pub_key`, вместе с `user_id`, `device_id`, именем и временем активности.
- Приватная часть хранится в открытом виде в `localStorage` как `moonlit-dev-priv-<userId>-<deviceId>`.
- Восстановление публичного JWK из приватного JWK в коде удаляет только поле `d`.

### 1.3 Личные сообщения: e1

- Shared key получается через ECDH между account private key отправителя и account public key собеседника.
- Из ECDH напрямую выводится AES-GCM-256 key.
- Payload: `e1:<base64(iv)>:<base64(ciphertext+tag)>`.
- IV: 12 случайных байт.
- В текущем коде нет явного HKDF/context separation и AAD, привязанного к conversation/message/version.

### 1.4 Личные сообщения: e2

- Для каждого сообщения создаётся случайный AES-GCM-256 content key.
- Текст шифруется один раз; content key оборачивается отдельно для каждого зарегистрированного устройства каждого участника через одноразовую ECDH P-256 пару и AES-GCM.
- Дополнительно создаётся wrap для account public key с `d: "acct"`, чтобы открыть сообщение на новом устройстве после разблокировки account key.
- JSON envelope: `{v:2,i,c,k}`, где `k[]` содержит `{u,d,e,i,w}`.
- Внешний payload: `e2:<base64(utf8(JSON envelope))>`.
- В `messages.key_version` для личных e2 сообщений записывается 0.
- `encryptForConv()` пытается e2, но при любой ошибке делает fallback на e1. Это скрытая деградация формата, о которой Android-клиент не должен делать собственных предположений.

### 1.5 Групповые сообщения

- Группы используют общий случайный 256-битный AES-GCM ключ и payload e1 с номером версии в `messages.key_version`.
- Ключ группы оборачивается отдельно для каждого устройства участника и дополнительно для account public key.
- Wrapped group key имеет префикс `g1:` и JSON `{e,i,c}` в base64.
- Строки хранятся в `group_keys` по conversation, user, key_version, device_id.
- В БД найдены два одинаковых уникальных expression indexes:
  - `group_keys_uniq`
  - `group_keys_unique_target_version_device`
  Оба индексируют `(conversation_id,user_id,key_version,COALESCE(device_id,''))`. Перед upsert учитывать именно этот expression conflict target; обычный `ON CONFLICT (conversation_id,user_id,key_version,device_id)` не эквивалентен.
- `sync_group_keys` и `sync_message_wraps` — существующие RPC для добавления wraps, их серверные проверки уже описаны в `backend-inventory.md`.

### 1.6 Перенос на новые устройства

- `syncOwnGroupKeys()` добавляет wraps групповых ключей для устройств текущего пользователя.
- `syncOwnWraps()` добавляет message-key wraps для новых устройств, не меняя основной ciphertext.
- История обходится страницами по 200 сообщений, максимум 10 страниц (до 2 000 сообщений за один проход). Сообщения старше этого диапазона не будут автоматически обработаны данным проходом.
- Перенос требует старое устройство с доступным private key/content key; сервер не может самостоятельно расшифровать и перевыпустить wraps.

## 2. Подтверждённые E2EE findings

### E2EE-01 — приватные ключи доступны JavaScript через localStorage
**Приоритет: высокий. Подтверждено исходником.**

Account private JWK и per-device private JWK хранятся в открытом виде в `localStorage`. Любой исполняемый same-origin JavaScript (например, при XSS) может прочитать их и получить доступ к соответствующим ключам. Утечка localStorage/профиля браузера также раскрывает эти ключи.

**Рекомендации:**
1. Не хранить приватные JWK в открытом виде.
2. Для Android использовать Android Keystore и неэкспортируемые ключи; не пытаться буквально повторить localStorage-модель.
3. Для Web спроектировать отдельное защищённое хранение с учётом того, что XSS всё равно может использовать доступный приложению ключ для расшифровки во время активной сессии.
4. До реализации проверить все места, где ключ сериализуется, экспортируется, кешируется и очищается.

### E2EE-02 — recovery code генерируется, но unlock его не использует
**Приоритет: высокий. Подтверждено исходником.**

`makeRecoveryForMe()` создаёт резервный код и сохраняет зашифрованный private JWK в `user_keys.enc_recovery`. Однако `askUnlock()` вызывает только `setupKeys(user,password)`, а `setupKeys()` читает только `enc_priv` и пытается расшифровать его введённой строкой. Код не загружает `enc_recovery` и не пробует восстановить ключ через него. Поэтому интерфейс обещает вход по резервному коду, но текущая реализация не завершает такой recovery flow.

**Рекомендации:** реализовать отдельный recovery branch: получить `enc_recovery`, нормализовать код, расшифровать приватный ключ, проверить его соответствие публичному ключу и только после успешной проверки безопасно переобернуть ключ новым секретом. Добавить тест восстановления на чистом устройстве.

### E2EE-03 — новый участник группы получает текущий ключ без ротации
**Приоритет: средний/высокий, зависит от ожидаемой политики истории. Подтверждено исходником.**

`addToGroup()` сначала добавляет участника через RPC, затем получает текущий group key и создаёт для нового пользователя wraps именно этой версии. Ключ не ротируется. Если старые сообщения группы зашифрованы тем же key_version, новый участник может расшифровать их после получения доступа к сообщениям.

Это не обязательно ошибка, если продукт намеренно показывает новым участникам всю историю. Если ожидается доступ только к сообщениям после вступления, это нарушение границы конфиденциальности.

**Рекомендации:** явно выбрать политику истории. Для «только после вступления» атомарно ротировать ключ при добавлении участника, выдавать новый ключ только текущим участникам и фиксировать cutoff/version для истории.

### E2EE-04 — fallback e2 → e1 выполняется молча
**Приоритет: средний. Подтверждено исходником.**

Любая ошибка в `encryptForDevices()` перехватывается в `encryptForConv()`, после чего клиент пытается отправить e1 с account key. Это обеспечивает обратную совместимость, но скрывает проблемы регистрации устройств/получения ключей и может создавать разные ожидания у клиентов.

**Рекомендации:** логировать downgrade без секретов, отображать состояние совместимости и определить явную политику: разрешён ли e1 fallback для Android/Web и в каких случаях. Никогда не понижать формат из-за ошибки, которую можно спутать с атакой или повреждением key state, без отдельного решения.

### E2EE-05 — синхронизация wraps ограничена последними 2 000 сообщениями за проход
**Приоритет: средний. Подтверждено исходником.**

`syncOwnWraps()` читает максимум 10 страниц по 200 сообщений. У аккаунтов с более длинной историей старые e2-сообщения могут не получить wraps нового устройства автоматически.

**Рекомендации:** использовать курсор/постраничный фоновый процесс до исчерпания истории, фиксировать прогресс и повторять безопасно; проверить лимиты RPC `sync_message_wraps` и Storage/Data API.

### E2EE-06 — смена пароля Auth и переобёртка ключа не атомарны
**Приоритет: средний. Подтверждено последовательностью операций.**

`changePassword()` сначала меняет пароль Supabase Auth, затем шифрует приватный ключ новым паролем и обновляет `user_keys.enc_priv`. Если обновление БД завершится ошибкой после успешной смены Auth-пароля, ключ останется обёрнут старым секретом, а пользователь уже будет входить новым паролем.

**Рекомендации:** сделать предварительную подготовку и проверку нового ciphertext до смены Auth, затем выполнять контролируемый переход с повторяемым восстановлением/rollback-процессом. Добавить fault-injection тест между двумя операциями.

## 3. Звонки — фактический протокол

### 3.1 Signaling

- Для входящих сигналов клиент подписывается на private Realtime topic `call-<recipientUserId>`.
- Для отправки `sendCall(uid,payload)` открывает private topic `call-<uid>`, отправляет broadcast event `call` и удаляет канал.
- Типы личных сообщений: `invite`, `ringing`, `answer`, `decline`, `end`.
- В payload находятся поля `type`, `callId`, `from`, `fromName`, `video`, `sdp` по типу события.
- ICE кандидаты собираются через `waitIce()`; клиент ждёт максимум 4 секунды и отправляет SDP вместе с собранными ICE candidates (non-trickle ICE).
- `get_ice_servers()` возвращает ICE servers; при ошибке остаётся только публичный Google STUN fallback.
- При возвращении вкладки и восстановлении сети входящий канал пересоздаётся.
- Личный звонок: один RTCPeerConnection между двумя клиентами.
- Групповой звонок: mesh-соединение каждого участника с каждым; лимит в UI — 4 участника.
- В групповых событиях используются `ginvite`, `gdecline`, `gjoined`, `gpresent`, `goffer`, `ganswer`, `gleft`.
- История звонков — обычные записи `messages.kind='call'`, которые создаёт только исходящий клиент; payload шифруется как сообщение чата.

### 3.2 Подтверждённая проблема Realtime authorization
**CALL-01 — авторизованный пользователь может отправлять broadcast в чужой call topic. Приоритет: средний.**

Read-only проверка `pg_policies` для `realtime.messages` показала:

- `calls_receive_own`: SELECT разрешён только для topic `call-<auth.uid()>`.
- `calls_send_allowed`: INSERT разрешён для собственного topic **или для любого topic вида `call-%`**, если `privacy_blocks(<recipient UUID>,'hide_calls')` не блокирует получателя.

Политика ограничивает получателя настройкой приватности, но не проверяет, что `payload.from` совпадает с `auth.uid()`. Клиентский обработчик использует `p.from` как идентификатор звонящего и не сверяет его с подтверждённой сервером личностью отправителя.

**Последствие:** любой авторизованный аккаунт может отправлять ложные call-события в чужие call topics и подставлять произвольное поле `from`, создавая возможность спуфинга/спама входящими приглашениями. Эта политика не даёт отправителю читать ответы из чужого topic (SELECT ограничен своим UID), поэтому не следует преувеличивать finding до доступа к звонкам или перепискам.

**Рекомендации:**
1. Проверять в Realtime policy, что broadcast topic соответствует UID получателя и серверно подтверждённому отправителю, либо перенести signaling в серверный endpoint с проверкой участников и состояния вызова.
2. Не считать `from`, `fromName`, `convId` и список участников из клиентского payload доверенными.
3. В payload использовать серверно подписанную/проверяемую call-session identity и nonce; проверять участника и callId на каждом событии.
4. Добавить rate limit на приглашения и негативные тесты: пользователь A не может выдать себя за B, писать произвольным получателям и слать повторные invite.

### 3.3 Защита медиапотока

WebRTC использует стандартный защищённый транспорт DTLS-SRTP; аудио/видео не записываются в таблицу сообщений. В текущем клиентском коде не найден отдельный прикладной E2EE-слой или проверка отпечатка собеседника, привязанного к account identity. Поэтому корректнее описывать звонки как WebRTC transport-encrypted, а не как независимо подтверждённые identity-bound E2EE звонки. При использовании TURN сервер пересылает зашифрованный медиатрафик, но сам по себе TURN не расшифровывает DTLS-SRTP.

Групповые звонки — mesh, а не SFU: при четырёх участниках у каждого клиента может быть несколько независимых RTCPeerConnection. Это важно для расхода батареи/сети и Android архитектуры.

## 4. Требования к Android-совместимости

1. Реализовать парсеры и сериализаторы для `e1`, `e2`, `g1` с точным base64/UTF-8/JWK поведением.
2. Сохранить `key_version=0` для личных сообщений и реальные group key versions.
3. Проверить account-wrap и device-wrap на нескольких устройствах, включая отсутствие device row и старые клиенты.
4. Не использовать Android Keystore как будто он автоматически совместим с экспортируемыми Web JWK. Нужен мост/миграция ключей и согласованная модель recovery.
5. Согласовать group membership history policy и rotation semantics до выпуска Android.
6. Повторить WebRTC signaling события и состояние вызова, но исправить server-side authorization прежде чем включать Android signaling.
7. Проверить call lifecycle при background/foreground, сети, отказе разрешений, отказе ICE, параллельных звонках и таймаутах.
8. Не открывать Android доступ к `push` shared-secret или другим server-only функциям.

## 5. Contract tests — обязательный минимум

### E2EE
- Web encrypt → Android decrypt и Android encrypt → Web decrypt для e1/e2/g1.
- Неверный пароль, неверный IV, повреждённый ciphertext, повреждённый wrap.
- Новое устройство: account wrap и device wrap.
- Ротация device key, удаление устройства, повторная синхронизация wraps.
- Добавление/удаление участника группы и проверка доступа к сообщениям до/после изменения состава.
- Recovery code на чистом устройстве.
- История более 2 000 сообщений и возобновление синхронизации.
- Сбой записи `enc_priv` после смены пароля Auth.

### Calls
- Авторизованный получатель читает только свой topic.
- Отправитель не может spoof `from` или отправить broadcast в topic произвольного получателя.
- Участник не может принять/завершить чужой callId.
- Дубликаты/устаревшие invite, answer, end и group events игнорируются.
- Сетевой reconnect и повторная подписка не создают дублирующие звонки.

## 6. Ограничения аудита

- Это статический анализ Web-кода и read-only проверка Realtime policies/indexes, а не динамический pentest двух реальных аккаунтов.
- Не проверены все Realtime policy dependencies и фактические runtime claims в проде.
- Не выполнен полный review всех вызовов `sync_group_keys` / `sync_message_wraps` на разных версиях клиентов.
- Не изменялись таблицы, policies, RPC, Auth, TURN, Edge Functions, Web-код, ветка `main` или production deploy.


## 10. Дополнительная проверка call privacy (2026-12-04)

Повторная проверка определения `public.privacy_blocks(uuid,text)` выявила дополнительную проблему: функция обрабатывает `hide_messages`, `hide_groups`, `hide_voice` и `hide_forward`, но не содержит ветки для `hide_calls`. При передаче `hide_calls` функция возвращает `false`. Следовательно, проверка `NOT privacy_blocks(recipient, 'hide_calls')` в политике `calls_send_allowed` не блокирует звонки даже для пользователя, включившего соответствующую настройку.

Также сверено с актуальной документацией Supabase: Realtime RLS authorization вычисляется при подключении к каналу и кешируется на время соединения, а не вызывается для каждого Broadcast payload. Поэтому проверка `payload.from = auth.uid()` внутри такой policy не является надёжным исправлением подмены отправителя.

Подготовлена отдельная спецификация серверного relay и тестов: [call-signaling-hardening.md](./call-signaling-hardening.md). Production не изменялся.


## Correction after ACL verification (2026-12-04)

The earlier conclusion that `calls_send_allowed` currently permits arbitrary cross-user Broadcast writes was too strong and is corrected here. Live database ACL inspection shows `public.privacy_blocks(uuid,text)` is executable by `service_role` only; `authenticated` and `anon` do not have EXECUTE. Since the policy invokes this function for cross-topic writes, authenticated cross-topic INSERTs are expected to fail with a function permission error (unless Realtime evaluates this policy under a different effective role; that must be confirmed by an integration test). The same-topic OR branch may short-circuit and permit writing to one's own topic. Therefore arbitrary spoofed invitations are **not confirmed as currently exploitable**. The confirmed issues are: the helper omits `hide_calls`, the policy depends on a function unavailable to authenticated, and the client trusts payload identity if an event is delivered. The relay remains the correct target architecture, but severity/exploitability must be validated before classifying this as a live spoofing vulnerability.

Live column check confirms `profiles.hide_calls` exists and is nullable boolean. Live ACL check: authenticated_can_execute=false, anon_can_execute=false, service_role_can_execute=true.


## Follow-up: live Realtime test design and client privacy preflight (2026-12-04)

A further read-only check found that authenticated `profiles` SELECT is restricted to the caller's own row (`id = auth.uid()`). The Web helper `peerBlocks(uid, field)` nevertheless selects another user's `profiles.hide_calls`; it catches errors and returns false. Therefore the client-side `hide_calls` preflight is confirmed fail-open under the live RLS policy. The owner can update their own `hide_calls` field, so the setting may persist while the caller cannot reliably read it. End-to-end impact still depends on the Realtime publish authorization result.

The previous two-account runbook was corrected: a sender's channel join may be authorized by either SELECT or INSERT permission, so subscribing to another user's topic does not isolate those permissions. The runbook now uses Supabase's documented no-subscribe REST Broadcast send path to test INSERT authorization independently, while the recipient separately subscribes to their own topic to verify delivery.

Additional artifacts:
- [call-signaling-live-test-runbook.md](./call-signaling-live-test-runbook.md)
- [call-signaling-protocol-matrix.md](./call-signaling-protocol-matrix.md)
- [call-signaling-implementation-blueprint.md](./call-signaling-implementation-blueprint.md)

The live two-account test has not yet been executed. No production schema, RLS policy, Auth setting, TURN configuration, Edge Function, or deployed client was changed.
