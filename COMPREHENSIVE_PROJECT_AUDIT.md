# الفحص الهندسي الشامل — OBS 4K Cam (Audit v1.0.0 → v2.0.0 Plan)

**تاريخ الفحص:** 2026-12-13  
**المسار:** `/Users/abdulrahmansalimalhamodi/.gemini/antigravity/scratch/obs-srt-cam`  
**المستودع المستهدف:** `alhamodi65/obs-4k-cam`  
**الإصدار المفحوص:** `1.0.0` (Build `1`, Commit `ee5ab7e`)

---

## 1. البنية المعمارية والتقنيات الفعلية
المشروع عبارة عن Monorepo متعدد المنصات (Native Multi-Platform) يعتمد على التنفيذ الأصلي لكل منصة لضمان أعلى أداء مع ترميز الفيديو العتادي بدقة **4K HEVC/H.264** وبروتوكول **SRT (Secure Reliable Transport)** عبر الشبكة المحلية/الهوتسبوت بدون إنترنت:
- **Android (`obscam/`):** Kotlin + XML/Material 3 + `RootEncoder 2.8.2` (`SrtCamera2`, `OpenGlView`, `Camera2` + `MediaCodec` + MPEG-TS over SRT). *(ليس مشروع Flutter؛ الإبقاء على Kotlin الأصلي يمنح تحكماً مباشراً بـ `Camera2` و`MediaCodec` دون طبقة Platform Channels).*
- **iOS (`ios/`):** Swift + SwiftUI + `HaishinKit.swift 2.3.3` (`HaishinKit` + `SRTHaishinKit` + `libsrt-xcframework` + `VideoToolbox` + `Metal`).
- **macOS (`macos/`):** تطبيق أصلي بـ SwiftUI + AppKit + `Network`/BSD Sockets + `CryptoKit` + `CoreImage`، يعمل كمستقبل اكتشاف تلقائي (`UDP 9001`) وعميل `OBS WebSocket v5` (`ws://127.0.0.1:4455`).
- **CI/CD (`.github/workflows/build-all.yml`):** GitHub Actions لبناء Android APK وiOS unsigned IPA وmacOS app.

---

## 2. جرد الوظائف (المكتمل vs الناقص في v1.0.0)

| المجال | المكتمل في v1.0.0 | الناقص / غير المكتمل |
|---|---|---|
| **الكاميرا (Android & iOS)** | عرض المعاينة، التبديل أمامي/خلفي، فلاش، لمس للتركيز، تكبير باللمس | فحص القدرات الفعلي (4K و60/24fps وHEVC)، التعريض EV + القفل، توازن اللون الأبيض AWB + القفل، شريط التكبير، التثبيت الرقمي EIS، الوضع العمودي + الأفقي، مراقبة الحرارة والبطارية، تنبيه عدم دعم الإعداد |
| **البث والاتصال SRT** | بث SRT Caller، تأخير 50/120/250ms، ترميز HEVC/H.264، إعادة محاولة تلقائية | دعم `Passphrase` مشفّر، اختبار الاتصال المسبق (Pre-flight Test)، اختبار مستوى الميكروفون الفعلي، مؤشرات Telemetry حية (RTT، فقدان الحزم، الإطارات المتأخرة، مدة البث، عدد مرات إعادة الاتصال، جودة الاتصال بالألوان)، كتم الصوت أثناء البث، دعم Listener على iOS |
| **التجربة والبيانات** | إعدادات أساسية محفوظة، تعتيم الشاشة، اكتشاف UDP + `/24` | ملفات تعريف Profiles متعددة، قوالب OBS جاهزة، سجل الجلسات، تصدير/استيراد JSON، الوضع الفاتح والداكن، العربية/الإنجليزي (RTL/LTR)، شاشة مساعدة OBS، تأكيد الخروج أثناء البث |
| **macOS Companion** | مستجيب UDP 9001، QR Code، إضافة/تحديث `OBS 4K Cam (SRT)` | تخزين كلمة مرور OBS في Keychain، فحص حالة OBS الفعلية (الإصدار/المشهد/حالة البث)، فحص المنافذ وجدار الحماية، قوالب OBS، اختبارات وحدات، تغليف `.dmg` موثق بـ SHA-256 |
| **الاختبارات وCI/CD** | Workflow أساسي يبني Debug APK وunsigned IPA وmacOS zip | اختبارات وحدات حقيقية، Lint/Static Analysis، بناء AAB، Release APK موقع/منفصل، تنبيه واضح لحالة توقيع iOS، DMG لـ macOS، Release Automation بالوسوم (Tags) |

---

## 3. الأخطاء الحرجة المكتشفة (Critical Issues)
1. **غياب التحقق الفعلي من قدرات العتاد لـ 4K و60fps وHEVC (Android & iOS):**
   - في `MainActivity.kt` (v1.0.0) و`StreamManager.swift` (v1.0.0)، تظهر خيارات `4K` و`60 fps` و`HEVC` للمستخدم دائماً دون فحص `Camera2Base.getSupportedFps(...)` أو `MediaCodecList` (`VideoCapabilities.areSizeAndRateSupported`) على Android، أو `AVCaptureDevice.formats` على iOS. قد يختار المستخدم `4K 60fps` على الكاميرا الأمامية أو جهاز متوسط فيفشل الـ Encoder عند بدء البث.
2. **قفل التوجيه الأفقي فقط (`screenOrientation="landscape"`):**
   - يمنع المستخدمين من البث العمودي (Reels / Shorts / Vertical OBS Scenes) ولا يعالج إعادة حساب `CameraHelper.getCameraOrientation` أو `AVCaptureVideoOrientation` عند تدوير الجهاز.
3. **غياب مؤشرات جودة الشبكة وفقدان الحزم الفعلية:**
   - كان شريط الحالة يعرض `Mbps` و`FPS` فقط، دون استغلال بيانات `SrtStreamClient` الفعلية (`getRtt()`, `getPacketsLost()`, `getDroppedVideoFrames()`, `hasCongestion()`) في Android و`SRTPerformanceData` في iOS (`pktSndLossTotal`, `pktSndDropTotal`, `pktRetransTotal`).
4. **عدم التحقق من الأخطاء التشغيلية الحرجة:**
   - لا يوجد اختبار اتصال مسبق بالـ IP/Port، ولا تنبيه واضح عند رفض صلاحيات الكاميرا/الميكروفون (مع زر فتح الإعدادات)، ولا معالجة للخروج بالخطأ أثناء البث، ولا اختبار فعلي لمستوى الميكروفون (`AudioRecord`).
5. **نقص التوثيق والملفات الإدارية للإصدار:**
   - غياب `CHANGELOG.md`, `RELEASE_NOTES.md`, `QA_TEST_REPORT.md`, `BUILD_INSTRUCTIONS.md`, `OBS_SETUP_GUIDE.md`, `ROADMAP.md`.

---

## 4. نقاط الضعف التقنية والأمنية
1. **كلمة مرور OBS في تطبيق الماك (v1.0.0):** كانت تُحفظ في الذاكرة فقط دون استخدام `macOS Keychain`، ما يضطر المستخدم لإعادة إدخالها أو يشجع على حلول غير آمنة.
2. **تشفير SRT Passphrase:** غير متاح في واجهة Android وiOS، ولو أُضيف بدون `AndroidKeyStore` / `iOS Keychain` فسيُحفظ بنص صريح (`SharedPreferences` / `UserDefaults`).
3. **تصدير الإعدادات:** يجب ألا يتضمن التصدير أي كلمات مرور أو Passphrases.
4. **توقيع iOS في CI:** Workflow v1.0.0 أنشأ ملف `OBS-4K-Cam-iOS-unsigned.ipa` بدون وثيقة توضح صراحةً أن التوقيع مفقود وأنه غير قابل للتثبيت المباشر على أجهزة المستهلكين إلا بعد إعادة التوقيع عبر Xcode/AltStore/Sideloadly أو توفير شهادات Apple في GitHub Secrets.
5. **أمان Git وGitHub:** يجب التأكد من خلو جميع الملفات و`git remote` من أي Tokens أو مفاتيح خاصة.

---

## 5. مشكلات الأداء والاستقرار الملاحظة
- **إدارة الحرارة والبطارية:** غياب قراءة حرارة البطارية (`EXTRA_TEMPERATURE`) وحالة الإجهاد الحراري (`PowerManager.currentThermalStatus` / `ProcessInfo.thermalState`) يجعل المستخدم عرضة لهبوط الإطارات المفاجئ (Thermal Throttling) أثناء جلسات 4K الطويلة دون إنذار مبكر.
- **تهيئة الألوان والبث الطويل:** لم يكن `srtCamera2.forceBt709Color(true)` مفعّلاً لضمان تطابق ألوان 4K/HD مع OBS، كما لم يكن هناك قفل توجيه أثناء البث النشط لمنع إعادة تشغيل الـ Activity وفصل البث عند اهتزاز الحامل.
- **الأداء في `MainActivity`:** تكديس كل منطق الواجهة، القدرات، الشبكة، والـ SRT في ملف واحد (`582` سطر) يضعف قابلية الصيانة والاختبار؛ يجب فصله إلى طبقات (`model/`, `data/`, `security/`, `camera/`, `network/`, `audio/`, `system/`).

---

## 6. خطة التحسين المقررة لإصدار `v2.0.0` (مرتبة حسب الأولوية)
1. **P0 — الأمان والاستقرار والقدرات الفعلية:**
   - تخزين آمن عبر `AndroidKeyStore` و`Apple Keychain`.
   - فحص حقيقي لقدرات `Camera2` + `MediaCodecList` (Android) و`AVCaptureDevice.formats` (iOS) قبل عرض خيارات 4K/60fps/HEVC.
   - قفل التوجيه أثناء البث النشط، تحرير الموارد عند الإغلاق، ومعالجة جميع حالات الخطأ برسائل إرشادية واضحة.
2. **P0 — لوحة البث الاحترافية والتحكم بالكاميرا:**
   - Exposure + Lock، White Balance + Lock، Focus Lock + Tap، Zoom Slider، EIS Stabilization، Portrait + Landscape.
   - لوحة Telemetry حية مربوطة بالبيانات الفعلية (الجودة اللونية، المدة، Mbps، FPS، الدقة، RTT، Lost/Dropped، Reconnects، الصوت، البطارية والحرارة).
3. **P1 — الميزات الإنتاجية وإعادة تصميم UI/UX:**
   - Profiles متعددة + قوالب OBS جاهزة + تصدير/استيراد آمن + سجل الجلسات.
   - اختبار الاتصال المسبق + اختبار مستوى الصوت الفعلي (`AudioRecord`) + دليل إعداد OBS المدمج.
   - واجهة استوديو Minimalist داعمة للوضع الداكن والفاتح والعربية (RTL) والإنجليزية (LTR).
4. **P1 — الاختبارات، CI/CD، والتوثيق:**
   - اختبارات وحدات فعلية (Android JUnit + macOS Swift Tests)، وفحص XML/YAML/Swift syntax.
   - تحديث `build-all.yml` لإنتاج **APK + AAB** و**macOS `.app` + `.dmg`** وتوثيق حالة **iOS IPA** وبناء Release Automation لوسم `v2.0.0`.
   - إكمال جميع الوثائق الثمانية وتقرير الاختبارات `QA_TEST_REPORT.md`.
