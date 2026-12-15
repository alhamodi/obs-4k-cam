# OBS 4K Cam (v4.0 — Zero-Install Universal Production Studio)

استوديو إنتاج وبث احترافي متعدد الكاميرات (**macOS + iOS + Android + PWA**) يتيح تحويل أي هاتف ذكي إلى كاميرا فيديو وصوت مرتبطة مباشرةً مع **OBS Studio** بطريقتين:
1. **بدون تثبيت أي تطبيق على الجوال (Zero-Install QR → WebRTC):** امسح رمز **QR** بكاميرا الآيفون أو الأندرويد لتُفتح صفحة البث في المتصفح وتبدأ الإرسال فوراً إلى الماك وداخل **OBS Studio** عبر خادم الإشارات السحابي الدائم **HTTPS/WSS**.
2. **مسار البث الأصلي الاحترافي 4K (Native SRT):** تطبيقات **Android** و**iOS** الأصلية للبث منخفض التأخير عبر **SRT (Secure Reliable Transport)** حتى دقة **4K HEVC/H.264** عبر الشبكة المحلية أو الهوتسبوت بدون إنترنت.

---

## المميزات الرئيسية (v4.0)

- **إقران فوري عبر QR Code (Zero-Install WebRTC):**
  - إنشاء جلسة إقران مؤمنة برمز **192-bit** من زر **`+ إضافة كاميرا QR`** في الماك.
  - واجهة جوال سريعة بالمتصفح (iOS Safari / Android Chrome) تدعم التبديل بين الأمامية والخلفية، اختيار الدقة (`720p / 1080p / 4K` وفق عتاد المتصفح)، معدل الإطارات، التحكم بمستوى الصوت (`Gain 0%–200%`)، الفلاش، وإبقاء الشاشة نشطة (`Wake Lock`).
  - قفل الجلسة بهوية الجهاز (`boundDeviceId`) ومنع إعادة استخدام الرمز المسروق، مع إلغاء فوري من الماك.
- **تكامل مباشر ومُتحقق منه مع OBS Studio WebSocket v5:**
  - مصادقة آمنة (`SHA-256 + Base64`) وحفظ كلمة المرور داخل **macOS Keychain** مع **اختبار الاتصال قبل الحفظ**.
  - إنشاء ومزامنة مصادر **`CAM 1 — Wireless Camera`**، **`CAM 2`**، إلخ تلقائياً داخل OBS بدون تكرار، مع ضبط الأبعاد تلقائياً (`OBS_BOUNDS_SCALE_INNER`) ومزامنة الصوت.
  - عرض المشاهد والمصادر الحية الفعلية من OBS مع شريط حالة ملون (متصل / جاري الاتصال / خطأ مصادقة / غير متصل).
- **لوحة إخراج استوديو احترافية على macOS (Multi-Camera Studio):**
  - مراقبا **PREVIEW** و**PROGRAM • ON AIR**، وشبكة **Multiview** مرنة (`2 / 4 / 6 / 8 / Solo`)، وخلاط صوت مرتبط بـ OBS، ومؤشرات جودة الاتصال والنظام الحقيقية، مع دعم العربية (**RTL**) والإنجليزية (**LTR**) والوضع الداكن والفاتح.
- **مسار Native SRT عالي الجودة (Android / iOS):**
  - دعم `H.264` و`HEVC` بالعتاد، اكتشاف تلقائي عبر `UDP 9001`، تحكم يدوي بالتركيز والتعريض وتوازن اللون الأبيض والتكبير، وحماية `Passphrase` في `AndroidKeyStore` / `Apple Keychain`.

---

## تعليمات الاستخدام خطوة بخطوة

### الخطوة 1: تثبيت تطبيق OBS 4K Cam
نزّل آخر نسخة من صفحة الإصدارات:
- **GitHub Release v4.0.0:** https://github.com/alhamodi/obs-4k-cam/releases/tag/v4.0.0
- **macOS:** حمّل `OBS-4K-Cam-macOS.dmg` وافتحه واسحب التطبيق إلى `Applications` (التطبيق موقّع بـ Ad-hoc؛ عند أول تشغيل قد يلزم فتحه بزر الفأرة الأيمن ← **Open**).
- **Android (اختياري لمسار 4K SRT):** حمّل `OBS-4K-Cam-Android.apk` وثبّته مباشرة.
- **iOS:** لا يتطلب تثبيت تطبيق لمسار الكاميرا الفوري عبر **Safari PWA** عند مسح الـ QR.

---

### الخطوة 2: إعداد وربط OBS Studio على الماك
1. افتح برنامج **OBS Studio** على جهاز الماك.
2. من القائمة العلوية اختر:  
   **Tools** ← **WebSocket Server Settings** (أو **الأدوات** ← **إعدادات خادم WebSocket**).
3. فعّل خيار **Enable WebSocket server** وتأكد أن المنفذ (**Server Port**) هو **`4455`**.
4. إذا كانت المصادقة مفعلة (**Enable Authentication**)، اضغط **Show Connect Info** وانسخ **Server Password**.
5. افتح تطبيق **OBS 4K Cam** على الماك، واختر من القائمة الجانبية تبويب **تحكم OBS** (`OBS Control`):
   - تأكد أن المنفذ مضبوط على **`4455`**.
   - ألصق كلمة المرور في حقل **كلمة مرور OBS WebSocket**.
   - اضغط **اختبار وحفظ في Keychain** (`Test & Save Keychain`) ← سيتحول مؤشر OBS في الأعلى إلى **الأخضر (متصل)** وتظهر قائمة مشاهدك ومصادرك الفعلية من OBS.

---

### الخطوة 3: إعداد الخادم السحابي (Cloud Signaling)
التطبيق مهيأ افتراضياً للعمل مع خادم الإشارات الدائم على Railway:
- **Cloud URL:** `https://obs4k-signaling-production.up.railway.app`

لتفعيل توليد رموز QR عبر السحابة:
1. في تطبيق الماك، افتح تبويب **الإعدادات** (`Settings`) ← قسم **Cloud Signaling**.
2. تأكد من وجود الرابط `https://obs4k-signaling-production.up.railway.app`.
3. أدخل رمز الإدارة `STUDIO_ADMIN_TOKEN` الخاص بخدمتك على **Railway** (تحت `obs-4k-cam` ← `obs4k-signaling` ← **Variables**) ثم احفظه ليُخزَّن بأمان في **macOS Keychain**.

> **ملاحظة اختيارية للشبكات الخارجية (`4G / 5G`):** على نفس شبكة الواي فاي يعمل الاتصال مباشرة عبر **STUN**. إذا أردت البث من جوال على بيانات `4G/5G` إلى ماك على شبكة مختلفة بـ Symmetric NAT، أضف متغيري `TURN_URLS` و`TURN_SHARED_SECRET` في إعدادات **Variables** على Railway.

---

### الخطوة 4: توصيل كاميرا الجوال بمسح QR (Zero-Install)
1. من الشريط العلوي في **OBS 4K Cam** على الماك اضغط **`+ إضافة كاميرا QR`** (`+ ADD CAMERA`).
2. سيُنشئ التطبيق جلسة مؤمنة ويظهر رمز **QR**.
3. افتح كاميرا جوالك (**iPhone** أو **Android**) وامسح الرمز لفتح صفحة البث في المتصفح تلقائياً.
4. وافق على إذن **الكاميرا** و**الميكروفون**.
5. اضغط **START CAMERA**.
6. اختر الكاميرا (أمامية/خلفية) والدقة ومعدل الإطارات ومستوى الصوت — سيصل الفيديو والصوت إلى شاشة المعاينة في الماك، ويمكنك مزامنته مباشرة كمصدر داخل **OBS Studio** باسم **`CAM 1 — Wireless Camera`** وتكرار نفس الخطوة لكاميرات إضافية.

---

### الخطوة 5: البث المحلي بدقة 4K عبر SRT (بدون إنترنت)
عند الحاجة لأعلى جودة ممكنة (`4K`) أو في المواقع التي لا يتوفر فيها إنترنت:
1. اربط الماك والهاتف على نفس شبكة الواي فاي أو نقطة الاتصال (**Hotspot**).
2. افتح تطبيق **OBS 4K Cam** على الهاتف واختر الدقة ومعدل الإطارات.
3. سيكتشف تطبيق الماك الهاتف تلقائياً عبر المنفذ `UDP 9001` ويمكنك إضافته كمصدر **SRT (`ffmpeg_source`)** أو عبر **Direct OBS** داخل مشهد `SRT` بضغطة زر.

---

### الخطوة 6: كيف تضيف الكاميرا كمصدر داخل OBS Studio؟

يمكنك إضافة الكاميرا إلى أي مشهد داخل **OBS Studio** **تلقائياً** من تطبيق الماك أو **يدوياً** داخل OBS:

#### أ) الإضافة التلقائية بضغطة زر (المُوصى بها — بعد ربط WebSocket في الخطوة 2)
1. تأكد من ظهور علامة **OBS متصل (الأخضر)** في الشريط العلوي لتطبيق `OBS 4K Cam`.
2. لإضافة **كاميرا واحدة**: انتقل إلى **إدارة الكاميرات** واختر القناة ثم اضغط **إضافة / تحديث في OBS** (أو زر **مزامنة** من تبويب **تحكم OBS**).
3. لإضافة **كل الكاميرات دفعة واحدة**: من تبويب **تحكم OBS** اضغط **تجهيز كل المشاهد والمصادر**.
4. سيُنشئ التطبيق المشهد والمصدر تلقائياً داخل OBS دون تكرار ويضبط الأبعاد ومزامنة الصوت.

#### ب) الإضافة اليدوية لمصدر **SRT 4K** داخل OBS (`Media Source`)
1. داخل OBS، انتقل إلى لوحة **Sources** (المصادر) واضغط **`+`** ← اختر **Media Source** (مصدر وسائط) ثم **OK**.
2. أزل علامة الصح عن **Local File** (ملف محلي).
3. في خانة **Input** أدخل عنوان القناة المطلوبة:
   - **عند البث عبر Studio Relay (لمعاينة الفيديو في الماك وOBS معاً بدون تعارض):**  
     `udp://127.0.0.1:10000?fifo_size=65536&overrun_nonfatal=1` *(للقناة 1 — تزيد بـ +2 لكل قناة: `10002`, `10004`, `10006`)*
   - **أو عند الربط المباشر بـ OBS بدون Studio Relay (`Direct OBS Listener`):**  
     `srt://0.0.0.0:9000?mode=listener&latency=50000` *(للقناة 1 — تزيد بـ +2 لكل قناة: `9002`, `9004`, `9006`)*
4. اضبط الخيارات التالية لضمان أقل تأخير:
   - **Input Format:** `mpegts`
   - **Network Buffering:** `0 MB`
   - فعّل **Use hardware decoding when available**
   - أزل تفعيل **Restart playback when source becomes active**
5. اضغط **OK** ثم وجّه تطبيق الجوال إلى عنوان IP الماك والمنفذ (`9000`) واضغط بدء البث.

#### ج) الإضافة اليدوية لمصدر **WebRTC QR** داخل OBS (`Browser`)
1. داخل OBS، في لوحة **Sources** اضغط **`+`** ← اختر **Browser** (متصفح) ثم **OK**.
2. ألصق رابط مستقبِل OBS الذي يظهر في تطبيق الماك عند إنشاء جلسة QR (بصيغة `https://obs4k-signaling-production.up.railway.app/receiver.html?token=SESSION_TOKEN&role=obs&peerId=obs-cam-1`).
3. اضبط: **Width:** `1920`، **Height:** `1080`، **FPS:** `60`، وفعّل **Control audio via OBS**.
4. اضغط **OK** وسيظهر الفيديو والصوت داخل OBS فور بدء الكاميرا من الجوال.

---

## روابط التنزيل المباشرة (Release v4.0.0)

- **صفحة الإصدار الكاملة:** https://github.com/alhamodi/obs-4k-cam/releases/tag/v4.0.0
- **تطبيق macOS (`.dmg`):** https://github.com/alhamodi/obs-4k-cam/releases/download/v4.0.0/OBS-4K-Cam-macOS.dmg
- **تطبيق Android (`.apk` للتثبيت المباشر):** https://github.com/alhamodi/obs-4k-cam/releases/download/v4.0.0/OBS-4K-Cam-Android.apk
- **حزمة Android لمتجر Play (`.aab`):** https://github.com/alhamodi/obs-4k-cam/releases/download/v4.0.0/OBS-4K-Cam-Android.aab
- **بصمات التحقق (`SHA256SUMS.txt`):** https://github.com/alhamodi/obs-4k-cam/releases/download/v4.0.0/SHA256SUMS.txt

---

## هيكل المستودع

- `macos/` — تطبيق الاستوديو الرئيسي على macOS (`SwiftUI`, `OBS WebSocket v5`, `Keychain`, `build_mac.sh`)
- `web/server/` — خادم الإشارات السحابي والمحلي (`signaling_server.py`, `test_signaling.py`)
- `web/pwa/` — تطبيق المتصفح الفوري للجوال والمستقبِل (`pair/`, `receiver.html`, `sw.js`, `manifest.json`)
- `deploy/` — ملفات النشر السحابي (`Dockerfile`, `railway.json`, `fly.toml`, `render.yaml`, `coturn/`)
- `obscam/` — تطبيق Android الأصلي (`Kotlin + RootEncoder`) للبث بـ SRT حتى 4K
- `ios/` — تطبيق iOS الأصلي (`SwiftUI + HaishinKit`) للبث بـ SRT حتى 4K
- `.github/workflows/` — خطوط البناء والتوزيع والاختبار التلقائي (`build-all.yml`, `testflight-ios.yml`)

---

## الوثائق والتقارير الهندسية

- [V4.0_RELEASE_READINESS.md](V4.0_RELEASE_READINESS.md) — تقييم الجاهزية النهائي والحكم الهندسي
- [V4.0_ENGINEERING_AND_TEST_REPORT.md](V4.0_ENGINEERING_AND_TEST_REPORT.md) — التقرير الهندسي ونتائج الاختبارات الشاملة
- [V4.0_OBS_WEBSOCKET_DIAGNOSTICS.md](V4.0_OBS_WEBSOCKET_DIAGNOSTICS.md) — تشخيص وإصلاح اتصال OBS Studio 32.2.2 WebSocket
- [V4.0_RAILWAY_DEPLOYMENT_REPORT.md](V4.0_RAILWAY_DEPLOYMENT_REPORT.md) — تفاصيل نشر Railway وتفعيل TURN
- [V4.0_WEBRTC_TEST_REPORT.md](V4.0_WEBRTC_TEST_REPORT.md) — نتائج اختبارات WebRTC عبر المتصفح والسحابة
- [V4.0_SECURITY_AUDIT.md](V4.0_SECURITY_AUDIT.md) — تدقيق الأمان وإغلاق الثغرات
- [V4.0_KNOWN_ISSUES.md](V4.0_KNOWN_ISSUES.md) — القيود الحالية والمشكلات المعروفة بشفافية
- [CLOUD_DEPLOYMENT_GUIDE.md](CLOUD_DEPLOYMENT_GUIDE.md) — دليل الاستضافة السحابية
- [INSTALLATION_GUIDE.md](INSTALLATION_GUIDE.md) — دليل التثبيت السريع للمستخدمين

---

## القيود الحالية بشفافية

- **الشبكات الخارجية (`4G ↔ Wi-Fi`):** يتطلب تفعيل خادم **TURN** (`TURN_URLS` و`TURN_SHARED_SECRET`) في متغيرات Railway لضمان عبور جدران الحماية الصارمة.
- **تطبيق iOS عبر TestFlight:** غير موقّع لغياب شهادات Apple Distribution في CI؛ يُنصح باستخدام مسار **Zero-Install PWA** عبر Safari على الآيفون.
- **اختبار الهواتف الفعلية:** تم التحقق حياً من اتصال WebRTC بالفيديو والصوت عبر Railway بين متصفحي Chrome، ومن تكامل `OBS Studio 32.2.2` الحقيقي على macOS؛ بينما تبقى تجربة الهواتف الحقيقية أمام OBS بانتظار الاستخدام الميداني.

---

## الترخيص
مبني على نواة `RootEncoder` (Apache-2.0 — راجع [LICENSE.txt](LICENSE.txt)) وعلى `HaishinKit.swift` (BSD-3-Clause) لتطبيق iOS.
