// The virtual display boots at 2x, leaving only 720 x 450 points for the calendar.
#include <CoreGraphics/CoreGraphics.h>
#include <string.h>
#include <sys/sysctl.h>

int main(void) {
    char model[256] = {0};
    size_t length = sizeof(model);
    if (sysctlbyname("hw.model", model, &length, NULL, 0) || strncmp(model, "VirtualMac", 10))
        return 1;

    CGDirectDisplayID display = CGMainDisplayID();
    const void *key = kCGDisplayShowDuplicateLowResolutionModes, *value = kCFBooleanTrue;
    CFDictionaryRef options = CFDictionaryCreate(NULL, &key, &value, 1, NULL, NULL);
    CFArrayRef modes = CGDisplayCopyAllDisplayModes(display, options);
    if (!modes) return 1;
    for (CFIndex i = 0; i < CFArrayGetCount(modes); i++) {
        CGDisplayModeRef mode = (CGDisplayModeRef)CFArrayGetValueAtIndex(modes, i);
        if (CGDisplayModeGetWidth(mode) != 1440 || CGDisplayModeGetHeight(mode) != 900 ||
            CGDisplayModeGetPixelWidth(mode) != 1440) continue;
        CGDisplayConfigRef config;
        if (CGBeginDisplayConfiguration(&config) ||
            CGConfigureDisplayWithDisplayMode(config, display, mode, NULL) ||
            CGCompleteDisplayConfiguration(config, kCGConfigureForSession)) return 1;
        return CGDisplayPixelsWide(display) != 1440;
    }
    return 1;
}
