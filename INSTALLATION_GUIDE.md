# OBS 4K Cam v3.2.0 — Installation & Universal Connect Guide
# دليل التثبيت والاتصال الشامل — OBS 4K Cam v3.2.0

---

## العربية

### 1. تثبيت تطبيق الاستوديو على macOS
1. حمّل ملف `OBS-4K-Cam-macOS.dmg` من صفحة الإصدار أو شغّل محلياً من `macos/build/OBS-4K-Cam-macOS.dmg`.
2. اسحب **OBS 4K Cam.app** إلى مجلد **Applications**.
3. عند التشغيل الأول، إذا ظهر تنبيه Gatekeeper (توقيع محلي Ad-hoc بدون شهادة Developer ID)، انقر بالزر الأيمن ← **Open** ← **Open**.
4. لتشغيل النفق السحابي الآمن HTTPS للـ PWA خارج الشبكة، يُنصح بتثبيت `cloudflared` على الماك:
   ```bash
   brew install cloudflared
   ```

### 2. توصيل أي هاتف خلال ثوانٍ (Scan QR → Live)
1. افتح **OBS 4K Cam** على الماك واضغط زر **+ ADD CAMERA** في الشريط العلوي.
2. اختر وضع **ويب فوري بدون تثبيت (WebRTC)** أو **التطبيق الأصلي (SRT 4K)**.
3. امسح رمز QR بكاميرا الهاتف:
   - **Android (بدون تثبيت التطبيق):** تفتح صفحة الويب PWA (يمكنك تثبيتها على الشاشة الرئيسية عبر قائمة المتصفح)، ثم اسمح بالكاميرا والميكروفون واضغط **START CAMERA**.
   - **iPhone / iPad (بدون تثبيت التطبيق):** تفتح صفحة الويب في Safari، اضغط **START CAMERA** واسمح بالكاميرا والميكروفون (يتطلب رابط HTTPS عبر النفق أو GitHub Pages).
4. تظهر صورة الهاتف مباشرة في **Camera Wall** داخل OBS 4K Cam وتُضاف تلقائياً كـ **Browser Source** داخل OBS Studio دون مصادر مكررة.

### 3. تثبيت تطبيق الهاتف الأصلي (SRT 4K)
- **Android APK:** حمّل `OBS-4K-Cam-Android.apk` من مخرجات GitHub Actions / GitHub Releases وثبّته مباشرة (موقّع بمفتاح Debug قابل للتثبيت المباشر إذا لم يُضف Android Keystore؛ أو بمفتاح الإصدار الرسمي عند توفر Secrets). بعد التثبيت، افتح رابط `obs4kcam://pair?...` أو امسح/الصق رابط الإقران في زر الاكتشاف (ضغطة مطولة على أيقونة البحث).
- **Android AAB:** مخصص للنشر على Google Play (`OBS-4K-Cam-Android.aab`).
- **iPhone (iOS):** إصدارات المتجر/TestFlight تتطلب توقيع Apple Developer (`.p12` + Provisioning Profile). استخدم مسار **Safari PWA (WebRTC)** فوراً دون تثبيت، أو ابنِ مشروع `ios/` عبر Xcode على جهاز Mac / عبر Workflow `ios-testflight.yml` بعد إضافة شهادات Apple في GitHub Secrets.

### 4. رابط بوابة الويب الموحدة (PWA Portal)
- https://alhamodi.github.io/obs-4k-cam/
- يتطلب تفعيل **GitHub Pages (GitHub Actions)** من إعدادات المستودع بعد رفع الكود وتشغيل Workflow البناء.

---

## English

### 1. macOS Studio App Installation
1. Download `OBS-4K-Cam-macOS.dmg` (or use local `macos/build/OBS-4K-Cam-macOS.dmg`).
2. Drag **OBS 4K Cam.app** into **Applications**.
3. If signed ad-hoc locally, right-click **Open** on first launch.
4. For automatic public HTTPS QR URLs (required by iOS Safari / Android Chrome `getUserMedia` outside localhost), install Cloudflare Quick Tunnel:
   ```bash
   brew install cloudflared
   ```

### 2. Universal QR Camera Connect (No IP / Port Entry)
1. Click **+ ADD CAMERA** in the top status bar of **OBS 4K Cam** on Mac.
2. Choose **Instant Web Camera (WebRTC)** or **Native App (SRT 4K)**.
3. Scan the QR code with your phone camera:
   - Opens the mobile WebRTC pairing page (`web/pwa/pair/`).
   - Requests Camera/Microphone permission only when you tap **START CAMERA**.
   - Streams video & audio directly to macOS Camera Wall and auto-attaches a deduplicated `browser_source` (`reroute_audio: true`) in OBS Studio via OBS WebSocket v5.

### 3. Native Mobile Apps (High-Bitrate 4K HEVC SRT)
- **Android (`OBS-4K-Cam-Android.apk` / `OBS-4K-Cam-Android.aab`):** Built automatically in GitHub Actions `.github/workflows/build-all.yml`. `OBS-4K-Cam-Android.apk` supports `obs4kcam://pair` deep links cleanly.
- **iOS (`Obs4KCam.xcodeproj`):** Unsigned CI builds verify compilation only and are NOT consumer-installable. Use **TestFlight** workflow (`.github/workflows/ios-testflight.yml` with Apple Developer GitHub Secrets) or build via Xcode locally, or use **Instant Web Camera (Safari PWA)** with zero installation.

### 4. Checksums & Signing Status
- Verify downloads against `SHA256SUMS.txt` attached to the release.
- Inspect `ANDROID_SIGNING_STATUS.txt` and `IOS_SIGNING_STATUS.txt` for exact signing state.
