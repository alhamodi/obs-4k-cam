# دليل إعداد OBS Studio البصري (Visual OBS Setup Guide)

يعمل **OBS 4K Cam** بالكامل عبر **الهوتسبوت أو الواي فاي المحلي بدون إنترنت**.

---

## المعمارية البصرية للاتصال (شبكة واحدة أو متعددة الكاميرات)

```mermaid
flowchart LR
    P1["هاتف 1 — Pixel 8 Pro\nAndroid (HEVC + AAC)"] -->|"SRT Caller :9000\n5 GHz Wi-Fi / Hotspot"| OBS["OBS Studio على الماك\nMedia Source (mpegts listener)\nWebSocket v5 :4455"]
    P2["هاتف 2 — iPhone\niOS (HEVC + AAC)"] -->|"SRT Caller :9002"| OBS
    P1 <-->|"UDP 9001\nDiscover / Heartbeat / Tally"| MAC["OBS 4K Cam Control Center\nتطبيق الماك"]
    P2 <-->|"UDP 9001\nDiscover / Heartbeat / Tally"| MAC
    MAC <-->|"WebSocket v5 :4455\nAuto-Setup / Tally / Preview"| OBS
```

---

## تسلسل الاتصال التلقائي ومؤشر Tally

```mermaid
sequenceDiagram
    participant Phone as الهاتف (Android / iOS)
    participant Mac as مركز تحكم الماك (UDP 9001)
    participant OBS as OBS Studio (WS 4455 + SRT)

    Phone->>Mac: UDP Broadcast: OBS4K_DISCOVER
    Mac-->>Phone: OBS4K_HOST|<Mac_IP>|9000|<HostName>
    Mac->>OBS: CreateInput / SetInputSettings (srt://0.0.0.0:9000?mode=listener&latency=50000)
    Phone->>OBS: SRT + MPEG-TS (HEVC 4K/1080p + AAC)
    loop كل ثانيتين (Real Telemetry Loop)
        Phone->>Mac: OBS4K_HEARTBEAT (FPS / Mbps / Quality / Battery)
        Mac->>OBS: GetCurrentProgramScene + GetCurrentPreviewScene + GetSceneItemList
        Mac-->>Phone: OBS4K_TALLY|PROGRAM أو PREVIEW أو NONE
    end
```

---

## الخطوة 1: تجهيز الهوتسبوت لتردد 5 GHz (ضروري لـ 4K بدون تقطيع)
- **على Android (Pixel 8 Pro وغيره):** الإعدادات ← الشبكة والإنترنت ← نقطة الاتصال ← Speed & compatibility ← اختر **5 GHz**.
- **على iPhone:** الإعدادات ← نقطة الاتصال الشخصية ← **أطفئ** خيار **Maximize Compatibility (أقصى توافق)** لتعمل الشبكة بتردد 5 GHz.
- اربط الماك بهذه الشبكة (لا يُشترط وجود بيانات إنترنت على الشريحة).

---

## الخطوة 2: إعداد OBS Studio (تلقائياً من تطبيق الماك أو يدوياً)

### الطريقة السريعة (تلقائية عبر مركز تحكم الماك):
1. في OBS Studio فعّل: **Tools ← WebSocket Server Settings ← Enable WebSocket server** (المنفذ الافتراضي `4455`).
2. افتح **OBS 4K Cam.app** على الماك وأدخل كلمة مرور WebSocket ثم اضغط **حفظ Keychain**.
3. اضغط **إضافة / تحديث في OBS** — سيتم إنشاء مصدر باسم `OBS 4K Cam (SRT)` في مشهدك النشط تلقائياً مع ظهور المعاينة الحية ومؤشر **Tally**.

### الطريقة اليدوية (داخل OBS):
1. في قائمة **Sources** اضغط `+` واختر **Media Source**، وأزل علامة الصح عن **Local File**.
2. اكتب في **Input**:
   ```text
   srt://0.0.0.0:9000?mode=listener&latency=50000
   ```
   *(إذا فعّلت Passphrase من الجوال، أضف `&passphrase=كلمة_المرور` بنفس القيمة).*
3. اكتب في **Input Format**: `mpegts`
4. اضبط **Network Buffering** على `0 MB`، وفعّل **Use hardware decoding when available** ← اضغط **OK**.

---

## الخطوة 3: ربط أكثر من كاميرا (Multi-Camera + Tally)
1. افتح تطبيق **OBS 4K Cam** على الهاتف الأول (يبقى على المنفذ `9000`).
2. على الماك اضغط زر **`+كاميرا`** أو اضغط **ربط بـ OBS** داخل بطاقة الهاتف الثاني في قسم **الأجهزة المتصلة فعلياً**؛ سيُنشأ له مصدر مستقل مثل `OBS 4K Cam - iPhone (SRT)` على المنفذ `9002` (أو `9004` للثالث).
3. في OBS Studio فعّل **Studio Mode** لتظهر حالة الكاميرا مباشرة على شاشة الهاتف:
   - **أحمر `ON AIR` (PROGRAM):** الكاميرا ظاهرة الآن على البث/التسجيل المباشر.
   - **أخضر `PREVIEW`:** الكاميرا في مشهد المعاينة وجاهزة للانتقال.

---

## الخطوة 4: البث من الجوال واستكشاف الأخطاء
1. افتح تطبيق **OBS 4K Cam** على الجوال واضغط بحث (**🔍**) ثم **بدء البث (GO LIVE)**.
2. **المصدر في OBS لا يستقبل الفيديو رغم بدء البث في الجوال:** راجع **System Settings ← Network ← Firewall** على الماك واسمح لـ `OBS.app` بالاتصالات الواردة على منفذ UDP (`9000`, `9002`, `9001`).
3. **سخونة الجوال في جلسات 4K الطويلة:** اضغط أيقونة الهلال (**Dimmer**) في التطبيق لتعتيم الشاشة، أو اخفض الدقة إلى `1080p 60fps` أو `1080p 30fps`.
4. **تقطيع في 4K:** تأكد أن الماك والجوال متصلان بتردد **5 GHz** وليس `2.4 GHz`.
