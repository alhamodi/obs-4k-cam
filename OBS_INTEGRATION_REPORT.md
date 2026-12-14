# تقرير التكامل الأصلي مع OBS Studio — OBS 4K Cam v3.1.0 (`OBS_INTEGRATION_REPORT.md`)

**التاريخ:** 2026-12-14  
**الفرع:** `v3.1-studio` (خط الأساس المحفوظ: `stable/v2.0.0` عند `743e6b7`)  
**نطاق التنفيذ:** مسار **Native OBS SRT Sources + Zero-Copy Dual-Output Relay** في [`ObsWebSocketClient.swift`](macos/Sources/ObsWebSocketClient.swift) و[`SrtVideoPreviewEngine.swift`](macos/Sources/SrtVideoPreviewEngine.swift) و[`CoreLogic.swift`](macos/Sources/CoreLogic.swift).

---

## 1. ملخص الإصلاح الجذري للتكامل

تم إنهاء تعارض المنافذ الذي كان يمنع OBS Studio من استقبال الفيديو أثناء تشغيل المعاينة، وتزويد الماك بمساري تكامل واضحين:

1. **مسار `Studio Relay` (الافتراضي لتفادي تعارض المنافذ):**
   - يستقبل [`SrtStreamPreviewReceiver`](macos/Sources/SrtVideoPreviewEngine.swift) اتصال الهاتف على `srt://0.0.0.0:<port>?mode=listener` (مثلاً `9000`، `9002`، `9004`، `9006`).
   - يُخرج في العملية نفسها مسارين متوازيين:
     1. فك تشفير عتادي (`-hwaccel videotoolbox`) إلى `MJPEG 640px` لعرض الفيديو الحقيقي في **Main Camera Wall** وكتابة `BGRA` إلى جسر الذاكرة المشتركة (`DirectSRTFrameBridge`).
     2. تمرير خام بدون إعادة ترميز (`-map 0:v:0 -map 0:a? -c copy -f mpegts`) إلى `udp://127.0.0.1:<port+1000>?pkt_size=1316` (مثلاً `10000`, `10002`, `10004`, `10006`) ليستقبله مصدر `ffmpeg_source` في OBS.
   - **الميزة الحاسمة:** لأن المخرج الثاني `UDP` محلي غير حاجز، يعمل الاستوديو وOBS معاً بسلاسة ولا ينهار أحدهما عند إعادة تشغيل OBS أو المصدر.

2. **مسار `Direct OBS Listener`:**
   - يربط OBS مباشرة على `srt://0.0.0.0:<port>?mode=listener&latency=<us>` دون فتح مستقبل FFmpeg محلي على المنفذ نفسه، ويجلب الماك إطارات المعاينة من OBS نفسه عبر `GetSourceScreenshot` مع فحص `GetMediaInputStatus`.

---

## 2. التحقق البرمجي وبروتوكول OBS WebSocket v5 (بدون تكرار مصادر)

تمت إضافة الدوال المتكاملة في [`ObsWebSocketClient.swift`](macos/Sources/ObsWebSocketClient.swift):
- **`addOrUpdateCamera`:** يتحقق من المشهد (`CreateScene` إن لزم)، ثم يفحص `GetInputSettings` لمنع إنشاء مصادر مكررة؛ يحدّث المصدر القائم، ويتأكد من وجود `SceneItem` وتمكينه (`GetSceneItemList` / `CreateSceneItem` / `SetSceneItemEnabled`)، ويعيد تشغيل الإدخال (`TriggerMediaInputAction` → `OBS_WEBSOCKET_MEDIA_INPUT_ACTION_RESTART`)، ثم يُرجع كائن التحقق `ObsMediaVerification`.
- **`verifyCameraSource`:** يتحقق من `inputExists` و`attachedToScene` و`sceneItemEnabled` و`mediaState` (`OBS_MEDIA_STATE_PLAYING`) ومن استلام صورة PNG غير فارغة عبر `GetSourceScreenshot`.
- **`restartCameraSource`** و**`removeCamera`** (`RemoveInput`).

> **تنبيه معماري صريح:** مسار `ffmpeg_source` يضيف كاميرات الهواتف تحت **Media Source** في OBS Studio وليس تحت `Video Capture Device` (الخاص بـ CoreMediaIO في [`VIRTUAL_CAMERA_REPORT.md`](VIRTUAL_CAMERA_REPORT.md)).

---

## 3. مصفوفة نتائج التحقق (`PASS / FAIL / BLOCKED / NOT TESTED`)

| البند المختبر | النتيجة | نوع التحقق | الدليل المرصود |
|---|---|---|---|
| **تزامن الاستقبال المزدوج (Preview + OBS UDP Relay)** | **PASS** | تكامل حي عبر `test_v31_relay_integration.py` | وصل `111` إطار JPEG (`640px`) للاستوديو، وسُجّل تسلسل `192` في الذاكرة المشتركة، والتقط محاكي OBS مخرج التمرير على `20310` بمقطع `hevc (1280x720) + aac` سليم، مع `0` عمليات `ffmpeg` يتيمة بعد `stop()`. |
| **منع تكرار المصادر والتحقق من الحالة (`OBS v5`)** | **PASS (بروتوكول RFC-6455)** | خادم RFC-6455 + `ObsWebSocketClient` | استدعاء `addOrUpdateCamera` مرتين متتاليتين للمصدر نفسه أنتج عنصر مشهد واحداً (`NO_DUPLICATES`) وتحقق من `OBS_MEDIA_STATE_PLAYING` + `PNG`، ونجح `restartCameraSource` (2 restarts) و`removeCamera`. |
| **التوافق الحسابي للقنوات (`9000..9014` ← `10000..10014`)** | **PASS** | `MacCompanionTests` (`57/57`) | فحص `relayPort` و`CameraRegistryValidator` لكل القنوات. |
| **ظهور الفيديو الحي داخل واجهة OBS `32.2.2` GUI من هاتف فعلي** | **NOT TESTED / BLOCKED** | بيئة العتاد المحلي | `OBS.app 32.2.2` مغلق أثناء الاختبار الآلي (`OBS_NOT_RUNNING`) ولا توجد هواتف USB موصولة (`ANDROID_LAB_EXIT=2`)؛ بانتظار التجربة الميدانية. |
