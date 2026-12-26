#!/usr/bin/env bash

fetch_emulator() {
  if [[ -e $VSETUP_SRC/qemu/.git && -e $VSETUP_SRC/qemu/util/mlib/.git &&
        -e $VSETUP_SRC/reims-vgpu/.git && -e $VSETUP_SRC/metal2vulkan/.git ]] &&
      git -C "$VSETUP_SRC" diff-files --quiet --ignore-submodules=dirty -- qemu reims-vgpu metal2vulkan &&
      git -C "$VSETUP_SRC/qemu" diff-files --quiet --ignore-submodules=dirty -- util/mlib; then
    return 0
  fi
  git -C "$VSETUP_SRC" submodule update --init --jobs 3 --depth 1 qemu reims-vgpu metal2vulkan
  git -C "$VSETUP_SRC/qemu" submodule update --init --depth 1 util/mlib
}

build_emulator() (
  cd "${VSETUP_SRC:?}" || exit
  local src=$PWD
  local profile=${VPHONE_BUILD_PROFILE:-release} build_dir="$PWD/qemu/build"
  local linker=${VPHONE_LINKER:-auto} jobs=${VPHONE_BUILD_JOBS:-}
  local target="$PWD/reims-vgpu/target" opt
  local -a opts=() parallel=()
  case "$profile" in
    release) ;;
    dev)
      build_dir="$PWD/.build/qemu-dev"
      export CARGO_PROFILE_DEV_DEBUG=0
      opts+=(--disable-debug-info -Doptimization=1 --disable-tools --disable-install-blobs
        --without-default-devices --with-devices-aarch64=../../../../setup/vphone)
      ;;
    *) die "VPHONE_BUILD_PROFILE must be release or dev" ;;
  esac
  if [[ -n $jobs ]]; then
    [[ $jobs =~ ^[1-9][0-9]*$ ]] || die "VPHONE_BUILD_JOBS must be a positive integer"
    export CARGO_BUILD_JOBS=$jobs
    parallel=(-j "$jobs")
  fi
  case "$linker" in
    auto)
      if [[ $(uname -m) == x86_64 && $VPHONE_LTO != 1 && ${LDFLAGS:-} != *-fuse-ld=* ]] && have ld.lld; then
        opts+=(--extra-ldflags=-fuse-ld=lld)
      fi
      ;;
    default) ;;
    lld|mold|bfd) opts+=("--extra-ldflags=-fuse-ld=$linker") ;;
    *) die "VPHONE_LINKER must be auto, default, lld, mold or bfd" ;;
  esac
  if [ "${VPHONE_CCACHE:-0}" = 1 ]; then
    have ccache || die "VPHONE_CCACHE=1 requires ccache"
    opts+=("--cc=ccache ${CC:-cc}")
  fi
  while IFS= read -r -d '' opt; do
    opts+=("$opt")
  done < <(qemu_opt_args)

  log "Building reims-vgpu and metal2vulkan ($profile)"
  (
    cd reims-vgpu || exit
    if [ "$VPHONE_NATIVE_OPT" = 1 ] && [[ " ${RUSTFLAGS:-} " != *"target-cpu="* ]]; then
      export RUSTFLAGS="${RUSTFLAGS:+${RUSTFLAGS} }-C target-cpu=native"
    fi
    CARGO_TARGET_DIR="$target" cargo xtask dist --static-only --profile "$profile" --out "$target/dist-$profile"
  )
  local dist="$target/dist-$profile" stamp="$build_dir/.vphone-build-flags"
  local archive="$dist/lib/libreims_vgpu.a" linked="$build_dir/.vphone-linked"
  local want have_stamp="" identity
  export PKG_CONFIG_PATH="$dist/lib/pkgconfig"
  opts+=(--target-list=aarch64-softmmu --enable-pvg --enable-lzfse --enable-slirp
    --enable-libssh --enable-zstd --enable-nettle --enable-gnutls --enable-gtk --enable-sdl
    --disable-werror --disable-qom-cast-debug)
  want=$(printf '%s\n' "${opts[@]}" "${CC:-}" "${CFLAGS:-}" "${LDFLAGS:-}"
    sha256sum "$dist/include/reims_vgpu.h" "$PKG_CONFIG_PATH/reims-vgpu.pc")
  log "Building QEMU ($profile)"
  if [ -f "$stamp" ]; then have_stamp=$(<"$stamp"); fi
  if [ ! -f "$build_dir/build.ninja" ] || [ ! -f "$build_dir/config.status" ] || [ "$want" != "$have_stamp" ]; then
    rm -rf "$build_dir"
    mkdir -p "$build_dir"
    (cd "$build_dir" && "$src/qemu/configure" "${opts[@]}")
    printf '%s\n' "$want" > "$stamp"
  fi
  identity=$(stat -Lc '%d:%i:%s:%z' "$archive")
  if [ ! -f "$linked" ] || [ "$identity" != "$(<"$linked")" ]; then
    rm -f "$build_dir/qemu-system-aarch64"
  fi
  ninja -C "$build_dir" "${parallel[@]}" qemu-system-aarch64
  printf '%s\n' "$identity" > "$linked"
  log "Built $build_dir/qemu-system-aarch64"
)
