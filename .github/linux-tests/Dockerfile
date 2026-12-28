# The tools the Linux tests use. The Swift image has x86-64 and Arm64 builds under this digest.
FROM swift:6.4.4-noble@sha256:bebbd782deedca01bba833c13bc9c59fdedfe021d6ef297d257e2ea316998a64
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl docker-buildx docker.io file fontconfig fonts-dejavu-core gcc git iproute2 libcurl4-openssl-dev librsvg2-bin \
    openssh-client procps python3 python3-pil python3-pip python3-yaml qemu-system-arm qemu-utils ripgrep shellcheck sudo \
    util-linux xz-utils zstd && rm -rf /var/lib/apt/lists/*
ENV PLAYWRIGHT_BROWSERS_PATH=/opt/pw
RUN pip install --break-system-packages --no-cache-dir playwright==1.66.1 && playwright install --with-deps chromium && \
    ln -s "$(find /opt/pw -name chrome -type f | head -1)" /usr/local/bin/chromium && chmod -R a+rX /opt/pw && \
    rm -rf /var/lib/apt/lists/*
ARG USER_ID=1001
RUN echo "tests:x:$USER_ID:$USER_ID::/tmp:/bin/bash" >> /etc/passwd
