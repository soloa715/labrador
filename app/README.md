# Labrador app

Flutter app for Android, Windows, macOS and Linux. Right now it is the Phase 0 connectivity spike screen.

Needs Flutter 3.50+ and Go on `PATH`: the `labrador_core` package builds the Go core for the target platform during `flutter build` / `flutter run`.

```sh
flutter run -d linux        # or windows, macos, an Android device
flutter test
../tools/e2e-linux.sh       # end-to-end against a fake lab
```
