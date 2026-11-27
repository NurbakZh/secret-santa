# Тайный Санта 2026

Сайт для Тайного Санты с мемами: комнаты по коду, вишлисты в тенге, жеребьёвка, анонимный чат и вход через Telegram.

- **Сайт** — статический, лежит на GitHub Pages (`index.html`, `config.js`).
- **База и вход** — Supabase (бесплатный тариф): таблицы, права доступа, живые обновления и функция, которая проверяет вход через Telegram.

Без настройки (пустой `config.js`) сайт открывается в демо-режиме: всё работает, но только в одной вкладке.

---

## 1. Бот в Telegram (5 минут)

1. Открой [@BotFather](https://t.me/BotFather) → `/newbot` → придумай имя и username (например `santa67_bot`).
2. Сохрани **токен** бота — он понадобится в шаге 3.
3. Там же отправь `/setdomain`, выбери бота и укажи домен сайта, например `nurba-zh.github.io`.
   Без этого кнопка входа не появится.

## 2. Supabase

1. Зарегистрируйся на [supabase.com](https://supabase.com) → **New project**.
2. **SQL Editor → New query** → вставь весь файл `supabase/schema.sql` → **Run**.
3. **Authentication → Sign In / Providers**:
   - Email-провайдер оставь включённым (через него работают Telegram-аккаунты).
   - **Allow new users to sign up** — выключи: тогда аккаунты создаются только через вход в Telegram.
4. **Project Settings → API**: скопируй **Project URL** и **anon public** ключ.

## 3. Функция входа через Telegram

Нужен [Supabase CLI](https://supabase.com/docs/guides/cli).

```bash
supabase login
supabase link --project-ref <ref-проекта>          # ref — из URL проекта
supabase secrets set TELEGRAM_BOT_TOKEN=<токен бота>
supabase secrets set AUTH_PEPPER=$(openssl rand -hex 32)
supabase secrets set ALLOWED_ORIGIN=https://nurba-zh.github.io
supabase functions deploy telegram-auth --no-verify-jwt
```

`AUTH_PEPPER` — случайная строка, которую нельзя менять после запуска (иначе старые аккаунты не войдут).

## 4. config.js

```js
window.SANTA_CONFIG = {
  supabaseUrl: 'https://xxxx.supabase.co',
  supabaseAnonKey: 'eyJ...',      // anon public — его можно хранить в открытом репозитории
  botUsername: 'santa67_bot',      // без @
  adminTelegram: 'nurba_zh'
};
```

## 5. GitHub Pages

1. Создай репозиторий (например `secret-santa`) и загрузи все файлы.
2. **Settings → Pages → Build and deployment**: Source — *Deploy from a branch*, ветка `main`, папка `/ (root)`.
3. Через минуту сайт будет на `https://<твой-github>.github.io/secret-santa/`.
4. Домен из этого адреса (`<твой-github>.github.io`) должен совпадать с тем, что указан в `/setdomain` у бота.

## 6. Рингтон

Войди на сайт через Telegram как **@nurba_zh** → на главной внизу появится блок «Рингтон „Санта звонит“» → **Выбрать mp3**.
Файл попадает в хранилище Supabase, и его слышат все. Остальные этот блок не видят, а сервер не даст им загрузить файл.

Чтобы сменить админа — поменяй ник в `config.js` **и** в функции `is_site_admin()` в `supabase/schema.sql` (и запусти этот кусок SQL заново).

---

## Что где защищено

| Что | Кто видит |
| --- | --- |
| Комната, участники, бюджет, даты | все, кто вошёл и знает код |
| Вишлист | только сам человек и его Тайный Санта |
| Пары после жеребьёвки | никто напрямую; каждый видит только своего подопечного |
| Анонимный чат | только Санта и его подопечный; подопечный не узнаёт, кто Санта |
| Рингтон | менять может только админ |

Жеребьёвку проводит сервер (`draw_room`), поэтому даже создатель комнаты не видит чужие пары.
Telegram-ник участника берётся из проверенного входа, а не из формы — подделать нельзя.

## Файлы

```
index.html                              сайт
config.js                               настройки (URL, ключ, бот, админ)
supabase/schema.sql                     таблицы, права, жеребьёвка, хранилище
supabase/functions/telegram-auth/       проверка входа через Telegram
```
