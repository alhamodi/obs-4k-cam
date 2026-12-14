# OBS Studio Integration Architecture Decision — v4.0 (`OBS_ARCHITECTURE_DECISION.md`)

تمت دراسة ومقارنة مسارات التكامل الخمسة لإظهار كاميرات الهواتف كمصادر حقيقية داخل OBS Studio على macOS:

| المسار | تجربة المستخدم بدون تثبيت | الصوت والفيديو | استقرار 4K / متعدد الكاميرات | التوقيع والصلاحيات على macOS | القرار في v4.0 |
|---|---|---|---|---|---|
| **1. OBS Browser Source (WebRTC)** | فورية (QR → المتصفح → OBS تلقائياً) | فيديو + صوت (`reroute_audio: true`) عبر WebRTC STUN/TURN | ممتاز إلى 1080p60/4K حسب الشبكة | يعمل مع أي نسخة OBS 32+ دون إضافات | **المسار الافتراضي المعتمد لـ Zero-Install** |
| **2. OBS Media Source (`ffmpeg_source`)** | يتطلب التطبيق الأصلي (SRT) | فيديو + صوت AAC متزامن | مثالي للـ 4K30/4K60 HEVC بـ 16–25 Mbps | لا يتطلب توقيع نظام إضافي | **المسار الاحترافي المعتمد لتطبيقات SRT الأصلية** |
| **3. OBS Native SRT Input** | يتطلب التطبيق الأصلي | يتطلب مستمع SRT واحد لكل منفذ؛ لا يعاين في الماك مع Direct Listener في آنٍ واحد | منخفض الاستهلاك على CPU/RAM | مدمج عبر Relay/Direct | مدعوم كوضع `Direct OBS` لأكثر من 4 كاميرات `4K` |
| **4. CoreMediaIO Virtual Camera Extension** | يتطلب تثبيت وتوقيع Apple Developer ID للموافقة في System Settings | فيديو فقط في CMIO افتراضياً | عالي جداً عند التوقيع | **BLOCKED** بدون شهادة Developer ID مدفوعة (مذكور بوضوح) | مضمّن كوحدة اختيارية عند التوقيع (`CameraExtension/`) |
| **5. Custom C++ OBS Plugin (libdatachannel)** | يتطلب مثبّت `.plugin` خاصاً بإصدارات OBS وإلغاء الحجر على macOS | كامل داخل عملية OBS | خطر تعطل OBS عند اختلاف ABI عبر التحديثات | معقد الصيانة والتوزيع | **مستبعد** لأن Browser Source + WebSocket v5 يحققان نفس WebRTC بأمان وتوافق كامل |

## الخلاصة الهندسية في v4.0
1. كل هاتف يمسح QR ويبدأ البث يُنشأ له **Browser Source** مستقل داخل OBS باسم واضح (`CAM 1 — iPhone`، `CAM 2 — Android`، إلخ) مع `reroute_audio: true` وقياس تناسب الإطار تلقائياً (`OBS_BOUNDS_SCALE_INNER` 1920×1080) دون أي تكرار عند إعادة الاتصال.
2. يتحقق `web/pwa/receiver.html` داخل مصدر OBS من وصول إطارات حقيقية (`framesDecoded > 0`) وحزم صوت فعلية (`audioPacketsReceived > 0`) ويرسل القياس بالزمن الحقيقي إلى `signaling_server.py` ← واجهة الماك.
3. يتم حذف المصدر من OBS (`RemoveInput`) تلقائياً أو يدوياً عند إلغاء الكاميرا من الاستوديو.
