# جاهزية iPhone / iPad — MLK PRO

لا تُبنى نسخة iOS ولا تُنشر الآن (قرار المالك). هذا الملف يوضح ما هو جاهز وما يلزم لاحقًا.

## ما هو جاهز في البنية
- **Flutter/Dart**: نفس الكود يُبنى لـ iOS؛ لا إعادة كتابة.
- **منطق الأعمال دون واجهة**: `lib/domain/` (الأسعار، الدفع، الباركود، الصلاحيات، الوحدات) Dart خالص بلا Flutter، و`lib/services/` و`lib/data/` لا تعتمد على Windows أو Android.
- **قاعدة البيانات**: drift + SQLite (`sqlite3_flutter_libs`) تعمل على iOS بنفس الجداول والترحيلات.
- **المزامنة**: بروتوكول HTTPS محلي في `lib/sync/` بـ `dart:io`، يعمل على iOS كعميل (مثل Android).
- **CI**: مهمة `ios` في `.github/workflows/ci.yml` تبني نسخة غير موقّعة (`flutter build ios --no-codesign`) على macOS عند كتابة `[ios]` في رسالة الالتزام — للتحقق من البناء فقط، ليست قابلة للتثبيت.

## المكتبات حسب المنصة
| المكتبة | iOS | ملاحظة |
|---|---|---|
| drift / sqlite3_flutter_libs | ✅ | |
| mobile_scanner | ✅ | يحتاج `NSCameraUsageDescription` في Info.plist |
| image_picker | ✅ | يحتاج `NSPhotoLibraryUsageDescription` و`NSCameraUsageDescription` |
| printing / pdf | ✅ | AirPrint بدل تعريف Windows |
| file_selector, share_plus, path_provider | ✅ | |
| qr_flutter, crypto, pointycastle, basic_utils, uuid | ✅ | Dart خالص |
| window_manager | ❌ سطح المكتب فقط | يُستدعى فقط على Windows؛ يجب إبقاء الاستدعاءات خلف `Platform.isWindows` |
| خادم المزامنة `SyncServer` | ⚠️ | iOS يوقف الخوادم في الخلفية: الحاسوب يبقى الخادم، وiPhone/iPad عميل فقط |
| طابعات ESC/POS ودرج النقود عبر USB | ❌ | على iOS: طابعات شبكة/Bluetooth MFi فقط — طبقة الطباعة يجب أن تبقى واجهة قابلة للاستبدال |
| قارئ باركود USB | ⚠️ | على iPad يعمل كلوحة مفاتيح (HID) عبر USB-C/Bluetooth |

## قواعد يجب احترامها من الآن
- لا `import 'dart:io'` أو مكتبات Windows/Android داخل `lib/domain/`.
- كل ما يخص الجهاز (كاميرا، طباعة، تخزين، شبكة، شاشة ثانية) يمر عبر خدمة لها واجهة، مع تنفيذ لكل منصة.
- `Platform.isWindows` / `Platform.isAndroid` تُستعمل في نقاط التشغيل فقط، لا في منطق البيع أو المخزون.

## خطوات إضافة iPhone/iPad لاحقًا
1. موافقة المالك على حساب Apple Developer (99$ سنويًا) — **لا يُشترى دون موافقته**.
2. `bash tool/bootstrap_ios.sh` لإنشاء مجلد `ios/` بمعرّف ثابت (مثل `com.mlk.syncstore`).
3. إضافة أوصاف الأذونات إلى `ios/Runner/Info.plist` (كاميرا، صور، شبكة محلية `NSLocalNetworkUsageDescription` و`NSBonjourServices` لاكتشاف الحاسوب).
4. واجهة iPad: تخطيط سطح المكتب الحالي (الشاشات العريضة) يعمل؛ iPhone يستعمل تخطيط الهاتف.
5. اختبار الربط المحلي مع حاسوب المحل، ثم TestFlight، ثم App Store.
6. شاشة الزبون على iPad: ممكنة الآن عبر المتصفح المحلي عند إضافة واجهة ويب لـ MLK Display (المرحلة 2)، دون تطبيق iOS.
