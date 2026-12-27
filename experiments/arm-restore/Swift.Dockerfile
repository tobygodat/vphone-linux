FROM swift:6.2.3-jammy@sha256:33c73fc133767cdaafde26f0f9967c96ab25ff77618b7df1eabf46140bf2b6e6 AS build
ADD --checksum=sha256:f30ec724d824ef43b5546e02ca06a8682dafab4b26a99fbb0e858c347e507a2c \
    https://download.swift.org/swift-6.2.3-release/static-sdk/swift-6.2.3-RELEASE/swift-6.2.3-RELEASE_static-linux-0.0.1.artifactbundle.tar.gz /sdk.tar.gz
RUN tar xf /sdk.tar.gz
WORKDIR /src
COPY *.swift no_responses.c compile ./
COPY --chmod=755 preview_macro.py ./
COPY Combine Combine
RUN --network=none bash compile host
RUN --network=none --mount=type=bind,source=app,target=/src/app bash compile app

FROM scratch
COPY --from=build /apps/ /
