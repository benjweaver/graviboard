include $(THEOS)/makefiles/common.mk

_THEOS_TARGET_LDFLAGS := $(filter-out -multiply_defined suppress,$(_THEOS_TARGET_LDFLAGS))

TWEAK_NAME = Graviboard
Graviboard_FILES = Tweak.xm GBPhysicsController.m ../Core/PhysicsWorld.c ../Core/ShakeDetector.c ../Core/GravityConfig.c
Graviboard_CFLAGS = -O3 -fobjc-arc -fno-autolink -Wall -Wextra -Werror \
    -fmodules-cache-path=$(abspath $(THEOS_PROJECT_DIR)/build/ModuleCache)
Graviboard_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore CoreMotion

include $(THEOS_MAKE_PATH)/tweak.mk
