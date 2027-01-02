# Phase 36: تحديث cross-spawn في قفل قالب مشاريع الـ 3D (2026-12-04)

## المشكلة
- فحص المكتبات (Dependency audit) وقع: `cross-spawn` 7.0.6 فيه ثغرتين حرجتين (GHSA-ghv9-86vm-4v8m وGHSA-m6qr-m48x-3xhh).
- النسخة دي موجودة في `src/aios/three_d_web/runtime-package-lock.json`، وده القفل اللي بيتنسخ جوه كل مشروع 3D بيتولّد للمستخدم.

## الإصلاح
- `cross-spawn` بقى 7.1.2 (نفس الاعتماديات: path-key وshebang-command وwhich، من غير أي تغيير تاني في القفل).
- نفس التحديث في `vip-frontend` و`gltf-tools`، ضمن PR `fix/deps-trivy-20261204`.
- اختبارات `tests/test_phase30c_3d_runtime_scaffold.py` ناجحة.

## اللي لسه
- مفيش.
