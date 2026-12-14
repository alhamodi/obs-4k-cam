# تقرير إعادة تصميم واجهة وتجربة المستخدم — OBS 4K Cam v3.1.0 (`UI_UX_REDESIGN_REPORT.md`)

**التاريخ:** 2026-12-14  
**التنفيذ الفعلي:** بناء جديد كلياً من الصفر في [`DesignSystem.swift`](macos/Sources/DesignSystem.swift) و[`StudioNavigationViews.swift`](macos/Sources/StudioNavigationViews.swift) و[`ObsCamMacApp.swift`](macos/Sources/ObsCamMacApp.swift) مع حذف ملف `StudioViews.swift` القديم بالكامل.

---

## 1. النظام التصميمي الموحد (`DesignSystem.swift`)

- **الخطوط والبطاقات (`StudioCard`, `MetricChipView`):** تسلسل بصري واضح يفرق بين عناوين الأقسام والأزرار التشغيلية والبيانات الرقمية (`monospaced` للدقة وFPS وBitrate وRTT).
- **ألسنة الحالة والتالي (`CameraStateBadge`, `TallyBadgeView`):** دلالة لونية متسقة في كافة الشاشات:
  - أحمر (`programRed`): `ON AIR / PROGRAM` أو حالة `ERROR`.
  - أخضر (`previewGreen`): `PREVIEW` أو حالة بث فعلي `LIVE` بإطارات تصل الآن.
  - سماوي (`decodingCyan`): استلام `RECEIVING` / فك تشفير `DECODING`.
  - أزرق (`studioBlue`): مكتشف `DISCOVERED` / متصل `CONNECTED`.
  - برتقالي (`warningAmber`): إعادة اتصال `RECONNECTING` / تحذير انقطاع الصوت `DROPOUT`.
- **دعم العربية (RTL) والإنجليزية (LTR) والمظهر:** تبديل نظيف بين `.rightToLeft` و`.leftToRight` ومظهر `Dark Studio` / `Light Studio` / `System` دون خلط عشوائي للغتين في العناوين نفسها.
- **حالات الفراغ والخطأ (`EmptyStudioStateView`):** بدلاً من شاشة سوداء صماء عند غياب الإشارة، تعرض كل بطاقة كاميرا سبباً تشخيصياً حياً (اكتشاف الهاتف دون بدء SRT، انتظار مصافحة SRT على المنفذ، توقف وصول الإطارات > 3s، أو خطأ مفكك التشفير) مع عنوان المنفذ ومسار الربط.

---

## 2. الهيكل المعماري للواجهة الجديدة (`Native macOS Broadcast Room`)

1. **الشريط العلوي الدائم (`TopBroadcastStatusBar`):** يعرض اتصال OBS ونسخته، وحالة الشبكة والـ IP، وعدد الكاميرات الفعّالة (`Live / Total`)، ومؤشري `LIVE` و`REC` مع الـ Timecode الفعلي، وأداء النظام الحقيقي (`RAM MB` + `CPU Load Avg`).
2. **القائمة الجانبية الأصيلة (`NavigationSplitView` Sidebar — 9 أقسام مستقلة):**
   - `Dashboard` (`الرئيسية`): ملخص سريع لصحة OBS، الكاميرات، النظام، والكاميرا الافتراضية، وأزرار الوصول السريع.
   - `Production Studio` (`استوديو الإنتاج`): **جدار الكاميرات المهيمن** بأوضاع `2 / 4 / 6 / 8 / Solo` مع لوحة **Production Control** منفصلة (`PREVIEW` مقابل `PROGRAM`، وأزرار كبيرة لـ `CUT` (`⌘↩`) و`AUTO` (`⌘T`) ومحدد الانتقال والمدة والمشهد، واختصارات `⌘1..⌘8` مقفلة تلقائياً عند انقطاع OBS).
   - `Cameras` (`إدارة الكاميرات`): نافذة إدارة شاملة (إضافة/حذف حتى 8 قنوات، اسم مخصص، منفذ SRT، اختيار `Studio Relay` مقابل `Direct OBS`، رمز QR، اختبار الاتصال، ربط/حذف OBS، وأوامر Camera Operator عن بُعد).
   - `OBS Control` (`تحكم OBS`): حفظ كلمة المرور في `Keychain`، تجهيز كل المشاهد، ومزامنة/إعادة تشغيل/حذف كل مصدر مع عرض نتيجة التحقق الفعلي (`Input / In Scene / Media State`).
   - `Audio Mixer` (`خلاط الصوت`): وحدات قناة مستقلة (`Audio Meter`، `OBS Gain dB`، كتم OBS وهاتف المشغّل، `Audio Sync Offset ms`، ومؤشر `DROPOUT`).
   - `Network Monitor` (`مراقبة الشبكة`): واجهات IPv4 النشطة، خريطة منافذ SRT والـ Relay (`9000..9014` → `10000..10014`)، ورسوم `Charts` للبت ريت.
   - `Recordings` (`التسجيلات`): أزرار البث والتسجيل مع سجل أحداث الإخراج الفعلي.
   - `Diagnostics` (`التشخيص`): فحص المنافذ وFFmpeg وجدار الحماية والامتداد الافتراضي وتشخيص كل قناة + زر **`Export Diagnostics`**.
   - `Settings` (`الإعدادات`): اللغة، المظهر، Latency الافتراضي، وحالة وحدة CoreMediaIO.

---

## 3. التحقق من البناء والتجاوب

| الفحص | النتيجة | التفاصيل |
|---|---|---|
| **ترجمة وبناء الواجهة الكاملة (`swiftc` macOS 13 target)** | **PASS** | ترجمت [`ObsCamMacApp.swift`](macos/Sources/ObsCamMacApp.swift) و[`StudioNavigationViews.swift`](macos/Sources/StudioNavigationViews.swift) و[`DesignSystem.swift`](macos/Sources/DesignSystem.swift) بنجاح، ووُثقت الحزمة عبر `codesign --verify --deep --strict`. |
| **اختبار إطلاق التطبيق (`OBS4KCam`) والاستجابة لـ UDP** | **PASS** | انطلق التطبيق بنجاح واستجاب حياً لاكتشاف ونبض UDP من كاميراتين ثم أغلق نظيفاً دون تسريب. |
| **الفحص البصري التفاعلي على الشاشة بمختلف المقاسات** | **NOT TESTED** | نافذة الاستوديو مضبوطة على حد أدنى متجاوب `1120×740` مع `ScrollView` و`LazyVGrid`، ولم تُفتح نافذة GUI تفاعلية أمام مستخدم بشري بعد. |
