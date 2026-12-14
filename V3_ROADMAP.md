# خارطة طريق الإصدار v3.0 — OBS 4K Cam Multi-Camera Studio (`V3_ROADMAP.md`)

**نقطة الانطلاق:** `v2.0.0` المستقر (محفوظ على `stable/v2.0.0` و`tag v2.0.0` عند `743e6b7`)  
**مسار التطوير الحالي:** فرع `v3.0-studio`

---

## المرحلة الأولى: تأسيس مركز التحكم وسجل 4–8 كاميرات (`v3.0-alpha`)
- [x] حفظ نقطة الرجوع `stable/v2.0.0` وإنشاء فرع `v3.0-studio`.
- [x] تصميم [`V3_ARCHITECTURE.md`](V3_ARCHITECTURE.md) وبروتوكول `UDP 9001 v3` المتوافق رجعياً.
- [x] بناء [`CameraRegistry.swift`](macos/Sources/CameraRegistry.swift) لدعم **4 إلى 8 كاميرات** بأسماء ومنافذ (`9000..9014`) ومعرّفات ثابتة.
- [x] فحص تعارض المنافذ وعناوين الأجهزة وتنفيذ اختبارات الوحدة المخصصة (`MacCompanionTests` — 45/45).

## المرحلة الثانية: Video Wall + المخرج + الصوت + Camera Operator (`v3.0-beta`)
- [x] بناء [`SrtVideoPreviewEngine.swift`](macos/Sources/SrtVideoPreviewEngine.swift) (`ffmpeg -hwaccel videotoolbox` MJPEG pipe) لإطارات SRT حقيقية دون أي محاكاة ثابتة، مع تنظيف العمليات عند الإغلاق.
- [x] توسيع [`ObsWebSocketClient.swift`](macos/Sources/ObsWebSocketClient.swift) لدعم المشاهد، وضع Studio Mode، `Cut`، `Transition`، التحكم في الصوت ومزامنته (`Sync Offset`)، و`GetSourceScreenshot`.
- [x] تصميم واجهة **Minimalist Dark Studio** في [`StudioViews.swift`](macos/Sources/StudioViews.swift) تتضمن Video Wall (`2×2`/`3×3`/`Solo`)، Production Switcher باختصارات لوحة المفاتيح (`⌘1..⌘8`, `⌘↩`, `⌘T`)، خلاط الصوت، ورسوم `Charts`.
- [x] إضافة **Camera Operator Mode** في Android (`MainActivity.kt`) وiOS (`StreamManager.swift` + `ContentView.swift`).

## المرحلة الثالثة: اختبارات الطبقات والضغط متعدد الكاميرات (`v3.0-rc`)
- [x] اختبارات وحدة وتكامل مستقلة لكل طبقة: Discovery، Heartbeat v3، Conflict Detection، `SrtVideoPreviewEngine` + Cleanup (`45` إطاراً، `0` عمليات يتيمة)، OBS Director v3 (`RFC-6455`)، وعزل انقطاع كاميرا واحدة.
- [x] اختبارات أداء حقيقية متزامنة عبر [`scripts/multicam_benchmark.sh`](scripts/multicam_benchmark.sh) لـ **2 و4 و6 و8 كاميرات** (`1080p30` و`4K30`) وتوثيقها في [`MULTICAMERA_TEST_REPORT.md`](MULTICAMERA_TEST_REPORT.md).

## المرحلة الرابعة: بوابة الإطلاق النهائية (`v3.0.0`)
- [ ] **محجوب حتى الرفع إلى GitHub:** دفع الكود وتشغيل GitHub Actions لبناء `APK`/`AAB`/`IPA`/`DMG`.
- [ ] **محجوب حتى التجربة الميدانية:** ربط 2 إلى 4 هواتف حقيقية (`Pixel 8 Pro` + `iPhone` وغيرها) مع **OBS Studio** لاختبار التبديل الحي وتزامن الصوت.
- [ ] دمج `v3.0-studio` إلى `main` وإصدار وسم `v3.0.0` بعد اجتياز الاختبارات الحية فقط.
