# تقرير توافق الأجهزة واختبارات العتاد — OBS 4K Cam v2.0.0

**التاريخ:** 2026-12-13  
**المستودع المستهدف:** `alhamodi65/obs-4k-cam`  
**الحالة الميدانية للأجهزة:** لا توجد هواتف Android أو iPhone موصولة عبر USB على جهاز التطوير المحلي (`adb devices` فارغ، ولا يوجد أي هاتف في `SPUSBHostDataType`). لذلك **لا توجد نتائج مُختلقة لأجهزة فعلية**؛ كل ما يحتاج إلى عتاد هاتف حقيقي مُصنّف صراحةً كـ **BLOCKED** أو **NOT TESTED** مع توضيح ما تم التحقق منه برمجياً وبروتوكولياً.

---

## 1. مختبر أجهزة Android (`obscam/` — Pixel 8 Pro المستهدف)

أُضيف سكريبت الفحص الميداني الحقيقي [`scripts/android_device_lab.sh`](scripts/android_device_lab.sh)، وعند تشغيله محلياً أرجع بدقة:
`STATUS: BLOCKED — No physical Android device connected via USB/adb. (ExitCode=2)`.

| البند المختبر | النتيجة | التغطية الفعلية في الكود وCI | الملاحظات والتفسير |
|---|---|---|---|
| **تثبيت وبناء APK / AAB** | **BLOCKED** | Gradle + Android SDK 35 في `.github/workflows/build-all.yml` | لا يتوفر Android SDK محلياً (لتوفير مساحة القرص) والمستودع لم يُرفع إلى GitHub بعد. |
| **اكتشاف الكاميرات (Back / Front)** | **NOT TESTED** | `CapabilityInspector.kt` عبر `CameraManager.getCameraCharacteristics` | الكود مهيأ لفحص الكاميرات الفعلية قبل بدء المعاينة وعرض تنبيه إذا تعذّر إيجاد كاميرا، لكن لم يُشغّل على Pixel 8 Pro فعلي بعد. |
| **دقة 4K (`3840x2160`)** | **NOT TESTED** | `CapabilityInspector` + `MediaCodecInfo` probe + BT.709 | تُقَيَّد شريحة 4K برمجياً بما يُرجعه `SCALER_STREAM_CONFIGURATION_MAP` ومشفّر العتاد، بانتظار القياس على الجهاز الفعلي. |
| **معدل الإطارات (`24 / 30 / 60 fps`)** | **NOT TESTED** | ربط ديناميكي لنطاق FPS لكل دقة عبر `fpsRanges` | الشرائح تغلق تلقائياً إذا لم تدعمها الدقة المختارة، بانتظار التحقق الميداني لثبات 4K60 / 1080p60 على Pixel 8 Pro. |
| **التركيز والتعريض (`Focus / Exposure / AE Lock`)** | **NOT TESTED** | `tapToFocus`, `setExposure`, `enableExposureLock` في `MainActivity.kt` | مربوط بواجهات `RootEncoder Camera2Base` مع فحوصات الحدود، غير مختبر باللمس على هاتف فعلي. |
| **التكبير (`Zoom`) وتوازن الأبيض (`WB`)** | **NOT TESTED** | `setZoom`, `enableAutoWhiteBalance`, `enableWhiteBalanceLock` | تمت مزامنة شرائح WB مع حالة الإغلاق، بانتظار الاختبار الفعلي على مستشعر الهاتف. |
| **الميكروفون ومستوى الصوت (`AAC`)** | **NOT TESTED** | `AudioLevelTester.kt` (`AudioRecord` RMS dBFS) + `Mute` | يتطلب ميكروفون هاتف حقيقي وصوتاً فعلياً نحو OBS Studio. |
| **بث SRT + نبض UDP + إعادة الاتصال** | **PASS (بروتوكول واختبار وحدة) / NOT TESTED (هاتف→OBS)** | `StreamConfigValidatorTest` + `HeartbeatProtocolTest` + `SrtCamera2` | أُصلح `?streamid=obscam` وتصفير `Passphrase`، وأُضيف إرسال `OBS4K_HEARTBEAT` واستقبال `OBS4K_TALLY`، بانتظار التجربة الحية مع OBS على Wi-Fi 5GHz. |
| **الحرارة والبطارية تحت الضغط الطويل** | **NOT TESTED** | `DeviceHealthMonitor.kt` (`BatteryManager` temp/level) + `Dimmer` | يُقاس فعلياً عبر `./scripts/android_device_lab.sh` بعد ربط Pixel 8 Pro وبث 15-30 دقيقة. |

---

## 2. مختبر أجهزة iOS (`ios/` — iPhone المستهدف)

التدقيق المحلي يتحقق من التركيب النحوي لكل ملفات Swift عبر `/usr/bin/swiftc -parse -swift-version 5 ios/Sources/*.swift` (**PASS**)، لكن البناء الكامل وتشغيل Xcode يتطلبان `macos-15` Runner (في CI) أو macOS مزود بـ Xcode الكامل + جهاز iPhone موصول.

| البند المختبر | النتيجة | التغطية الفعلية في الكود وCI | الملاحظات والتفسير |
|---|---|---|---|
| **صلاحيات الكاميرا والميكروفون** | **NOT TESTED** | `AVCaptureDevice.requestAccess` + إشعار `Open Settings` | يعالج الرفض برسالة واضحة وزر فتح الإعدادات دون انهيار، غير مجرب على iPhone فعلي. |
| **جودة الفيديو (`4K / 1080p / 720p`) وإعدادات الكاميرا** | **NOT TESTED** | فحص `AVCaptureDevice.formats` + Focus/Exposure/Zoom/WB Lock | يقيّد الدقة والإطارات بما يعلنه مستشعر الآيفون الفعلي. |
| **SRT Caller / Listener (`HEVC + AAC`)** | **PASS (تحليل الكود والوحدة) / NOT TESTED (iPhone فعلي)** | `HaishinKit 2.3.3` + `SRTHaishinKit` + إصلاح وحدة `latency` (ms) | تم تصحيح `SRTO_LATENCY` من ميكروثانية إلى ميلي ثانية، وإصلاح التوصيل وإعادة الاتصال التلقائي `attemptAutoReconnect` ونبض `OBS4K_HEARTBEAT`، لكن لم يُبث من iPhone حقيقي بعد. |
| **الانتقال بين الخلفية والأمامية (`Background/Foreground`)** | **NOT TESTED** | إعادة ضبط `mixer` عند العودة وتطبيق حالة كتم الصوت | يحتاج اختباراً حياً على iOS أثناء إطفاء الشاشة أو تبديل التطبيق. |
| **إدارة الذاكرة واستقرار البث الطويل** | **NOT TESTED** | مراقبة `ProcessInfo.thermalState` و`UIDevice.batteryLevel` + `deinit` | لا يُقاس استهلاك RAM الفعلي لـ `VideoToolbox` على الآيفون إلا بجهاز حقيقي. |
| **التوقيع والتثبيت (`IPA Signing`)** | **BLOCKED (للتوزيع العام)** | ينتج CI ملف `OBS-4K-Cam-v2.0.0-iOS-UNSIGNED.ipa` فقط | **تنبيه صريح:** النسخة الناتجة في CI **غير موقّعة (`UNSIGNED`)** ولا تُثبّت مباشرة على أجهزة المستهلكين دون توقيع Xcode بمطوّر Apple أو AltStore/Sideloadly. |

---

## 3. مختبر التكامل واختبار الضغط على macOS (تم تنفيذه فعلياً على هذا الجهاز)

نُفذت الاختبارات الفعلية التالية محلياً على جهاز الماك (`arm64`, macOS, Swift `6.4.2`, `ffmpeg` مع `libsrt` و`hevc_videotoolbox` و`aac`) لمدة **30 ثانية متواصلة** لكل دقة باستخدام مصدر فيديو مضغوط لتفادي اختناق CPU عند توليد الإطارات:

| سيناريو الاختبار الفعلي | النتيجة | المقاييس المرصودة فعلياً (30 ثانية) | دقة وحدود الاختبار |
|---|---|---|---|
| **`1080p @ 30fps` (HEVC + AAC عبر SRT)** | **PASS (Loopback)** | `frame=895`, `fps=30`, `speed=1.01x`, ذروة الذاكرة المرسل/المستقبل `160 MB / 27 MB`, مدة الملف المستقبل `29.62s` (`hevc` + `aac`) | اختبار `127.0.0.1` بمحتوى `smptebars` الثابت؛ لا يختبر تداخل Wi-Fi 5GHz ولا مستشعر كاميرا الهاتف. |
| **`1080p @ 60fps` (HEVC + AAC عبر SRT)** | **PASS (Loopback)** | `frame=1790`, `fps=60`, `speed=1.01x`, ذروة الذاكرة `175 MB / 27 MB`, مدة الملف المستقبل `29.84s` (`hevc` + `aac`) | يعمل بزمن حقيقي تام على `hevc_videotoolbox` دون سقوط إطارات. |
| **`4K (3840x2160) @ 30fps` (HEVC + AAC عبر SRT)** | **PASS (Loopback)** | `frame=895`, `fps=30`, `speed=1.01x`, ذروة الذاكرة `473 MB / 49 MB`, مدة الملف المستقبل `29.72s` (`hevc` + `aac`) | ملاحظة: استقرار `4K` على نمط `smptebars` حقق ~427 kbps، بينما اختبارات الضوضاء الحركية `testsrc2` السابقة اختبرت حتى `16.66 Mbps` بـ `1.03x`. |
| **`4K (3840x2160) @ 60fps` (HEVC + AAC عبر SRT)** | **PASS (Loopback عتاد الماك) / NOT TESTED (عتاد الهاتف)** | `frame=1790`, `fps=60`, `speed=1.01x`, ذروة الذاكرة `655 MB / 49 MB`, مدة الملف المستقبل `29.82s` (`hevc` + `aac`)، دون أي تحذير حراري من `pmset -g therm` | يثبت قدرة مسار `hevc_videotoolbox + libsrt` على الماك بالزمن الحقيقي الكامل عند `60fps`؛ ثبات `4K60` لساعات على الهاتف ما زال مرهوناً بتجربة Pixel 8 Pro / iPhone الفعلية. |
| **انقطاع الشبكة وإعادة الاتصال (`Drop & Reconnect`)** | **PASS (Loopback)** | المرحلة 1 استقبلت `147,580 bytes` على منفذ `19105` ← انقطاع `1s` ← المرحلة 2 أعادت الاتصال واستقبلت `147,580 bytes` على منفذ `19106` | يعكس إعادة التفاوض بين منفذ ومنفذ؛ اختبار تبديل IP الفعلي بين الهاتف والماك في OBS GUI بانتظار الهاتف. |

---

## 4. خطوات تشغيل مختبر الأجهزة بمجرد توصيل الهاتف

1. وصّل **Pixel 8 Pro** بكابل USB مع تفعيل **USB Debugging**.
2. نفّذ:
   ```bash
   ./scripts/android_device_lab.sh <path/to/obscam-debug.apk>
   ```
3. للاختبار المتزامن مع تطبيق الماك وOBS Studio:
   - شغّل `OBS.app` (وفعّل WebSocket `4455`).
   - شغّل `macos/build/OBS 4K Cam.app`.
   - تأكد من ظهور الهاتف تلقائياً في لوحة **الأجهزة المتصلة فعلياً** ومؤشر **Tally** والمعاينة الحية داخل مركز التحكم.
