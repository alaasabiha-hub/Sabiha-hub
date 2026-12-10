# حالة توقيع iOS والاستضافة — 10 ديسمبر 2026

## نتيجة محاولة iPhone

- تم التعرف على iPhone 17 Pro Max عبر USB وأصبح مقترنًا، لكن `devicectl` أكد أن صورة المطور غير متاحة (`developer disk image could not be mounted`; `ddiServicesAvailable=false`). لهذا لم تكتمل تهيئة الجهاز للتطوير أو تسجيله كجهاز Personal Team.
- بُني أرشيف QA من فرع التكامل بمعرّف الحزمة `com.sabihahub.app.qa-free` في `build/ios/archive/SabihaHub-QA-free-20261210-unsigned.xcarchive`. الأرشيف غير موقع، ولا يمكن تثبيته على الهاتف بصورته الحالية.
- محاولة التوقيع التلقائي باستخدام Personal Team فشلت برسالتين محددتين: لا يوجد حساب Xcode متاح للفريق `D5666XZG27`، ولا يوجد ملف تطوير للحزمة التجريبية `com.sabihahub.app.qa-free`. كما لا يمكن تثبيت نسخة على الجهاز حتى يوفر Xcode صورة مطور متوافقة. لم أغيّر المشروع القديم المفتوح في Xcode ولم أعدّل إعدادات Push.
- مخطط `qa-free` يستخدم استحقاقات QA الخالية من Push حتى يقبلها حساب Personal Team. إعداد `Runner.Release.entitlements` الرسمي ما زال يحتفظ بـ`aps-environment=production`، واختبار سياسة البناء الخاصة بـPush نجح ضمن المجموعة أدناه. لا تدعم Personal Team ميزة Push وفق رسالة Xcode.

## توافق الأدوات ومتطلبات Apple

الهاتف يعمل بـiOS 27.2.1، بينما Xcode على الماك 16.4. توثيق Apple الحالي يذكر أن Xcode 27 يضم SDK الخاص بـiOS 27، ويتطلب macOS Tahoe 26.6 أو أحدث. هذا الماك يعمل بـmacOS 15.8.3، لذلك لا يمكن تثبيت Xcode 27 عليه قبل ترقية النظام. لم أنفذ ترقية رئيسية للنظام لأنها تؤثر في بيئة العمل كلها وتتجاوز إجراء بناء التطبيق.

يمكن استخدام حساب Personal Team للاختبار المباشر على الأجهزة، لكن Apple تحدد 10 App IDs و3 أجهزة شخصية؛ وتنتهي صلاحية عناصر Personal Team وملفات التطوير بعد 7 أيام، ما يستلزم إعادة البناء والتثبيت دوريًا. Push والإصدار الرسمي للتوزيع غير متاحين عبر Personal Team.

المصادر الرسمية:

- [Xcode 27 Release Notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes)
- [About your Apple Developer account and Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account/)
- [Register a single device](https://developer.apple.com/help/account/devices/register-a-single-device/)

## فحوص البناء التي أُجريت

- نجحت 18/18 من الاختبارات المستهدفة: سياسة Push في QA، فصل إعدادات الأدوار، تحقق تهيئة Supabase المحلية/QA/Production، وشارة QA.
- نجح بناء iOS QA غير الموقع من إصدار المصدر الحالي، وتم التحقق من أن إعداد QA لا يحتوي استحقاق Push وأن إعداد الإصدار الرسمي يحتفظ به.
- حزم APK/AAB وWeb/Cashier موجودة من الالتزام `858183f`. اجتاز APK فحص Android `apksigner`. تحقّق AAB عبر `jarsigner` وأبلغ عن شهادة توقيع ذاتية وملاحظات تنسيق/سلسلة ثقة؛ لم يُنشر إلى Google Play ولم تُختبر عملية الرفع.
- لا يوجد ملف IPA موقع ولا تثبيت فعلي على iPhone. فشل الأرشفة الموقعة موثق في سجل Xcode: الفريق غير متاح لتسجيل الدخول من عملية البناء، ولا يوجد ملف تطوير. كما تعذر تحميل DDI من Xcode 16.4 إلى iOS 27.2.1.

## حالة استضافة الموقع

- حزمة Web الإنتاجية الحالية أُنشئت من الالتزام `858183f`، وحزمة Web والكاشير مضغوطتان وسلامة ZIP سليمة.
- العنوان `https://sabiha-auto.streamlit.app` يرد بتحويل HTTP 303 إلى صفحة مصادقة Streamlit؛ لم أتحقق من أنه يخدم واجهة Flutter النهائية.
- لم أنشر الموقع أو أغير DNS/إعدادات الإنتاج. يلزم تعيين وجهة الاستضافة المعتمدة أو ربط مشروع الموقع الحالي بالملفات الجديدة، ثم فحصه في staging وموافقة المالك قبل التحويل الرسمي.
- بقيت إعدادات ETA دون تغيير، ولا يعتمد بناء أو تشغيل الإيصال العادي على تنفيذ هذا النشر.

## المطلوب لإتمام تثبيت iPhone

1. توفير Xcode 27 على جهاز يعمل بـmacOS Tahoe 26.6 أو أحدث، أو استخدام Mac متوافق آخر.
2. فتح مشروع التكامل الحالي، اختيار مخطط `qa-free`، إتمام تسجيل الهاتف في Personal Team وإنشاء ملف التطوير، ثم توقيع النسخة وتثبيتها.
3. قبول أن بناء Personal Team تجريبي فقط، بدون Push، ويحتاج إعادة توقيع خلال 7 أيام. تبقى إعدادات Push الرسمية محفوظة لإصدار العضوية المدفوعة مستقبلًا.
