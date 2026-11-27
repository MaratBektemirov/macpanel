APP := dist/MacPanel.app
SOURCES := $(shell find Sources Package.swift Info.plist -type f)

.PHONY: all clean

all: $(APP)

$(APP): $(SOURCES)
	swift build -c release
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS
	cp .build/release/MacPanel $(APP)/Contents/MacOS/MacPanel
	cp .build/release/FanHelper $(APP)/Contents/MacOS/macpanel-fanhelper
	cp Info.plist $(APP)/Contents/Info.plist
	codesign --force --sign - $(APP)/Contents/MacOS/macpanel-fanhelper
	codesign --force --sign - $(APP)

clean:
	rm -rf dist .build
