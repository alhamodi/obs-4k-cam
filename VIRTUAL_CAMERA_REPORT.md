# تقرير الكاميرا الافتراضية على macOS — CoreMediaIO Extension (`VIRTUAL_CAMERA_REPORT.md`)

**التاريخ:** 2026-12-14  
**الوحدة المستقلة:** [`macos/VirtualCameraExtension/`](macos/VirtualCameraExtension/)  
**الكاميرات الافتراضية المُعرَّفة:** `DirectSRT Camera 1`، `DirectSRT Camera 2`، `DirectSRT Camera 3`، `DirectSRT Camera 4`.

---

## 1. الدراسة الهندسية: DAL Plug-ins مقابل CoreMediaIO Camera Extension

1. **لماذا لم نعتمد DAL Plug-in قديماً في `/Library/CoreMediaIO/Plug-Ins/DAL`؟**
   - أوقفت Apple دعم إضافات DAL القديمة (User-Space DAL Plug-ins) تدريجياً منذ macOS 12.3 وأزالت تحميلها الافتراضي في macOS 14+ وOBS الحديثة لصالح **CoreMediaIO System Extensions (`CMIOExtensionProvider`)** (مثل إضافة OBS Virtual Camera وCamo الظاهرة على هذا النظام عبر `systemextensionsctl list`).
   - استخدام إضافة DAL قديمة قد لا يظهر في `OBS Studio 32.2.2` دون إضعاف أمان المكتبات أو يتوقف تماماً في تحديثات النظام.
2. **البنية المنفّذة في `macos/VirtualCameraExtension/`:**
   - [`DirectSRTCameraProvider.swift`](macos/VirtualCameraExtension/DirectSRTCameraProvider.swift): تنفيذ كامل لـ `CMIOExtensionProviderSource` و`CMIOExtensionDeviceSource` و`CMIOExtensionStreamSource` ينشر 4 كاميرات (`DirectSRT Camera 1..4`) بصيغة `kCVPixelFormatType_32BGRA` (`1280×720 @ 30fps`) ويسحب الإطارات الحية إلى `CMSampleBuffer`.
   - [`SharedFrameBridge.swift`](macos/VirtualCameraExtension/SharedFrameBridge.swift): قناة نقل سريعة عبر ملفات الذاكرة المشتركة `POSIX mmap` (`obs4k_vcam_1.mmap`..`4.mmap` في App Group أو مجلد النظام المؤقت) يكتب فيها محرك `SrtStreamPreviewReceiver` إطارات الفيديو المفككة عتادياً لتقرأها إضافة النظام.
   - [`Info.plist`](macos/VirtualCameraExtension/Info.plist) و[`VirtualCameraExtension.entitlements`](macos/VirtualCameraExtension/VirtualCameraExtension.entitlements) و[`ExtensionManager.swift`](macos/VirtualCameraExtension/ExtensionManager.swift): ضبط صلاحيات `com.apple.developer.cmio.camera-extension` و`CMIOExtensionMachServiceName` وفحص حالة التفعيل الحقيقية عبر `systemextensionsctl list`.

---

## 2. متطلبات التثبيت والصلاحيات والتوقيع (الحقيقة الصريحة)

لكي يفعّل نظام macOS (`27.0.1`) الامتداد وتظهر أسماء **`DirectSRT Camera 1..4`** داخل قائمة:
`OBS → Sources → Video Capture Device → Device`
يجب توفر الشروط الثلاثة التالية:
1. حزمة التطبيق `OBS 4K Cam.app` تحتوي بداخلها ملف الامتداد `Contents/Library/SystemExtensions/com.obscam.srt4k.mac.vcam.systemextension` ضمن مشروع Xcode كامل (مع App Group مشترك).
2. **شهادة مطوّر Apple Developer موقّعة** (Team ID + Provisioning Profile لصلاحية Camera Extension)؛ التوقيع المحلي (`Ad-hoc --sign -`) يرفضه النظام لتفعيل `systemextension`.
3. موافقة المستخدم مرة واحدة من **System Settings → General → Login Items & Extensions → Camera Extensions**.

---

## 3. حالة الاختبار والاعتماد (`PASS / FAIL / BLOCKED / NOT TESTED`)

| البند المختبر | النتيجة | الملاحظات والتفاصيل الفعلية |
|---|---|---|
| **ترجمة ومطابقة SDK (`CoreMediaIO / CoreVideo / CoreMedia`)** | **PASS** | اجتاز `swiftc -parse-as-library -typecheck -target arm64-apple-macos13.0` لجميع ملفات `VirtualCameraExtension/*.swift` بلا أخطاء. |
| **نقل وتنظيف إطارات `BGRA` عبر `DirectSRTFrameBridge`** | **PASS** | اجتاز اختبار الوحدة (`MacCompanionTests`) + اختبار التمرير الفعلي (`VCAM_SHM_SEQ: 192`) مع تنظيف الملف عند الإيقاف. |
| **التفعيل داخل نظام macOS والظهور في قائمة أجهزة OBS 32.2.2** | **BLOCKED** | الجهاز المحلي لا يحتوي أي شهادة مطوّر Apple (`security find-identity` ← **`0 valid identities found`**)؛ لذا يعرض التطبيق نفسه بصراحة حالة `Extension built; System Extension activation blocked (Ad-hoc signing only)`. **لا ندّعي ظهورها داخل `Video Capture Device` حتى يتم التوقيع والتفعيل.** |
