# تعليمات البناء (Build Instructions)

## 1. البناء التلقائي عبر GitHub Actions (الموصى به لتوفير مساحة الجهاز)
لا يتطلب هذا الخيار تثبيت Android SDK أو Xcode الكامل محلياً:
1. ادفع الفرع `main` والوسم `v2.0.0` إلى مستودعك `alhamodi65/obs-4k-cam`:
   ```bash
   git push -u origin main
   git push origin v2.0.0
   ```
2. افتح تبويب **Actions** في GitHub لتنزيل:
   - `OBS-4K-Cam-Android` (يحتوي `APK` + `AAB` + `SHA256SUMS-android.txt`)
   - `OBS-4K-Cam-iOS` (يحتوي `OBS-4K-Cam-v2.0.0-iOS-UNSIGNED.ipa` + `IOS_SIGNING_STATUS.txt`)
   - `OBS-4K-Cam-macOS` (يحتوي `OBS-4K-Cam-v2.0.0-macOS.dmg` + `.app.zip`)

---

## 2. بناء macOS محلياً (يعمل بأدوات Command Line Tools فقط)
```bash
cd /Users/abdulrahmansalimalhamodi/.gemini/antigravity/scratch/obs-srt-cam
chmod +x macos/build_mac.sh
./macos/build_mac.sh
```
المخرجات:
- الاختبارات تُنفّذ تلقائياً قبل البناء (`MacCompanionTests`).
- التطبيق: `macos/build/OBS 4K Cam.app`
- ملف التوزيع: `macos/build/OBS-4K-Cam-v2.0.0-macOS.dmg`

---

## 3. بناء Android محلياً (اختياري إذا كان Android SDK 35 مثبّتاً)
```bash
./gradlew :obscam:testDebugUnitTest :obscam:lintDebug
./gradlew :obscam:assembleDebug :obscam:bundleRelease
```
لتوقيع إصدار Release محلياً أو عبر CI، عرّف متغيرات البيئة (أو GitHub Secrets):
- `ANDROID_KEYSTORE_PATH` (أو `ANDROID_KEYSTORE_BASE64` في CI)
- `ANDROID_KEYSTORE_PASSWORD`
- `ANDROID_KEY_ALIAS`
- `ANDROID_KEY_PASSWORD`

---

## 4. بناء iOS محلياً (يتطلب Mac مثبّت عليه Xcode وXcodeGen)
```bash
brew install xcodegen
cd ios
xcodegen generate
open Obs4KCam.xcodeproj
```
اختر **Signing & Capabilities ← Team** بحسابك في Apple ثم شغّل التطبيق على الآيفون أو أنشئ Archive موقّعاً.
