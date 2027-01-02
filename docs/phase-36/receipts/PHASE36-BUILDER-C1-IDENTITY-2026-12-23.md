# Phase 36C: كتابة الكود بالموديل بتلتزم بهوية المشروع (2026-12-23)

## اللي اتلقط في أول تجربة على الإنتاج
- «We control» (2026-12-23): الواجهة اللي كتبها الموديل عدّت من العزل وفحص المتصفح، بس اتسمّت «AIONEX Connect» والألوان كانت قريبة مش مظبوطة.
- وفي نفس الوقت ظهر إن project-worker كان شغال بـ aios قديمة من `/opt/aionex-exact-src` من 4 ديسمبر. ده اتصلح في سكريبت النشر، والتفاصيل في FIXES-LOG.

## التغيير
- `project_codegen.identity_findings`: الاسم لازم يكون موجود في `index.html`، والألوان بالـ hex بالظبط، و`lang` صح. أي خطأ بيرجع للموديل في الجولة اللي بعدها.
- `build_prompt(identity=...)` بيقول الاسم والألوان واللغة (مع `dir="rtl"` للعربي) بالحرف.
- الـ runner بيبعت الهوية من `compiled.requirements_coverage` واسم المشروع.

## التحقق
- 3 اختبارات جديدة فشلت قبل الإصلاح (`TypeError: unexpected keyword 'identity'`) ونجحت بعده. `test_project_codegen.py` كله نجح (20 اختبار) بـ PostgreSQL وRedis.
