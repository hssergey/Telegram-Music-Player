Place libtdjson.so built for Android here, one directory per ABI, for example:

  jniLibs/arm64-v8a/libtdjson.so
  jniLibs/arm64-v8a/libssl_3.so
  jniLibs/arm64-v8a/libcrypto_3.so
  (and the same for armeabi-v7a / x86_64)

Build it with scripts/build_tdlib_android.sh (requires Android NDK).
Without the library the Android app still starts and shows the demo mode.
