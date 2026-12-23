# Security Lab: قواعد semgrep لـ JavaScript المتصفح (2026-12-23)
- اتكشف أثناء فحص واجهات الموديل (ج1): المجموعة اللي ضبطها المالك كانت بتغطي Python وPHP وNode.js سيرفر بس. ملف تجربة فيه `innerHTML`/`eval`/`document.write` طلع 0 في `security-scan-worker`.
- اتضاف: `aionex.javascript.dom-xss-sink` و`dynamic-code` و`postmessage-wildcard` و`insecure-http-request`.
- اتجرب بـ semgrep الإنتاج: 9 من 9 سطور خطرة اتمسكوا، و0 في الملف الآمن، ومفيش أخطاء في القواعد.
- نفس القواعد اتضافت في `project_sandbox.DANGEROUS_JS` وفي تعليمات كتابة الكود.
- الاختبارات: `tests/test_semgrep_browser_rules.py` (فحص القواعد في أي بيئة، وsemgrep لما يكون موجود) و`test_dom_xss_sinks_match_the_security_lab_rules`، وكانوا فاشلين قبل الإصلاح وبقوا ناجحين بعده.
- القواعد بتوصل للإنتاج مع إعادة بناء صورة security-tools، لأنها بتتنسخ في `/app/security-rules`.
