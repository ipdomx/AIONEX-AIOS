# L-01 بعد النقل: مراقبة الـ 72 ساعة والتنضيف (2026-12-26 لحد 2027-01-02)

النقل نفسه في `LAUNCH-CUTOVER-PLAN.md` وفي بند L-01 في `COMPLETION-ROADMAP.md`. الإيصال ده بيسجّل اللي حصل بعده. كل خطوة اتسجلت كمان على السيرفر في `/var/lib/aionex-migration/l01-cutover-baseline-20261224/OBSERVATION.md`.

## 1) مراقبة الـ 72 ساعة (مهمة مجدولة، قراءة بس)

اتعمل فحص يومي أيام 26 و27 و28 ديسمبر الساعة 07:38 بتوقيت الرياض، ومكانش بيغيّر أي حاجة. آخر فحص (2026-12-28):

| الفحص | النتيجة |
|---|---|
| الخدمات | 35 healthy، وcloudflared شغال، و4 حاويات تهيئة Exited (0) |
| الأخطاء في آخر 24 ساعة (Traceback/AttributeError/Permission/Import) | صفر في كل الحاويات |
| النسخ الاحتياطي | completed يوم 2026-12-27 الساعة 08:14 UTC، والنسخة خارج السيرفر completed، ومفيش ولا فشل |
| صلاحيات مجلدات النسخ | `bad 0` في الـ 11 مجلد |
| `api.vip-e.net/health` و`ai.vip-e.net` و`vip-e.net` | 200 |
| AIONEX AI | الموديل والبوابة active، ومفيش إيقاف من الحارس من 2026-12-24 (ساعتها رجع لوحده في 40 دقيقة) |
| الـ GPU | OFF، وصرف اليوم صفر من حد 3 دولار |
| الصور | الـ backend على `clean-0c1a2bf7`، والـ workers على `clean-b00f5b31` |

ملاحظة: الـ swap كان مليان (15 من 15 جيجا) ومفيش ضغط على الذاكرة. بعد إيقاف المحاكي (تحت) نزل لـ 11.

**ده مش شهادة 6.2.** شهادة NS-12 بتطلع من `scripts/ops/p6_72h_observer.py` بعد 72 ساعة عينات متصلة، والأداة دي ما اشتغلتش بعد النقل. اللي فوق فحوصات يومية.

## 2) `/opt/AIOS` اتحدّث لـ main (بموافقة المالك، 2027-01-02)

- كان على `f2527cf3` (detached، 2026-10-08)، ومتأخر 1150 commit. بقى على `main` `e9c50418`.
- قبل التحديث اتحفظ كل حاجة في `/var/lib/aionex-migration/aios-main-update-20270102/`: الـ HEAD القديم، و`local-modifications.patch`، و`local-state.tgz` (90 ملف)، وفرع `backup/pre-main-20270102`. الـ 17 ملف غير المتسجلين اللي كانوا هيتعارضوا مع main اتنقلوا لـ `moved-aside/`.
- ملفات الأسرار الـ 22 (`web-dashboard/secrets/` و`.env.production`) متجاهلة في git، وبصماتها اتطابقت قبل وبعد.
- `ops/mcp2/server.py` والسكربتات اللي بتشغّلها خدمات systemd من `/opt/AIOS` كانت مطابقة لـ main أصلًا.

## 3) ملف تشغيل واحد لكل الـ 40 خدمة

- `launch.current.compose.json` = `launch.clean-b00f5b31.compose.json`، وخدمة backend فيه من `launch.clean-0c1a2bf7.compose.json`. صلاحياته 600 لأن فيه قيم الـ env محلولة، والتعليمات في `LAUNCH-CURRENT-README.md` جنبه.
- `config-hash` اتطابق مع 37 حاوية من 40، ومنهم الـ 14 اللي لسه متعمّلين من ملفات compose القديمة (postgres وredis وnginx وcloudflared وollama وlivekit وzap وthree-d-converter). و`up --dry-run` من غير تنفيذ طلّع كل الخدمات الأساسية Running، يعني مفيش ولا حاوية هتتعمل من الأول.
- الـ 3 اللي مش مطابقين حاويات تهيئة واقفة (postgres-credential-reconciler وsecurity-tool-cache-init وbackup-asset-root-init). الفرق صورة `:local` القديمة قصاد `clean-b00f5b31` بس.

## 4) التنضيف (كل خطوة بموافقة المالك)

| الخطوة | التفاصيل | الرجوع |
|---|---|---|
| ملفات compose قديمة | 11 ملف `fr09-*` غير مستخدمين اتنقلوا لـ `archive-old-compose-20270102/` | نقلهم تاني |
| مؤقتات مراقبة قديمة | `aionex-fr25-g13-composite.timer` و`aionex-fr25-postrelease-stability.timer` اتوقفوا. كانوا متثبتين على حاويات G15/G16 (أكتوبر) وبيفشلوا كل ساعة (331 مرة). `aionex-ns12-observer` لسه شغال، ومبقاش في ولا وحدة failed | `systemctl enable --now` |
| ذاكرة بناء Docker | `builder prune -a`، ومجلد Docker نزل من 69% لـ 45% | — |
| volumes مش متوصلة | اتمسح 57. الـ 33 اللي فيهم بيانات postgres (تجارب استرجاع) اتأرشفوا واتأكد إنهم بيتقروا الأول، في `archive-orphan-pg-volumes-20270102/` (282 ميجا، root بس) | فك الأرشيف |
| صور قديمة | اتمسح 196 وسم. فضل: الصور الشغالة، وصور ما قبل النقل الـ 28 (BASELINE)، وكل `clean-*`، والصور الخارجية. مجلد Docker بقى 42% (فاضي 147 جيجا) | — |
| محاكي أندرويد | حاوية `aionex-emu` اتوقفت (شغالة من 39 يوم) | `docker start aionex-emu` |
| Docker معمل fr09 | `aionex-fr09-lab-dockerd` و`-containerd` اتوقفوا مع 4 حاويات اختبار، وكانوا disabled أصلًا. مجلد المعمل ما اتمسحش | `systemctl start` |
| worktrees في git | 98 worktree نضيف اتشالوا، و25 فيهم تعديلات اتسابوا. الـ 10 commits اللي مالهاش فرع اتحفظت تحت `refs/preserved/` | — |

بعد كل ده: 35 healthy، والمواقع التلاتة 200، والموديل والبوابة والـ MCP active.

## 5) T-31 اتقفل

صورة security-tools اللي شغالة (`clean-b00f5b31`) اتبنت من main بعد #1100. بصمة trivy وsyft وgrype وgitleaks وpd-httpx جوه `security-scan-worker` مطابقة لـ `expected_binary_sha256` في الـ locks على main (اتأكد 2027-01-02).
