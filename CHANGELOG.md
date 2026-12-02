# سجل التغييرات — MLK PRO

## [غير منشور] — فرع `feat/mlk-pro`
انطلاقًا من `feat/pro-complete-v2` (`2c5ba60`)، الذي يحتوي إصلاحات الباركود والجرد المتزامن والمزامنة المحلية والفحص الشامل.

### أُضيف
- نظام الوحدات الاختيارية: `lib/domain/modules.dart` — 44 وحدة بأسمائها الثلاثة، حالة كل وحدة (جاهزة/جزئية/مخطّطة)، الاعتماديات، منع التعطيل عند وجود معاملات مفتوحة، الحفظ دون حذف البيانات، واختيارات مسبقة لـ 19 نشاطًا تجاريًا. اختبارات: `test/domain/modules_test.dart`.
- الشعار الكتابي تحت اسم البرنامج في شاشة الدخول (التسيير التجاري الذكي / Gestion commerciale intelligente / Smart Business Management).
- شعار MLK PRO بصيغة SVG في `assets/brand/`.
- ملفات المتابعة: `REQUIREMENTS.md`، `PROGRESS.md`، `ISSUES.md`، `IOS_READINESS.md`، والنص الكامل للمتطلبات `docs/MLK_PRO_SPEC_AR.md`.

### تغيّر
- الاسم الظاهر: **MLK PRO** بدل MLK Sync Store في عنوان البرنامج، اللغات الثلاث، شاشة الزبون (نافذة «MLK Display»)، اسم التطبيق تحت أيقونة Android، عنوان نافذة Windows، المثبّت واختصاراته.
- أسماء ملفات الإصدار: `MLK-PRO-Android-64bit.apk`، `MLK-PRO-Android-32bit.apk`، `MLK-PRO-Android.aab`، `MLK-PRO-Setup.exe`، `MLK-PRO-Windows.zip`.

### لم يتغيّر عمدًا (للتوافق)
- `com.mlk.syncstore`، شهادة التوقيع، AppId المثبّت، `mlk_sync_store.exe`، اسم حزمة Dart، صيغة النسخ الاحتياطية ومجلدها، شهادة TLS للربط المحلي.
