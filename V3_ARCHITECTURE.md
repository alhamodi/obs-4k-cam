# معمارية نظام الإنتاج متعدد الكاميرات — OBS 4K Cam v3.0 (`V3_ARCHITECTURE.md`)

**الحالة:** خطة معمارية معتمدة للإصدار `v3.0.0` (فرع التطوير `v3.0-studio`)  
**نقطة الرجوع الآمنة (Rollback):** الفرع [`stable/v2.0.0`] والوسم `v2.0.0` على الـ Commit `743e6b7` — للرجوع الفوري دون أي فقدان:
```bash
git checkout stable/v2.0.0   # أو: git checkout v2.0.0
```

---

## 1. تدقيق خط الأساس (`v2.0.0`) والبيئة العتادية

### الوضع المنطلق منه (`v2.0.0`)
- **Android (`obscam/`):** `SrtCamera2` (`RootEncoder 2.8.2`) + `AndroidKeyStore` + فحص العتاد الحقيقي (`CapabilityInspector`) + نبض `UDP 9001`.
- **iOS (`ios/`):** `HaishinKit 2.3.3` / `SRTHaishinKit` + `KeychainHelper` + نبض `UDP 9001` وعرض شارة `ON AIR`/`PREVIEW`.
- **macOS (`macos/`):** تطبيق SwiftUI/AppKit (`OBS 4K Cam.app`) يعرض قائمة أجهزة، لقطة واحدة عبر `GetSourceScreenshot`، ومنافذ منفصلة بدون Video Wall أو Production Switcher أو تحكم ثنائي الاتجاه بالهاتف أو خلاط صوت.

### واقع عتاد محطة التشغيل (macOS Host Reality)
- **المعالج والذاكرة:** `Apple M1` (8 أنوية) / `8 GB RAM` / macOS `27.0.1` (`arm64`).
- **مسار فك التشفير العتادي:** `ffmpeg` مع `videotoolbox` hwaccel و`libsrt 1.5.4` مدمجان محلياً، بالإضافة إلى أطر النظام `Charts` و`AVFoundation` و`VideoToolbox` و`CoreMedia` و`Network` و`MetalKit`.
- **قاعدة الموثوقية الهندسية:** نظراً لأن الذاكرة `8 GB RAM`، لا يُفترض تشغيل 8 بثوث `4K` متزامنة بلا قياس فعلي؛ بل تُختبر سعة 2 و4 و6 و8 كاميرات عملياً وتوثّق الحدود في `MULTICAMERA_TEST_REPORT.md`.

---

## 2. المعمارية الشاملة لـ Studio v3.0

```mermaid
flowchart TB
    subgraph Phones["هواتف التصوير — Camera Operator Mode (4 إلى 8 كاميرات)"]
        C1["CAM 1 (Android/iOS)\nSRT Port 9000"]
        C2["CAM 2 (Android/iOS)\nSRT Port 9002"]
        CN["CAM 3..8 (Android/iOS)\nSRT Ports 9004..9014"]
    end

    subgraph MacStudio["OBS 4K Cam v3.0 — Production Control Center (macOS)"]
        UDP["UDP 9001 Hub\nDiscover + Heartbeat + Remote Command Queue"]
        REG["Camera Registry (4–8 Slots)\nPort/Device Conflict Guard + Telemetry History"]
        WALL["Real Video Wall Engine\n2x2 / 3x3 / Solo"]
        SRTDEC["SrtVideoPreviewEngine\nffmpeg -hwaccel videotoolbox MJPEG Pipe"]
        SW["Production Switcher\nCut / Transition / Keyboard 1..8"]
        MIX["Audio Control Panel\nGain dB / Mute / Dropout / Sync Offset ms"]
        OBSC["OBS WebSocket v5 Client\nws://127.0.0.1:4455"]
    end

    OBS["OBS Studio (Authoritative Final Output)\nProgram Scene / Preview Scene / Media Sources / Audio Mixer"]

    C1 & C2 & CN <-->|"UDP 9001: Heartbeat v3 ↔ Tally + Operator Cmds"| UDP
    UDP --> REG
    REG --> WALL & SW & MIX
    C1 & C2 & CN -->|"SRT MPEG-TS (OBS Mode)"| OBS
    C1 & C2 & CN -.->|"SRT MPEG-TS (DirectSRT Preview Mode)"| SRTDEC
    SRTDEC --> WALL
    OBSC <-->|"JSON-RPC v5: Scenes, Cut, Transition, Volume, Sync, Screenshots"| OBS
    OBSC --> WALL & SW & MIX
```

---

## 3. تدفق البروتوكول ثنائي الاتجاه (UDP 9001 v3 + OBS Switcher)

```mermaid
sequenceDiagram
    participant Cam as الهاتف (Camera Operator)
    participant Hub as macOS Control Center (UDP 9001)
    participant Q as RemoteCommandQueue
    participant OBS as OBS Studio (WS 4455)

    loop كل 2 ثانية (متوافق مع v2 وv3)
        Cam->>Hub: OBS4K_HEARTBEAT|id|name|platform|state|port|res|fps|mbps|quality|rtt|bat|tempC|audioDb|muted|codec
        Hub->>OBS: Fetch OBSStudioState (ProgramScene, PreviewScene, EnabledItems, AudioInputs)
        Hub->>Q: استعلام عن أي أمر معلّق للجهاز (مثل RENAME / SET_VIDEO / START_STREAM)
        Hub-->>Cam: OBS4K_TALLY|<PROGRAM|PREVIEW|NONE>|<obsStream>|<obsRec>[|<cmdId>|<payload>]
        Note over Cam: يُنفذ الأمر مرة واحدة (deduped by cmdId) ويُحدث شارة ON AIR / PREVIEW
    end
```

---

## 4. التفاصيل المعمارية لكل وحدة

### أ) سجل الكاميرات وتعارض المنافذ (`CameraRegistry.swift` + `CoreLogic.swift`)
- يدعم `CameraSlot` من **4 إلى 8 فتحات كاميرات ثابتة** (`CAM 1`..`CAM 8` بمنافذ افتراضية `9000, 9002, 9004, 9006, 9008, 9010, 9012, 9014`).
- لكل فتحة: رقم تعريف ثابت (`slotNumber` و`id`)، اسم مخصص (`customName`)، منفذ SRT مستقل (`srtPort`)، إعدادات تأخير، الجهاز المربوط (`assignedDeviceId`)، حالة Tally مستقلة، قناة صوت مستقلة (`AudioChannelState`)، وسجل telemetry لحظي (آخر 60 نقطة للرسوم البيانية `Charts`).
- يفحص `CameraRegistryValidator.detectConflicts(slots:)` ثلاثة تعارضات آنياً:
  1. تكرار نفس منفذ SRT بين فتحتين.
  2. منفذ SRT خارج النطاق الصالح (`1024..65535`).
  3. ربط نفس معرّف الجهاز الفيزيائي بفتحتين مختلفتين.

### ب) محرك Video Wall الحقيقي (`SrtVideoPreviewEngine.swift` + `OBS GetSourceScreenshot`)
**قاعدة صارمة:** لا تُستخدم أي صور وهمية أو قوالب ثابتة لمحاكاة الفيديو. هناك مساران حقيقيان للفيديو:
1. **`ObsLiveFrame` (الوضع الافتراضي مع OBS):** عندما يكون OBS هو المستمع الرسمي على منفذ SRT (مثلاً `9000`), يجلب المركز إطارات PNG الحقيقية من مصدر OBS النشط عبر `GetSourceScreenshot` لتفادي تعارض ربط منفذ UDP نفسه مرتين.
2. **`DirectSRT` (استقبال SRT مباشر مع فك تشفير عتادي):** تشغيل `ffmpeg -hwaccel videotoolbox -fflags nobuffer -flags low_delay -i srt://0.0.0.0:<port>?mode=listener... -vf scale=640:-2 -f image2pipe -vcodec mjpeg` داخل `SrtStreamPreviewReceiver` وتفكيك إطارات JPEG (`0xFFD8..0xFFD9`) مباشرة إلى `NSImage` مع حساب FPS الفعلي. عند إغلاق الفتحة أو التطبيق يوقف `SrtVideoPreviewManager.stopAll()` كل العمليات الفرعية فوراً دون أي عمليات يتيمة (`Zombie Processes`).

### ج) المخرج وOBS WebSocket v5 (`ObsWebSocketClient.swift` + `ProductionSwitcherView`)
- **OBS Studio هو المرجع الوحيد المعتمد لحالتَي `Program` و`Preview`** — لا يُنفذ أي تبديل وهمي محلياً في الواجهة إذا فشل طلب OBS.
- الميزات المضافة:
  - `createScene` + `upsertSrtSource(sceneName:inputName:srtPort:latencyMs:)` لإنشاء مشاهد `CAM 1`..`CAM N` ومصادرها تلقائياً داخل OBS.
  - `setStudioModeEnabled` لتفعيل أو إيقاف وضع الاستوديو.
  - `setPreviewScene` / `setProgramScene` لاختيار الكاميرا التالية (مربوط باختصارات لوحة المفاتيح `1`..`8`).
  - `triggerCut` (`⌘↩`) لتبديل فوري عبر `SetCurrentProgramScene`.
  - `triggerTransition` (`⌘T`) لتنفيذ الانتقال المضبوط (`SetCurrentSceneTransition` + `SetCurrentSceneTransitionDuration` + `TriggerStudioModeTransition`).
  - عرض رسائل أخطاء OBS الحقيقية في الشريط العلوي وسجل الأحداث.

### د) نظام الصوت (`AudioControlPanel`)
- يستعلم دورياً عن `GetInputVolume` و`GetInputMute` و`GetInputAudioSyncOffset` لكل مصدر كاميرا داخل OBS.
- يتيح: خفض/رفع Gain بالـ dB (`-60..0 dB`), كتم الصوت (`SetInputMute`) أو كتم هاتف Camera Operator عن بُعد (`SET_MUTE`), ضبط مزامنة الصوت مع الفيديو بالميلي ثانية (`SetInputAudioSyncOffset`), ومراقبة مستوى `audioDb` الوارد من الهاتف مع **تنبيه انقطاع الصوت التلقائي** إذا بقي الصوت أقل من `-55 dB` لمدة تتجاوز 6 ثوانٍ أثناء حالة `LIVE` غير المكتومة.

### هـ) وضع Camera Operator على Android وiOS
- متوافق رجعياً مع `v2.0.0` (الحقول 12–15 اختيارية، وأمر التحكم الاختياري `|cmdId|payload` لا يكسر عملاء `v2.0.0`).
- يدعم عن بُعد: `RENAME:` تغيير اسم الكاميرا، `SET_VIDEO:` تعديل الدقة/FPS/معدل البت/الكودك بعد التحقق من قدرات الجهاز الفعلية (`CapabilityInspector` / `AVCaptureDevice`)، `SET_PORT:` تغيير المنفذ، `SET_MUTE:`، `START_STREAM`، `STOP_STREAM`، `RECONNECT`.
- يعرض إطار Tally محيطاً فورياً (أحمر `ON AIR` / أخضر `PREVIEW`) وتنبيهات الحرارة والبطارية والشبكة.

---

## 5. إدارة الموارد والإغلاق الآمن
- إنهاء كل `Timer` و`DispatchSourceRead` (مقبس UDP `9001`) وكل عمليات `ffmpeg` الفرعية (`terminate()`) عند إغلاق التطبيق عبر `NSApplication.willTerminateNotification` و`deinit`.
- تحديد سجل الإحصائيات لكل كاميرا بحد أقصى 60 نقطة (`TelemetryPoint`) وسجل الأحداث بـ 200 سطر لمنع نمو الذاكرة في الجلسات الطويلة.
