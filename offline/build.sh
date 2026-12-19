set -eu
cd "$(dirname "$0")"

cmake -S . -B build -G Ninja \
    -DLLAMA_DIR="$1" \
    -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK_HOME/build/cmake/android.toolchain.cmake" \
    -DANDROID_ABI=arm64-v8a \
    -DANDROID_PLATFORM=android-24 \
    -DCMAKE_BUILD_TYPE=Release \
    -DANDROID_STL=c++_static

cmake --build build --target qwen -j4

dest=../android/app/src/main/jniLibs/arm64-v8a
mkdir -p "$dest"
"$ANDROID_NDK_HOME"/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip \
    -o "$dest/libqwen.so" build/libqwen.so
