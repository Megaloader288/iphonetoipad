TARGET := iphone:clang:9.3:8.0
ARCHS = armv7 armv7s arm64
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = Fill43
Fill43_FILES = Tweak.x
Fill43_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/tweak.mk
