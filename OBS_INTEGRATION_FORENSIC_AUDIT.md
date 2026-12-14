# الفحص الجنائي لتكامل OBS Studio وسلسلة نقل الفيديو — OBS 4K Cam (`OBS_INTEGRATION_FORENSIC_AUDIT.md`)

**الفرع:** `v3.1-studio` (انطلاقاً من `v3.0-studio` عند `f999a33`، مع حفظ `stable/v2.0.0` عند `743e6b7`)  
**التاريخ:** 2026-12-14  
**نطاق التدقيق الفعلي:** فحص شيفرة `CameraRegistry.swift`, `SrtVideoPreviewEngine.swift`, `ObsWebSocketClient.swift`, `ObsDiscovery.swift`, `StudioViews.swift`, `CoreLogic.swift`, `Info.plist`, `build_mac.sh`, ومكونات Android/iOS وبيئة macOS المحلية (`OBS 32.2.2` + `CoreMediaIO`).

---

## 1. الخلاصة التنفيذية: لماذا لا تظهر الكاميرات داخل `OBS → Video Capture Device` ولماذا يفشل الربط في بعض الحالات؟

كشف التدقيق الجنائي لسلسلة **`iPhone / Android → SRT → macOS → OBS Studio`** عن **5 أسباب جذرية حقيقية** في الإصدار `v3.0.0`، وليس سبباً واحداً من OBS فقط:

### السبب الجذري 1 (الأهم — سبب اختفاء الكاميرا من `Video Capture Device`):
- في `v3.0.0`، يضيف `ObsWebSocketClient.upsertSrtSource` مصدراً من نوع `ffmpeg_source` فقط (أي **Media Source** داخل OBS) ولا ينشئ ولا يسجل أي **كاميرا افتراضية على مستوى نظام macOS (`CoreMediaIO` Camera Extension)**.
- قائمة `OBS → Sources → Video Capture Device → Device` تعرض **فقط** الكاميرات المادية أو إضافات الكاميرا الافتراضية المسجلة في `CoreMediaIO` / System Extensions (كما تفعله تطبيقات مثل Reincubate Camo وOBS Virtual Camera الظاهرة في `systemextensionsctl list`).
- **لا يجوز اعتبار `Media Source` كاميرا `Video Capture Device`؛** كما أن تشغيل Camera Extension على macOS الحديث (`27.0.1`) يتطلب حزمة `CMIOExtensionProvider` موقّعة بشهادة مطوّر Apple Developer ومفعّلة عبر `OSSystemExtensionManager` وموافقة المستخدم في System Settings (حالياً `security find-identity` على هذا الجهاز يُرجع **`0 valid identities found`**).

### السبب الجذري 2 (تعارض المنفذ المباشر — SRT Port Collision):
- في `v3.0.0`، عندما يختار المستخدم `DirectSRT` في لوحة الماك لمعاينة كاميرا على المنفذ `9000` (أو `9002`, `9004`, `9006`)، يفتح `SrtStreamPreviewReceiver` مستمع `ffmpeg` على **`srt://0.0.0.0:9000?mode=listener`**.
- في اللحظة نفسها، يحاول `OBS ffmpeg_source` فتح مستمع على **`srt://0.0.0.0:9000?mode=listener`**.
- نظام macOS لا يسمح لمستمعيْن مختلفين (`ffmpeg` + `OBS`) بربط منفذ SRT الواحد نفسه؛ فيتوقف أحدهما أو لا يستقبل OBS أي إطارات بينما قد تظهر المعاينة أو تفشل!

### السبب الجذري 3 (إضافة المصدر في OBS دون التحقق من استقبال الفيديو الفعلي):
- دالة `upsertSrtSource` في `v3.0.0` تفحص `GetInputSettings` وتُنشئ `ffmpeg_source` ثم تفترض فوراً النجاح دون:
  1. التحقق من وجود الـ `SceneItem` وتمكينه فعلياً داخل المشهد (`GetSceneItemList` + `CreateSceneItem` + `SetSceneItemEnabled`).
  2. إعادة تشغيل المصدر (`TriggerMediaInputAction` → `OBS_WEBSOCKET_MEDIA_INPUT_ACTION_RESTART`) عند تحديث رابط SRT.
  3. استعلام `GetMediaInputStatus` (`OBS_MEDIA_STATE_PLAYING`) أو فحص وصول إطارات حقيقية قبل إعلان جاهزية المصدر.
  4. توفير مسار `RemoveInput` لإزالة المصادر التالفة أو إدارة عدم تكرارها بعد تغيّر المنفذ أو إعادة الاتصال.

### السبب الجذري 4 (حالة اتصال غير دقيقة — Confusing Heartbeat with Live Video):
- في `v3.0.0`، مجرد استلام حزمة `OBS4K_HEARTBEAT` على `UDP 9001` يُظهر الكاميرا في الواجهة وكأنها `"Online / LIVE"` في شارة الحالة حتى لو كانت إعدادات SRT خاطئة أو لم تصل ولا صورة واحد إلى المفكّك أو OBS.

### السبب الجذري 5 (تدفق الفيديو دون صوت افتراضياً):
- ملفات التعريف الافتراضية على Android وiOS تبدأ بـ `audioEnabled = false`؛ لذا يجب أن يستخدم أي Relay محلي داخل `ffmpeg` تعيين الصوت الاختياري **`-map 0:a?`** حتى لا يفشل المسار عند غياب مسار صوتي.

---

## 2. التدقيق نقطةً بنقطة على السلسلة الـ 12 (`iPhone/Android → SRT → macOS → OBS`)

| نقطة الفحص (1–12) | المكون المسؤول | الوضع الفعلي المرصود في الكود/البيئة | التصنيف |
|---|---|---|---|
| **1. هل الهاتف يرسل SRT فعلياً؟** | `MainActivity.kt` (`RootEncoder 2.8.2`) & `StreamManager.swift` (`HaishinKit 2.3.3`) | Android يرسل `srt://IP:port?streamid=obscam` وlatency بالـ `ms`؛ iOS يبني `srt://IP:port?mode=caller&latency=ms`. كلاهما يتطلب ضغط `GO LIVE` فعلياً على هاتف متصل. | **Verified in Code / NOT TESTED on physical phone** |
| **2. هل macOS يستقبل UDP؟** | `UdpDiscoveryResponder.swift` (`UDP 9001`) | تم التحقق حياً: `UDP 9001` يربط `0.0.0.0` ويرد على `OBS4K_DISCOVER` و`OBS4K_HEARTBEAT`، ولا توجد عملية تشغل منافذ `9000–9015` حالياً (`PORTS_FREE`). | **PASS (UDP 9001)** |
| **3. هل SRT handshake ينجح؟** | `SrtClient.kt` / `SRTConnection` ↔ `ffmpeg libsrt 1.5.4` / `OBS` | ناجح بالكامل في اختبارات Loopback (`HEVC+AAC`, `latency=50000` µs في `ffmpeg`/OBS مقابل `50` ms في الجوال). | **PASS (Loopback)** |
| **4. هل يستمع التطبيق للمنافذ الصحيحة؟** | `CameraRegistry.swift` + `SrtVideoPreviewEngine.swift` | فتح `9000, 9002, 9004, 9006, 9008..9014` يعتمد على اختيار `DirectSRT`، بينما وضع `OBS Live Frame` لا يربط المنفذ أصلاً (يجلب لقطة من OBS). | **PASS (With Collision Risk)** |
| **5. هل توجد تعارضات في المنافذ؟** | `CameraRegistryValidator` مقابل `OBS ffmpeg_source` | **نعم — خلل في v3.0:** يكتشف تعارضات بين القنوات نفسها، لكنه **لا يمنع ولا يحل تعارض `DirectSRT` مع `OBS ffmpeg_source` على المنفذ نفسه (`9000/9002/9004/9006`)**. | **FAIL (Caught & Targeted for v3.1 Relay Fix)** |
| **6. هل وضع Caller/Listener مضبوط؟** | Android (`Caller` دائماً) / iOS (`Caller` أو `Listener`) / OBS (`listener`) | عندما يكون الهاتف `Caller` وOBS `mode=listener` التوافق سليم 100%؛ أما إذا ضبط مستخدم iOS الوضع على `Listener` بينما OBS أيضاً `Listener` فسينقطع الربط. | **PASS (Caller→Listener) / Needs UI Guard** |
| **7. هل عنوان IP صحيح؟** | `MacNetworkHelper.bestMatchingIP(forSenderIP:)` | يختار أول واجهة بنفس Subnet (`en0` أو `bridge100`)؛ عند تبديل Wi-Fi من Hotspot يحتاج تحديث الواجهة (`refreshInterfaces` كل 3s). | **PASS** |
| **8. هل إعدادات SRT متطابقة في الطرفين؟** | Android `setLatency(ms)` & iOS `latency=ms` ↔ OBS `latency=ms*1000` | متطابقة حسابياً؛ ملاحظة: تشفير Passphrase يجب أن يتطابق أو يُترك فارغاً في الطرفين (تطبيق الماك حالياً يولّد رابط Listener دون Passphrase مدمج، وهو عيب إذا فعّل المستخدم كلمة سر SRT). | **PASS (Unencrypted) / GAP (Passphrase UI)** |
| **9. هل FFmpeg يستقبل التدفق؟** | `SrtVideoPreviewEngine.swift` (`ffmpeg` `/opt/homebrew/bin/ffmpeg`) | ناجح فعلياً: استقبل `45` إطاراً على `19210` + نجحت اختبارات `2/4/6/8` كاميرات بـ `0` أخطاء وبقاء `0` عمليات يتيمة. | **PASS** |
| **10. هل يتم فك ترميز الفيديو؟** | `ffmpeg -hwaccel videotoolbox` + `JpegFrameScanner` | ناجح فعلياً عند `1080p30` و`4K30` (`23–24 fps` حتى 6 كاميرات `4K`). | **PASS** |
| **11. هل تصل الإطارات إلى المعاينة؟** | `SrtVideoPreviewManager.liveFrames[slotId]` | تصل إطارات `640px` حقيقية بمعدل `~17.5 fps` في `DirectSRT`؛ أما في `OBS Live Frame` فتعتمد على تشغيل OBS وظهور المصدر. | **PASS (DirectSRT)** |
| **12. هل يستطيع OBS الوصول إلى مصدر الفيديو؟** | `OBS 32.2.2` (`config.json`: `server_enabled: True, port: 4455, auth_required: True`) | يستطيع الوصول عبر `ffmpeg_source` **بشرط عدم حجز `DirectSRT` لنفس المنفذ** وبشرط تشغيل OBS. ولا يستطيع الوصول عبر `Video Capture Device` لأن Mac ينقصه امتداد `CoreMediaIO` موقّع. | **PARTIAL / CRITICAL FIX REQUIRED** |

---

## 3. فحص القنوات والمنافذ (`9000`, `9002`, `9004`, `9006` + `9008..9014`)
- الحالة الحالية على النظام المحلي (`lsof -nP -iUDP:9000-9015 -iTCP:4455`): **`PORTS_FREE`** (كل المنافذ شاغرة عند الإقلاع).
- **الحل الهندسي المعتمد في `v3.1`:**
  1. **وضع `Studio Relay` (مسار متكامل دون تعارض منافذ):** يستقبل تطبيق الماك البث من الهاتف على منفذ `9000` (`9002`, `9004`, `9006`...) عبر `ffmpeg -hwaccel videotoolbox` ويعرضه حياً في **Main Camera Wall**، وفي الوقت نفسه يمرّر نسخة خام (`-c copy -f mpegts`) دون إعادة ترميز إلى منفذ التمرير المحلي `udp://127.0.0.1:10000?pkt_size=1316` (أو `port + 1000`: `10000, 10002, 10004, 10006`) ليستقبله OBS `ffmpeg_source` بسلاسة دون حجز متنازع ودون تأخير!
  2. **وضع `Direct OBS` (ربط مباشر بأقل تأخير):** لا يحجز الماك منفذ SRT إطلاقاً، ويرسل الهاتف مباشرة إلى `OBS` على `srt://0.0.0.0:9000?mode=listener` وتأتي معاينة الجدار من OBS `GetSourceScreenshot` مع فحص `GetMediaInputStatus`.
  3. **مسار الكاميرا الافتراضية (`CoreMediaIO` Extension):** إنشاء وحدة مستقلة [`macos/VirtualCameraExtension/`](macos/VirtualCameraExtension/) بالبنية الحديثة البديلة لـ DAL لتعريف `DirectSRT Camera 1..4` عبر ذاكرة مشتركة `POSIX shm`، مع توثيق صريح أن التفعيل في macOS محجوب حالياً بتوفر شهادة مطوّر Apple Developer (`0` شهادات حالياً).
