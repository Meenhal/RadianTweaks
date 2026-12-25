# Radian is Apple silicon only.
TARGET := arm64-apple-macos27.0
HEADERS := $(shell find src/dylib -name '*.h')
SWIFT := $(shell find src/dylib -name '*.swift')
OBJC := $(shell find src/dylib -name '*.m')
CC := clang -target $(TARGET) -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Isrc/dylib -Ibuild
LINK := swiftc -target $(TARGET) -emit-library -framework AppKit -framework QuartzCore -Xlinker -install_name -Xlinker @rpath/RadianTweaks.dylib

all: build/radiantweaks build/RadianTweaks.dylib

build/RadianTweaks.dylib: build/swift.o $(OBJC:%.m=build/%.o)
	$(LINK) -o $@ $^

# Also writes the header the Objective-C files use to reach the Swift ones.
build/swift.o: $(SWIFT) $(HEADERS) Makefile
	@mkdir -p build
	swiftc -target $(TARGET) -swift-version 5 -O -wmo -parse-as-library -module-name RadianTweaks -import-objc-header src/dylib/Core/RT.h \
		-emit-objc-header-path build/RadianTweaks-Swift.h -emit-module-path build/RadianTweaks.swiftmodule -emit-object -o $@ $(SWIFT)

build/%.o: %.m build/swift.o
	@mkdir -p $(@D)
	$(CC) -O2 -c -o $@ $<

build/radiantweaks: src/cli/main.swift Makefile
	@mkdir -p build
	swiftc -target $(TARGET) -O -o $@ $<

install: all
	build/radiantweaks install

uninstall: build/radiantweaks
	build/radiantweaks uninstall

clean:
	rm -rf build

# The add-on plus dev/Inspect.m, put into the test copy that dev/prepare makes.
dev: all $(OBJC:%.m=build/dev/%.o) build/dev/dev/Inspect.o
	@test -d build/dev/support || dev/prepare
	$(LINK) -o build/dev/support/.new build/swift.o $(filter build/dev/%.o,$^)
	mv -f build/dev/support/.new build/dev/support/RadianTweaks.dylib

build/dev/%.o: %.m build/swift.o
	@mkdir -p $(@D)
	$(CC) -DRT_DEV -O1 -g -c -o $@ $<

.PHONY: all install uninstall clean dev
