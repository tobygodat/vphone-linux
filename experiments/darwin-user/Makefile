CLANG ?= clang
LD64 ?= $(shell command -v ld64.lld-18 || echo ld64.lld)
SWIFTC ?= swiftc
LD_MACH = $(LD64) -arch arm64 -platform_version ios 18.0 18.0 -e _start -dead_strip
MACH = $(CLANG) -target arm64-apple-ios18.0
EMBEDDED = $(SWIFTC) -target arm64-apple-ios18.0 -enable-experimental-feature Embedded -parse-as-library -wmo -O
GUESTS = build/start build/compute build/hold

.PHONY: check check-swift demo bench bench-swift clean force
.DELETE_ON_ERROR:

check: build/runner $(GUESTS) $(addsuffix .elf,$(GUESTS))
	python3 verify.py

check-swift: demo
	python3 -B verify_swift.py

demo: build/runner build/checkout build/native
	./run-native
	./run-checkout

bench: check
	python3 -B bench.py

bench-swift: check demo build/native-hold build/checkout-hold
	python3 -B bench.py --swift

build:
	mkdir -p $@

build/runner: runner.c force | build
	$(CC) -std=c11 -Wall -Wextra -Werror -O2 $< -lunicorn -o $@
	@sha256sum runner.c $@ > $@.sha256

build/native-hold build/checkout-hold: CPPFLAGS += -DHOLD

build/native build/native-hold: Checkout.swift Checks.swift main.swift force | build
	$(SWIFTC) -O $(CPPFLAGS) $(filter %.swift,$^) -o $@
	@sha256sum $(filter %.swift,$^) Makefile $@ > $@.sha256

build/checkout.o: Checkout.swift Checks.swift force | build
	$(EMBEDDED) -c $(filter %.swift,$^) -o $@

build/checkout build/checkout-hold: guest.S build/checkout.o | build
	$(MACH) -DCHECKOUT $(CPPFLAGS) -c $< -o $@-entry.o
	$(LD_MACH) $@-entry.o build/checkout.o -o $@
	@sha256sum Checkout.swift Checks.swift guest.S Makefile $@ > $@.sha256

build/rule-native: Rule.swift RuleMain.swift | build
	$(SWIFTC) -parse-as-library -O $^ -o $@

build/rule: Rule.swift RuleMain.swift guest.S | build
	$(EMBEDDED) -c $(filter %.swift,$^) -o $@.o
	$(MACH) -DRULE -c guest.S -o $@-entry.o
	$(LD_MACH) $@-entry.o $@.o -o $@

build/compute build/compute.elf: CPPFLAGS += -DCOMPUTE
build/hold build/hold.elf: CPPFLAGS += -DHOLD

$(GUESTS): guest.S | build
	$(MACH) $(CPPFLAGS) -c $< -o $@.o
	$(LD_MACH) $@.o -o $@

build/%.elf: guest.S | build
	$(CLANG) -target aarch64-linux-gnu $(CPPFLAGS) -fuse-ld=lld -nostdlib -static $< -o $@

clean:
	rm -rf build
