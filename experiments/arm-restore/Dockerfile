FROM debian:trixie-slim
RUN dpkg --add-architecture arm64 && apt-get -qq update && \
    apt-get install -y --no-install-recommends ca-certificates gcc-aarch64-linux-gnu \
    libc6-dev-arm64-cross cpio python3 zstd build-essential meson ninja-build \
    pkg-config libglib2.0-dev libfdt-dev libpixman-1-dev libtasn1-6-dev zlib1g-dev git && \
    pkg=$(apt-cache depends linux-image-cloud-arm64:arm64 | grep -o 'linux-image-[0-9][^ ]*' | head -1) && \
    cd /tmp && apt-get download "$pkg" && dpkg-deb -x linux-image*.deb extracted && \
    mv extracted/boot/vmlinuz-* /Image && rm -rf extracted linux-image*.deb /var/lib/apt/lists/*
WORKDIR /src
RUN git init && git fetch --depth 1 https://github.com/tobygodat/qemu-vphone.git \
    5e2077710e9aaaaf2aa273e8f4cab1a08e594ab9 && git checkout FETCH_HEAD && \
    git submodule update --init --depth 1 util/mlib
WORKDIR /src/build
RUN printf 'CONFIG_ARM_VIRT=y\nCONFIG_VIRTIO_PCI=y\nCONFIG_VIRTIO_SERIAL=y\nCONFIG_PXB=y\nCONFIG_PCIE_PORT=y\nCONFIG_CXL=y\nCONFIG_CXL_MEM_DEVICE=y\n' \
    > ../configs/devices/aarch64-softmmu/virt.mak && \
    ../configure --target-list=aarch64-softmmu --with-devices-aarch64=virt \
    --without-default-devices --without-default-features --enable-tcg --enable-fdt=system \
    --enable-pixman --disable-werror --disable-qom-cast-debug --disable-debug-info && \
    ninja -j4 qemu-system-aarch64 && ./qemu-system-aarch64 -machine help
ENV PATH=/src/build:$PATH
USER 1000
WORKDIR /tmp
