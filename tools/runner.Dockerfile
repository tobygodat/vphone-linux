FROM ubuntu:26.04
ADD --checksum=sha256:27db5fa34d50d208b58cc94317b573065329740bb98d0e12b7947b06a9d02a4e \
    https://snapshot.ubuntu.com/ubuntu/20261201T000000Z/pool/main/m/mesa/mesa-vulkan-drivers_26.0.8-1ubuntu0.3_amd64.deb /tmp/lvp.deb
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    python3 procps qemu-utils zstd /tmp/lvp.deb vulkan-tools libpixman-1-0 liblzfse1 libslirp0 \
    libssh-4 libgtk-3-0t64 libsdl2-2.0-0 libsndio7.0 libfdt1 libxss1 libusb-1.0-0 libseccomp2 \
    && test "$(dpkg-query -W -f='${Version}' mesa-vulkan-drivers)" = 26.0.8-1ubuntu0.3 \
    && rm -rf /var/lib/apt/lists/* /tmp/lvp.deb
WORKDIR /opt/vphone
COPY vphone run-vphone.sh LICENSE ./
COPY tools/ ./tools/
COPY docs/ ./docs/
COPY examples/ ./examples/
COPY qemu/build/qemu-system-aarch64 ./qemu/build/
RUN if ldd qemu/build/qemu-system-aarch64 2>/dev/null | grep 'not found'; then exit 1; fi
ENV HOME=/tmp PYTHONDONTWRITEBYTECODE=1
USER 1000:1000
ENTRYPOINT ["/opt/vphone/vphone", "test"]
