# OBS 4K Cam (v2.0.0)

نظام بث احترافي منخفض التأخير يحوّل هواتف **Android** و**iOS** إلى كاميرات **4K HEVC/H.264** مرتبطة مباشرةً مع **OBS Studio** على **macOS** عبر بروتوكول **SRT (Secure Reliable Transport)** عبر الهوتسبوت أو الشبكة المحلية **بدون إنترنت** وبدون علامة مائية.

---

## المميزات الرئيسية (v2.0.0)

- **دقة تصل إلى 4K و60fps (وفق قدرات العتاد الفعلية):** فحص حقيقي لحساس الكاميرا ومشفّر الفيديو العتادي (`MediaCodecList` على Android و`AVCaptureDevice.formats` على iOS) قبل إتاحة خيارات 4K أو 60fps.
- **بث SRT احترافي مع تشفير اختياري:** دعم HEVC (H.265) وH.264، زمن تأخير قابل للضبط (`50–500 ms`)، دعم `Passphrase` محمي بـ `AndroidKeyStore` و`Apple Keychain`، ودعم وضع `Caller` و`Listener` على iOS.
- **اكتشاف تلقائي في أقل من ثانية:** بث UDP `9001` من الجوال يرد عليه تطبيق الماك فوراً، مع مسح احتياطي لمنفذ OBS WebSocket (`4455`).
- **تحكم كامل بالكاميرا:** أمامية/خلفية، وضع أفقي وعمودي، Exposure EV + AE Lock، White Balance + AWB Lock، Tap-to-Focus + Focus Lock، Zoom Slider + Pinch، التثبيت الرقمي EIS، والفلاش.
- **لوحة Telemetry حية:** جودة الاتصال بالألوان، المدة، Bitrate الفعلي، FPS الفعلي، RTT، فقدان الحزم، الإطارات المتأخرة، عدد مرات إعادة الاتصال، حالة الصوت، ونسبة البطارية والحرارة.
- **ملفات تعريف، تشخيص، وأمان:** حفظ Profiles متعددة، قوالب OBS جاهزة، تصدير/استيراد JSON خالٍ من الأسرار، اختبار اتصال مسبق، اختبار مستوى الميكروفون الفعلي، سجل الجلسات، ودعم العربية (RTL) والإنجليزية (LTR) والوضع الداكن والفاتح.
- **بناء سحابي متكامل:** GitHub Actions ينتج APK وAAB (Android)، و`.app` و`.dmg` (macOS)، وIPA غير موقع (iOS) مع توثيق حالة التوقيع وإصدار تلقائي عند دفع وسم `v*`.

---

## هيكل المستودع

- `obscam/` — تطبيق Android الأصلي (Kotlin + `RootEncoder 2.8.2`، `targetSdk 35`)
- `ios/` — تطبيق iOS الأصلي (SwiftUI + `HaishinKit 2.3.3` / `SRTHaishinKit`)
- `macos/` — تطبيق الماك المستقبل (`UDP 9001` + `OBS WebSocket v5` + `Keychain` + `.dmg`)
- `.github/workflows/build-all.yml` — خط أنابيب CI/CD متعدد المنصات

---

## الوثائق
- [COMPREHENSIVE_PROJECT_AUDIT.md](COMPREHENSIVE_PROJECT_AUDIT.md) — الفحص الهندسي الشامل
- [OBS_SETUP_GUIDE.md](OBS_SETUP_GUIDE.md) — دليل ربط OBS Studio
- [BUILD_INSTRUCTIONS.md](BUILD_INSTRUCTIONS.md) — تعليمات البناء المحلي والسحابي
- [QA_TEST_REPORT.md](QA_TEST_REPORT.md) — تقرير الاختبارات وضمان الجودة
- [CHANGELOG.md](CHANGELOG.md) — سجل التغييرات
- [RELEASE_NOTES.md](RELEASE_NOTES.md) — ملاحظات الإصدار v2.0.0
- [ROADMAP.md](ROADMAP.md) — خارطة الطريق

---

## الترخيص
مبني على نواة `RootEncoder` (Apache-2.0 — راجع [LICENSE.txt](LICENSE.txt)) وعلى `HaishinKit.swift` (BSD-3-Clause) لتطبيق iOS.
