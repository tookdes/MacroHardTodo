TARGET := iphone:clang:10.3:6.0
ARCHS := armv7
DEBUG := 0
FINALPACKAGE := 1
APPLICATION_NAME := MacroHardTodo
INSTALL_TARGET_PROCESSES := MacroHardTodo

include $(THEOS)/makefiles/common.mk

MacroHardTodo_FILES := $(wildcard MacroHardTodo/*.m) $(wildcard CoreC/*.c)
MacroHardTodo_FRAMEWORKS := UIKit Foundation CoreFoundation CoreGraphics CFNetwork SystemConfiguration MobileCoreServices QuartzCore AudioToolbox Security
MacroHardTodo_CFLAGS := -ICoreC -IMacroHardTodo -Wno-deprecated-declarations
MacroHardTodo_OBJCFLAGS := -fobjc-arc
MacroHardTodo_USE_MODULES := 0
MacroHardTodo_INSTALL_PATH := /Applications
MacroHardTodo_RESOURCE_DIRS := Resources

include $(THEOS_MAKE_PATH)/application.mk

.PHONY: check
check:
	sh scripts/test-ios-host.sh
