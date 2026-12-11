PREFERENCES_DIR := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))

include $(THEOS)/makefiles/common.mk

ARCHS = arm64 arm64e

_THEOS_TARGET_LDFLAGS := $(filter-out -multiply_defined suppress,$(_THEOS_TARGET_LDFLAGS))

BUNDLE_NAME = GraviboardPrefs
GraviboardPrefs_FILES = RootListController.m GravityTestController.m ../Core/PhysicsWorld.c ../Core/GravityConfig.c
GraviboardPrefs_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore CoreMotion
GraviboardPrefs_PRIVATE_FRAMEWORKS = Preferences
GraviboardPrefs_INSTALL_PATH = /Library/PreferenceBundles
GraviboardPrefs_CFLAGS = -O3 -fobjc-arc -fno-autolink -Wall -Wextra -Werror \
    -fmodules-cache-path=$(abspath $(THEOS_PROJECT_DIR)/build/ModuleCache)
GraviboardPrefs_USE_MODULES = 0
GraviboardPrefs_LDFLAGS = -F$(PREFERENCES_DIR)/../stubs

include $(THEOS_MAKE_PATH)/bundle.mk
