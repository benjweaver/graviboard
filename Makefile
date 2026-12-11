THEOS ?= $(if $(wildcard $(CURDIR)/.theos/makefiles/common.mk),$(CURDIR)/.theos,$(HOME)/theos)
export THEOS
# Xcode's bundled make is older than 4; callers can still pass -j explicitly.
# This also avoids Theos's sandbox-denied sysctl probe for its optional notice.
THEOS_IGNORE_PARALLEL_BUILDING_NOTICE = 1
export THEOS_IGNORE_PARALLEL_BUILDING_NOTICE

THEOS_PACKAGE_SCHEME ?= rootless
TARGET = iphone:clang:latest:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

# Theos still adds this obsolete ld64 option; modern Xcode warns on every link.
_THEOS_TARGET_LDFLAGS := $(filter-out -multiply_defined suppress,$(_THEOS_TARGET_LDFLAGS))

SUBPROJECTS = Tweak Preferences

include $(THEOS_MAKE_PATH)/aggregate.mk
