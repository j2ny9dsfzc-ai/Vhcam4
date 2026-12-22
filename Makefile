THEOS_PACKAGE_SCHEME = rootless
TARGET := iphone:clang:latest:15.0
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = CustomVCam17

CustomVCam17_FILES = Tweak.x
CustomVCam17_CFLAGS = -fobjc-arc
CustomVCam17_FRAMEWORKS = UIKit AVFoundation CoreMedia CoreVideo Photos

include $(THEOS_MAKE_PATH)/tweak.mk
