#!/usr/bin/env bash
# Builds standalone ffmpeg/ffprobe executables for Android (with libx264) and
# places them into android/app/src/main/jniLibs/<abi>/ as libvcffmpeg.so and
# libvcffprobe.so so Gradle packages them as native libraries. At runtime the
# app executes them from applicationInfo.nativeLibraryDir. The custom names
# avoid colliding with youtubedl-android's libffmpeg.so/libffprobe.so.
#
# Usage (Linux, WSL or a Linux container):
#   ANDROID_NDK_HOME=/path/to/android-ndk-r26d tools/build_android_ffmpeg.sh
#
# Environment:
#   ANDROID_NDK_HOME  Android NDK r26+ root (required, Linux host toolchain)
#   ANDROID_API       minimum Android API level (default: 24)
#   ABIS              ABIs to build (default: "x86_64 arm64-v8a")
#   WORK_DIR          cache/build folder (default: .android_ffmpeg_build in repo)
#   FFMPEG_VERSION    FFmpeg release (default: 8.1.4)
#   X264_ARCHIVE_URL  x264 source archive (default: videolan master tarball)
#   DAV1D_VERSION     dav1d source version (default: 1.5.1)
#   DAV1D_ARCHIVE_URL dav1d source archive
#   OUT_DIR           output jniLibs directory (default: android/app/src/main/jniLibs)
#
# Build dependencies: make, gcc/g++, nasm (x86_64), bzip2, xz-utils, curl, tar,
# meson, ninja-build, pkg-config. On Ubuntu/Debian:
#   sudo apt-get install -y build-essential nasm bzip2 xz-utils curl pkg-config meson ninja-build

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NDK="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
if [ -z "$NDK" ] || [ ! -d "$NDK" ]; then
    echo "ANDROID_NDK_HOME is not set or does not point to an Android NDK (Linux toolchain)." >&2
    exit 1
fi
NDK="$(cd "$NDK" && pwd)"
API="${ANDROID_API:-24}"
ABIS="${ABIS:-x86_64 arm64-v8a}"
WORK_DIR="${WORK_DIR:-$ROOT/.android_ffmpeg_build}"
OUT_DIR="${OUT_DIR:-$ROOT/android/app/src/main/jniLibs}"
FFMPEG_VERSION="${FFMPEG_VERSION:-8.1.4}"
X264_ARCHIVE_URL="${X264_ARCHIVE_URL:-https://code.videolan.org/videolan/x264/-/archive/master/x264-master.tar.bz2}"
DAV1D_VERSION="${DAV1D_VERSION:-1.5.1}"
DAV1D_ARCHIVE_URL="${DAV1D_ARCHIVE_URL:-https://code.videolan.org/videolan/dav1d/-/archive/$DAV1D_VERSION/dav1d-$DAV1D_VERSION.tar.bz2}"

HOST_TAG="linux-x86_64"
TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/$HOST_TAG"
SYSROOT="$TOOLCHAIN/sysroot"
if [ ! -d "$TOOLCHAIN/bin" ] || [ ! -d "$SYSROOT" ]; then
    echo "Linux LLVM toolchain not found under $TOOLCHAIN" >&2
    exit 1
fi

mkdir -p "$WORK_DIR" "$OUT_DIR"
FFMPEG_SRC="$WORK_DIR/ffmpeg-$FFMPEG_VERSION"
X264_SRC="$WORK_DIR/x264-master"
DAV1D_SRC="$WORK_DIR/dav1d-$DAV1D_VERSION"

if [ ! -d "$FFMPEG_SRC" ]; then
    if [ ! -f "$WORK_DIR/ffmpeg-$FFMPEG_VERSION.tar.xz" ]; then
        echo "Downloading FFmpeg $FFMPEG_VERSION..."
        curl -fL --retry 3 -o "$WORK_DIR/ffmpeg-$FFMPEG_VERSION.tar.xz" \
            "https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz"
    fi
    tar -xf "$WORK_DIR/ffmpeg-$FFMPEG_VERSION.tar.xz" -C "$WORK_DIR"
fi
if [ ! -d "$X264_SRC" ]; then
    if [ ! -f "$WORK_DIR/x264-master.tar.bz2" ]; then
        echo "Downloading x264 master..."
        curl -fL --retry 3 -o "$WORK_DIR/x264-master.tar.bz2" "$X264_ARCHIVE_URL"
    fi
    tar -xjf "$WORK_DIR/x264-master.tar.bz2" -C "$WORK_DIR"
fi
if [ ! -d "$DAV1D_SRC" ]; then
    if [ ! -f "$WORK_DIR/dav1d-$DAV1D_VERSION.tar.bz2" ]; then
        echo "Downloading dav1d $DAV1D_VERSION..."
        curl -fL --retry 3 -o "$WORK_DIR/dav1d-$DAV1D_VERSION.tar.bz2" "$DAV1D_ARCHIVE_URL"
    fi
    tar -xjf "$WORK_DIR/dav1d-$DAV1D_VERSION.tar.bz2" -C "$WORK_DIR"
fi

for ABI in $ABIS; do
    case "$ABI" in
        x86_64)
            FF_ARCH="x86_64"
            FF_CPU="x86-64"
            HOST="x86_64-linux-android"
            ;;
        arm64-v8a)
            FF_ARCH="aarch64"
            FF_CPU="armv8-a"
            HOST="aarch64-linux-android"
            ;;
        *)
            echo "Unsupported ABI: $ABI" >&2
            exit 1
            ;;
    esac

    PREFIX="$WORK_DIR/prefix-$ABI"
    rm -rf "$PREFIX"
    mkdir -p "$PREFIX"

    export CC="$TOOLCHAIN/bin/${HOST}${API}-clang"
    export CXX="$TOOLCHAIN/bin/${HOST}${API}-clang++"
    export AR="$TOOLCHAIN/bin/llvm-ar"
    export RANLIB="$TOOLCHAIN/bin/llvm-ranlib"
    export STRIP="$TOOLCHAIN/bin/llvm-strip"
    export NM="$TOOLCHAIN/bin/llvm-nm"
    export AS="$CC"
    if [ ! -x "$CC" ]; then
        echo "Compiler not found: $CC" >&2
        exit 1
    fi

    echo "=== [$ABI] building x264 ==="
    rm -rf "$WORK_DIR/x264-build-$ABI"
    cp -a "$X264_SRC" "$WORK_DIR/x264-build-$ABI"
    (
        cd "$WORK_DIR/x264-build-$ABI"
        ./configure \
            --prefix="$PREFIX/x264" \
            --host="$HOST" \
            --sysroot="$SYSROOT" \
            --enable-static \
            --enable-pic \
            --disable-cli \
            --disable-opencl \
            --disable-asm \
            --bit-depth=8 \
            --extra-cflags="-O2 -fPIC -D__ANDROID_API__=$API" \
            --extra-ldflags="-L$SYSROOT/usr/lib/$HOST/$API"
        make -j"$(nproc)"
        make install
    )

    echo "=== [$ABI] building dav1d (software AV1 decoder) ==="
    rm -rf "$WORK_DIR/dav1d-build-$ABI"
    cat > "$WORK_DIR/dav1d-cross-$ABI.txt" <<EOF
[binaries]
c = '$CC'
cpp = '$CXX'
ar = '$AR'
strip = '$STRIP'
pkgconfig = 'pkg-config'

[host_machine]
system = 'android'
cpu_family = '$FF_ARCH'
cpu = '$FF_ARCH'
endian = 'little'

[properties]
sys_root = '$SYSROOT'
EOF
    meson setup "$WORK_DIR/dav1d-build-$ABI" "$DAV1D_SRC" \
        --cross-file "$WORK_DIR/dav1d-cross-$ABI.txt" \
        --prefix="$PREFIX/dav1d" \
        --buildtype=release \
        --default-library=static \
        -Denable_tools=false \
        -Denable_tests=false \
        -Denable_examples=false \
        -Denable_asm=true \
        -Denable_docs=false
    ninja -C "$WORK_DIR/dav1d-build-$ABI"
    ninja -C "$WORK_DIR/dav1d-build-$ABI" install

    echo "=== [$ABI] building ffmpeg + ffprobe ==="
    rm -rf "$WORK_DIR/ffmpeg-build-$ABI"
    mkdir -p "$WORK_DIR/ffmpeg-build-$ABI"
    (
        cd "$WORK_DIR/ffmpeg-build-$ABI"
        PKG_CONFIG_PATH="$PREFIX/x264/lib/pkgconfig:$PREFIX/dav1d/lib/pkgconfig" \
        "$FFMPEG_SRC/configure" \
            --prefix="$PREFIX/ffmpeg" \
            --target-os=android \
            --arch="$FF_ARCH" \
            --cpu="$FF_CPU" \
            --enable-cross-compile \
            --cc="$CC" \
            --cxx="$CXX" \
            --ar="$AR" \
            --ranlib="$RANLIB" \
            --strip="$STRIP" \
            --nm="$NM" \
            --sysroot="$SYSROOT" \
            --pkg-config="$(command -v pkg-config)" \
            --pkg-config-flags="--static" \
            --extra-cflags="-O2 -fPIC -I$PREFIX/x264/include -I$PREFIX/dav1d/include" \
            --extra-ldflags="-L$PREFIX/x264/lib -L$PREFIX/dav1d/lib" \
            --enable-static \
            --disable-shared \
            --disable-x86asm \
            --disable-everything \
            --disable-autodetect \
            --disable-network \
            --disable-debug \
            --enable-small \
            --enable-gpl \
            --enable-libx264 \
            --enable-libdav1d \
            --enable-protocol=file,pipe \
            --enable-demuxer=mov,matroska,avi,mpegts,flv,ogg,mp3,wav,aac,flac,mjpeg,image2 \
            --enable-muxer=mp4,mov,null,image2,image2pipe,mjpeg \
            --enable-decoder=h264,hevc,libdav1d,vp8,vp9,mpeg4,mpeg2video,mjpeg,aac,mp3,opus,vorbis,flac,ac3,eac3,pcm_s16le,pcm_s24le,pcm_f32le \
            --enable-encoder=libx264,aac,mjpeg \
            --enable-parser=h264,hevc,av1,vp8,vp9,mpeg4video,mpegvideo,mjpeg,aac,aac_latm,mpegaudio,opus,vorbis,flac,ac3 \
            --enable-bsf=aac_adtstoasc,h264_mp4toannexb,hevc_mp4toannexb,extract_extradata \
            --enable-filter=scale,crop,fps,format,pad,null,setsar,setpts,aresample,aformat,anull,trim,atrim,volume,amix,volumedetect,split,overlay,gblur,eq,color,gradients \
            --disable-doc \
            --disable-htmlpages \
            --disable-manpages \
            --disable-podpages \
            --disable-txtpages \
            --disable-ffplay
        make -j"$(nproc)"
        make install
    )

    mkdir -p "$OUT_DIR/$ABI"
    cp -f "$PREFIX/ffmpeg/bin/ffmpeg" "$OUT_DIR/$ABI/libvcffmpeg.so"
    cp -f "$PREFIX/ffmpeg/bin/ffprobe" "$OUT_DIR/$ABI/libvcffprobe.so"
    chmod 755 "$OUT_DIR/$ABI/libvcffmpeg.so" "$OUT_DIR/$ABI/libvcffprobe.so"
    "$STRIP" --strip-all "$OUT_DIR/$ABI/libvcffmpeg.so" "$OUT_DIR/$ABI/libvcffprobe.so"
    echo "=== [$ABI] done ==="
    ls -lh "$OUT_DIR/$ABI/libvcffmpeg.so" "$OUT_DIR/$ABI/libvcffprobe.so"
done

echo "Android FFmpeg executables written to $OUT_DIR"
