# Mobile delivery assets

- The native app itself lives in `app/` (Flutter, one code base for Android and iOS). The old WebView wrappers in `mobile/` were removed in N-11.
- `well-known/assetlinks.json` contains the actual Android release certificate fingerprint for package `net.vipe.aionex`.
- `well-known/apple-app-site-association` is generated from the real Team ID (`5H3WDGA573`, the same Apple team as the owner's other apps) and is served by the P-11 static site. The `.example` stays as the template.

The Android declaration is also shipped from `vip-frontend/public/.well-known/assetlinks.json` so verified App Links become active when the v1.4.0 portal package is deployed to `ai.vip-e.net`.

## iOS Universal Links activation

The internal activation path is complete and fail-closed. Once the real Apple Developer Team ID is available, generate the production AASA document with:

```bash
python3 scripts/mobile/generate_apple_association.py \
  --team-id 5H3WDGA573 \
  --bundle-id net.vipe.aionex \
  --output deploy/mobile/well-known/apple-app-site-association
```

The generator rejects placeholders and invalid Team IDs. Do not publish an AASA document until the real signing Team ID is supplied and the signed iOS artifact uses the same bundle ID.
