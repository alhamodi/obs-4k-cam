# Cloud Production Architecture & Deployment Guide — OBS 4K Cam v4.0

**لماذا لا يكفي GitHub Pages؟**
- GitHub Pages يستضيف ملفات HTML/JS/CSS ثابتة فقط، ولا يشغّل خادم Python أو WebSocket أو واجهات `/api/sessions` و`/ws/signal`، وإذا لم يُفعَّل من إعدادات المستودع يُرجع `HTTP 404`.
- خادم الإشارات المدمج (`web/server/signaling_server.py`) يقدّم **الاثنين معاً** عبر حاوية إنتاجية واحدة:
  1. واجهة PWA (`web/pwa/`) عبر HTTPS مع Service Worker.
  2. خادم WebSocket (`wss://.../ws/signal`) وREST APIs (`/api/sessions`, `/api/pair-info/:token`, `/api/ice-config`, `/healthz`).

---

## مقارنة منصات الاستضافة (Render vs Fly.io vs Railway vs VPS)

| المعيار | Fly.io | Railway | Render (Docker) | VPS + Docker + Coturn |
|---|---|---|---|---|
| **WebSockets (`wss://`)** | دعم كامل وأصيل، زمن استجابة منخفض (مناطق قريبة مثل `fra`/`ams`) | دعم كامل عبر HTTPS/WSS | دعم كامل؛ خطة Free تنام بعد الخمول | تحكم كامل بدون أي حدود |
| **التشغيل المستمر (Zero Cold Start)** | نعم (`min_machines_running = 1` مدفوع رخيص جداً) | نعم (`Starter/Hobby`) | يتطلب خطة `Starter` لتجنب نوم الخدمة | دائم 24/7 |
| **سهولة النشر** | `fly launch` من `deploy/fly.toml` | نقرة واحدة أو `railway up` من `deploy/railway.json` | Blueprint من `deploy/render.yaml` | `docker compose up -d` |
| **إمكانية استضافة TURN** | ممكن عبر IPv4 مخصص | ممكن عبر TCP/External | لا يستضيف UDP TURN (استخدم Cloudflare TURN / Metered / coturn خارجي) | مثالي لتشغيل `coturn` بجانب Signaling |
| **التوصية** | **الأفضل للسرعة والتشغيل الفوري عالمياً** | **الأسهل والأسرع ربطاً مع GitHub** | مناسب للـ Web + TURN خارجي | **الأقوى للاستوديوهات الاحترافية مع TURN مدمج** |

---

## المتغيرات البيئية المطلوبة للإنتاج (Environment Variables)

> **تنبيه أمني:** لا تضع أبداً قيمة `STUDIO_ADMIN_TOKEN` أو `TURN_SHARED_SECRET` داخل GitHub Repository. أدخلها فقط في لوحة **Secrets / Environment Variables** لمنصة الاستضافة.

- `HOST=0.0.0.0`
- `PORT=9440` (أو ما توفره المنصة تلقائياً)
- `DISABLE_PARENT_WATCHDOG=1` (إلزامي داخل الحاويات السحابية حتى لا يغلق الخادم بـ PID 1)
- `STUDIO_ADMIN_TOKEN=<random-secret-32-chars>` (يُستخدم في macOS عبر Keychain فقط؛ لا يُرسل إطلاقاً للهواتف)
- `STUN_URLS=stun:stun.l.google.com:19302,stun:stun1.l.google.com:19302`
- `TURN_URLS=turn:<your-turn-host>:3478?transport=udp,turns:<your-turn-host>:5349?transport=tcp`
- `TURN_SHARED_SECRET=<coturn-static-auth-secret>` *(يفضّل على كلمة المرور الثابتة؛ يولّد الخادم بيانات HMAC-SHA1 مؤقتة لكل جلسة QR)*
- أو بديلاً: `TURN_USERNAME` و`TURN_CREDENTIAL`
- `ALLOWED_ORIGINS=*` (أو رابط PWA المحدد عبر HTTPS عند فصل الواجهة عن الخادم)

---

## خطوات النشر السريع

### الخيار 1: Fly.io (موصى به)
```bash
fly launch --config deploy/fly.toml --no-deploy
fly secrets set STUDIO_ADMIN_TOKEN="$(python3 -c 'import secrets; print(secrets.token_urlsafe(32))')"
# اختياري لتفعيل TURN للشبكات المغلقة والبيانات الخلوية:
fly secrets set TURN_URLS="turn:..." TURN_SHARED_SECRET="..."
fly deploy --config deploy/fly.toml
```

### الخيار 2: Railway
1. اربط مستودع `alhamodi/obs-4k-cam` (فرع `v4.0-zero-install`) في Railway.
2. يقرأ Railway إعداد `deploy/railway.json` + `deploy/Dockerfile` تلقائياً ويفحص `/healthz`.
3. أضف `STUDIO_ADMIN_TOKEN` (و`TURN_*` اختيارياً) في تبويب **Variables**.

### الخيار 3: Render
1. أنشئ **Blueprint / Web Service** من `deploy/render.yaml`.
2. أدخل `STUDIO_ADMIN_TOKEN` في Environment Variables.
3. تأكد أن الفحص الصحي يشير إلى `/healthz`.

### الخيار 4: VPS ذاتي (`Ubuntu + Caddy HTTPS + Docker + Coturn`)
```bash
cp deploy/.env.example deploy/.env
# عدّل STUDIO_ADMIN_TOKEN وTURN_SHARED_SECRET داخل deploy/.env
docker compose -f deploy/docker-compose.yml up -d --build
```
وضَع Reverse Proxy (Nginx أو Caddy أو Cloudflare Tunnel) أمام المنفذ `9440` لتقديم HTTPS وWSS.

---

## ربط الخادم المنشور بتطبيق macOS Studio
1. افتح **OBS 4K Cam v4.0** على الماك ← **Settings** (أو نافذة `+ ADD CAMERA`).
2. أدخل رابط الخادم السحابي مثلاً: `https://obs-4k-cam-signaling.fly.dev`
3. أدخل `STUDIO_ADMIN_TOKEN` (يُحفظ داخل **macOS Keychain** المشفر فقط).
4. عند الضغط على **+ ADD CAMERA**، تصدر جميع رموز QR روابط `https://.../pair/<token>` جاهزة للعمل من أي شبكة Wi-Fi أو 4G/5G دون فتح منافذ على جهاز الماك.
