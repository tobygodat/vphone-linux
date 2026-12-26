FROM swift:6.2.3-jammy@sha256:33c73fc133767cdaafde26f0f9967c96ab25ff77618b7df1eabf46140bf2b6e6 AS build
ADD --checksum=sha256:f30ec724d824ef43b5546e02ca06a8682dafab4b26a99fbb0e858c347e507a2c \
    https://download.swift.org/swift-6.2.3-release/static-sdk/swift-6.2.3-RELEASE/swift-6.2.3-RELEASE_static-linux-0.0.1.artifactbundle.tar.gz /sdk.tar.gz
RUN tar xf /sdk.tar.gz
WORKDIR /src
COPY Host.swift Views.swift examples/Market.swift ./
COPY --chmod=755 preview_macro.py ./
ARG REGRESSION=0
RUN --network=none bash -eu <<'BUILD'
if [[ $REGRESSION == 1 ]]; then
    grep -Fq 'delivery ? 6 : 0' Market.swift
    sed -i 's/delivery ? 6 : 0/delivery ? 9 : 0/' Market.swift
fi
mkdir /apps
for arch in aarch64 x86_64; do
    sdk=$(echo /*.artifactbundle/*/swift-linux-musl/musl-*.sdk/"$arch")
    flags=(-swift-version 6 -O -wmo -parse-as-library -target "$arch-swift-linux-musl"
           -sdk "$sdk" -resource-dir "$sdk/usr/lib/swift_static" -static-executable -static-stdlib
           -module-alias Glibc=Musl -load-plugin-executable "/src/preview_macro.py#VPhonePreviews")
    swiftc "${flags[@]}" -module-name SwiftUI -emit-object -emit-module \
        -emit-module-path SwiftUI.swiftmodule Host.swift Views.swift -o SwiftUI.o
    swiftc "${flags[@]}" -Xclang-linker -resource-dir="$sdk/usr/lib/swift/clang" \
        -Xlinker --strip-all -I . SwiftUI.o Market.swift -o "/apps/$arch"
done
BUILD

FROM scratch
COPY --from=build /apps/ /
