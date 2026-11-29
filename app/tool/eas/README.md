# iPhone store build on Expo (EAS)

`ios-production.yml` is the EAS custom build for the Flutter app (N-11). EAS only reads
custom builds from `.eas/build/`, which the repository audit does not allow to be
tracked (any `build/` path counts as a generated artifact). So the build server copies this
file to `.eas/build/ios-production.yml` before every `eas build`
(`/var/lib/aionex-migration/n11-ios-eas/eas.sh`).

The App Store Connect API key, its ID and the issuer ID are not in `eas.json`. The server
passes them as `EXPO_ASC_API_KEY_PATH`, `EXPO_ASC_KEY_ID` and `EXPO_ASC_ISSUER_ID`, and the
key file stays in `/root/.config/aionex/asc/` (mode 600). The Firebase values come from the
secret Expo variable `AIONEX_IOS_DART_DEFINES`.
