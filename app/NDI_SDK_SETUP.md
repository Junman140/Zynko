# Local NDI SDK setup

Zynko uses Standard NDI SDK 6.3.2.0 for mobile sending and Linux hub receive development. The vendor SDK files are local build inputs and are ignored by Git; do not add the proprietary libraries to source control.

Stage the SDK files under `app/third_party/ndi/` with this layout:

```text
app/third_party/ndi/
├── android/
│   ├── include/Processing.NDI.*.h
│   ├── lib/<abi>/libndi.so
│   └── licenses/libndi_licenses.txt
├── apple/
│   ├── include/Processing.NDI.*.h
│   ├── lib/iOS/libndi_ios.a
│   └── licenses/libndi_licenses.txt
└── linux/NDI SDK for Linux/
    ├── include/Processing.NDI.*.h
    ├── lib/x86_64-linux-gnu/libndi.so
    └── licenses/libndi_licenses.txt
```

The Android Gradle build also accepts `NDI_ANDROID_SDK_ROOT` or the `ndiAndroidSdkRoot` Gradle property as an alternate Android SDK root. The iOS Xcode project expects the staged Apple paths above. The Rust receiver loads Linux `libndi.so` from `NDI_LIB_PATH`, `NDI_SDK_ROOT`, or the repository's staged Linux SDK path.

The Linux hub receive prototype is currently Linux-only. Only Full NDI is supported. NDI HX requires the Advanced SDK and remains disabled. Keep the SDK license and third-party license notices bundled with the app; the app provides the required `https://ndi.video/` link and Vizrt NDI AB trademark attribution beside the NDI controls.
