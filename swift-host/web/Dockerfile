FROM swift:6.4.4-noble@sha256:bebbd782deedca01bba833c13bc9c59fdedfe021d6ef297d257e2ea316998a64
RUN apt-get update && apt-get install -y --no-install-recommends git pkg-config libcairo2-dev libharfbuzz-dev fontconfig fonts-dejavu-core fonts-droid-fallback fonts-noto-color-emoji librsvg2-bin poppler-utils && rm -rf /var/lib/apt/lists/* && fc-cache -f
