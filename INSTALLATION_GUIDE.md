# OBS 4K Cam v4.0 — Zero-Install Universal Studio Guide
# دليل التثبيت والتشغيل — OBS 4K Cam v4.0

---

## العربية

### 1. نشر خادم الإشارات السحابي + TURN (للاتصال من خارج الشبكة المحلية)
- لا يُنصح بالاعتماد على GitHub Pages وحده لأنه يستضيف ملفات ثابتة فقط ولا يشغّل WebSockets (`/ws/signal`).
- انشر الحاوية الإنتاجية في `deploy/` على **Fly.io** أو **Railway** أو **Render** أو **VPS** (التفاصيل والأوامر في `CLOUD_DEPLOYMENT_GUIDE.md`).
- أضف المتغيرات البيئية في لوحة منصة الاستضافة: `STUDIO_ADMIN_TOKEN` و(اختيارياً) `TURN_URLS` و`TURN_SHARED_SECRET`.

### 2. تثبيت تطبيق الاستوديو على macOS
1. ثبّت `macos/build/OBS-4K-Cam-macOS.dmg` (أو النسخة المرفوعة في الإصدارات) واسحب **OBS 4K Cam.app** إلى **Applications**.
2. في **Settings** داخل التطبيق:
   - أدخل رابط خادم الإشارات السحابي `https://...` و`STUDIO_ADMIN_TOKEN` (يُحفظ بأمان في macOS Keychain).
   - أو استخدم الوضع المحلي على نفس الشبكة مع `cloudflared` على Mac.
3. تأكد من تفعيل **OBS WebSocket v5** داخل OBS Studio (`Tools → WebSocket Server Settings` على المنفذ `4455`) وأدخل كلمة المرور في تطبيق الماك.

### 3. توصيل أي هاتف خلال ثوانٍ (Zero-Install QR → OBS)
1. اضغط **+ ADD CAMERA** في الشريط العلوي.
2. امسح رمز QR بكاميرا iPhone أو Android — تفتح صفحة الويب PWA مباشرة دون تثبيت أي تطبيق.
3. اضغط **START CAMERA** واسمح بالكاميرا والميكروفون.
4. تظهر الصورة والصوت مباشرة في شاشات **Preview / Program** بالماك ويُنشأ مصدر مستقل باسم واضح داخل OBS (`CAM 1 — iPhone`، `CAM 2 — Android`) مع التحقق الفعلي من وصول الفيديو والصوت.

### 4. التطبيقات الأصلية الاختيارية (SRT 4K)
- **Android APK / AAB:** متوفرة عبر مخرجات GitHub Actions وتدعم روابط `obs4kcam://pair` وSRT 4K.
- **iOS (`Obs4KCam.xcodeproj`):** التجميع الآلي في CI للتحقق فقط (`IOS_SIGNING_STATUS.txt`)؛ لتثبيت النسخة الأصلية على iPhone استخدم Xcode محلياً أو فعّل `.github/workflows/ios-testflight.yml` بشهادة Apple Developer، أو استخدم **Safari Zero-Install PWA** مباشرةً دون أي تثبيت.

---

## English

1. **Deploy Signaling + TURN (`deploy/`):** Host `deploy/Dockerfile` on Fly.io (`deploy/fly.toml`), Railway (`deploy/railway.json`), Render (`deploy/render.yaml`), or VPS (`deploy/docker-compose.yml`). Set `STUDIO_ADMIN_TOKEN` and optional `TURN_URLS` + `TURN_SHARED_SECRET`. See `CLOUD_DEPLOYMENT_GUIDE.md`.
2. **macOS Studio:** Install `OBS-4K-Cam-macOS.dmg`, configure OBS WebSocket v5 (`4455`) and optional Cloud URL + Token in Keychain.
3. **Zero-Install Phone Connect:** Click `+ ADD CAMERA` → scan QR on iPhone/Android → tap `START CAMERA`. OBS Studio automatically receives a deduplicated `CAM N — <Name>` Browser Source (`OBS_BOUNDS_SCALE_INNER`, `reroute_audio: true`) and reports real decoded video frames + audio packets back to macOS Studio.
