# خارطة الطريق (Roadmap — Post v2.0.0)

## v2.1.0 — التحكم عن بُعد وتكامل الاستوديو
- التحكم في الكاميرا (Zoom / Exposure / Switch Camera / Torch) مباشرة من تطبيق الماك عبر قنوات WebSocket/UDP المحلية.
- دعم كاميرات متعددة متزامنة (Multi-Cam SRT Ports `9000`, `9002`, `9004`) داخل OBS Dock.
- إضافة LUTs وتصحيح الألوان المباشر على OpenGL/Metal.

## v2.2.0 — النشر والتوقيع الاحترافي
- توقيع تطبيق macOS بشهادة Developer ID + Notarization للتثبيت بدون تنبيه Gatekeeper.
- أتمتة توقيع iOS (App Store Connect / TestFlight / Ad-Hoc) عند توفير أسرار Apple Developer في GitHub Secrets.
- إضافة اختبارات تكامل UI آلية (Espresso على Android Emulator وXCUITest على iOS Simulator) داخل GitHub Actions.

## v2.3.0 — بروتوكولات وملحقات إضافية
- دعم **SRTLA** لدمج شبكتين (Wi-Fi + Cellular) للبث الخارجي IRL.
- بث صوتي ثنائي الاتجاه (Return Audio / Tally Light) لإظهار مؤشر أحمر على الجوال عندما يكون المشهد نشطاً في Program داخل OBS.
