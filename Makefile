.PHONY: build test bundle run clean

build:
	swift build

# swift-testing 的宏插件路径随工具链位置不同，从当前开发目录（CLT 或 Xcode）推导
DEVELOPER_DIR := $(shell xcode-select -p 2>/dev/null)
TESTING_PLUGIN := $(wildcard $(DEVELOPER_DIR)/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib)

test:
	swift test $(if $(TESTING_PLUGIN),-Xswiftc -load-plugin-library -Xswiftc $(TESTING_PLUGIN),)

bundle:
	./build-app.sh

run: bundle
	open L-Grid.app

clean:
	rm -rf .build build L-Grid.app L-Grid-source.tar.gz
