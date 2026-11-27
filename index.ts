// Проверяет вход через Telegram Login Widget и выдаёт сессию Supabase.
// Деплой: supabase functions deploy telegram-auth --no-verify-jwt
// Секреты: TELEGRAM_BOT_TOKEN, AUTH_PEPPER (случайная строка), ALLOWED_ORIGIN (например https://nurba-zh.github.io)
import { createClient } from "jsr:@supabase/supabase-js@2";

const BOT_TOKEN = Deno.env.get("TELEGRAM_BOT_TOKEN") ?? "";
const PEPPER = Deno.env.get("AUTH_PEPPER") ?? "";
const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
const ORIGIN = Deno.env.get("ALLOWED_ORIGIN") ?? "*";

const cors = {
  "Access-Control-Allow-Origin": ORIGIN,
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const enc = new TextEncoder();

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
}
async function hmac(key: Uint8Array, msg: string) {
  const k = await crypto.subtle.importKey("raw", key, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return new Uint8Array(await crypto.subtle.sign("HMAC", k, enc.encode(msg)));
}
const hex = (b: Uint8Array) => [...b].map((x) => x.toString(16).padStart(2, "0")).join("");
function safeEqual(a: string, b: string) {
  if (a.length !== b.length) return false;
  let r = 0;
  for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return r === 0;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);
  if (!BOT_TOKEN || !PEPPER) return json({ error: "Сервер не настроен: нет TELEGRAM_BOT_TOKEN или AUTH_PEPPER" }, 500);

  let d: Record<string, unknown>;
  try { d = await req.json(); } catch { return json({ error: "bad json" }, 400); }

  // 1. Проверка подписи Telegram: https://core.telegram.org/widgets/login#checking-authorization
  const hash = String(d.hash ?? "");
  const checkString = Object.keys(d)
    .filter((k) => k !== "hash" && d[k] !== undefined && d[k] !== null)
    .sort()
    .map((k) => `${k}=${d[k]}`)
    .join("\n");
  const secret = new Uint8Array(await crypto.subtle.digest("SHA-256", enc.encode(BOT_TOKEN)));
  if (!safeEqual(hex(await hmac(secret, checkString)), hash)) return json({ error: "Подпись Telegram не сошлась" }, 401);
  if (Date.now() / 1000 - Number(d.auth_date) > 86400) return json({ error: "Вход устарел, попробуй ещё раз" }, 401);

  // 2. Аккаунт Supabase, привязанный к Telegram id
  const tgId = String(d.id);
  const username = String(d.username ?? "").toLowerCase();
  const email = `tg${tgId}@telegram.user`;
  const password = hex(await hmac(enc.encode(PEPPER), tgId));
  const app_metadata = { provider: "telegram", tg_id: tgId, tg_username: username };
  const user_metadata = {
    name: [d.first_name, d.last_name].filter(Boolean).join(" ").slice(0, 60),
    photo_url: typeof d.photo_url === "string" && d.photo_url.startsWith("https://") ? d.photo_url : null,
  };

  const admin = createClient(SUPABASE_URL, SERVICE_KEY, { auth: { persistSession: false } });
  const pub = createClient(SUPABASE_URL, ANON_KEY, { auth: { persistSession: false } });

  let { data, error } = await pub.auth.signInWithPassword({ email, password });
  if (error) {
    const created = await admin.auth.admin.createUser({ email, password, email_confirm: true, app_metadata, user_metadata });
    if (created.error) return json({ error: created.error.message }, 500);
    ({ data, error } = await pub.auth.signInWithPassword({ email, password }));
    if (error) return json({ error: error.message }, 500);
  } else if (data.user?.app_metadata?.tg_username !== username || data.user?.user_metadata?.photo_url !== user_metadata.photo_url) {
    // ник или фото в Telegram поменялись — обновим и перевыпустим сессию
    await admin.auth.admin.updateUserById(data.user!.id, { app_metadata, user_metadata });
    ({ data, error } = await pub.auth.signInWithPassword({ email, password }));
    if (error) return json({ error: error.message }, 500);
  }

  return json({ session: { access_token: data.session!.access_token, refresh_token: data.session!.refresh_token } });
});
