#import "UIKit/UIKit.h"
#include <sys/sysctl.h>
@interface UIWindow (Fill43)
- (void)applyFill43;
@end

#define DOM CFSTR("com.navy.fill43")

static BOOL gEnabled = YES, gOnlyCompat = YES;
static int gSize = 0;      // 0 = 4:3, 1 = custom
static int gDisplay = 0;   // 0 = Resize, 1 = Scale to Fit, 2 = Stretch to Scale
static CGFloat gResScale = 1.0;
static CGFloat gW = 768.0, gH = 1024.0;

static id pref(NSString *k) {
    return (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)k, DOM);
}

static void loadPrefs(void) {
    CFPreferencesAppSynchronize(DOM);
    id e = pref(@"enabled");    gEnabled    = e ? [e boolValue] : YES;
    id o = pref(@"onlyCompat"); gOnlyCompat = o ? [o boolValue] : YES;
    id s = pref(@"mode");       gSize       = s ? [s intValue] : 0;
    id d = pref(@"display");    gDisplay    = d ? [d intValue] : 0;
    id r = pref(@"resIndex");
    static const CGFloat scales[] = {0.5, 0.75, 1.0, 1.5, 2.0};
    int ri = r ? [r intValue] : 2;
    gResScale = (ri >= 0 && ri < 5) ? scales[ri] : 1.0;
    id w = pref(@"width"), h = pref(@"height");
    CGFloat cw = w ? [w doubleValue] : 0, ch = h ? [h doubleValue] : 0;
    if (gSize == 1 && cw > 0 && ch > 0) { gW = cw; gH = ch; }
    else { gW = 768.0; gH = 1024.0; }
}

static void prefsChanged(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef u) {
    loadPrefs();
}

static BOOL shouldApply(void) {
    static BOOL isPad, compat; static dispatch_once_t once;
    dispatch_once(&once, ^{
        { char m[32] = {0}; size_t l = sizeof(m); sysctlbyname("hw.machine", m, &l, NULL, 0); isPad = strncmp(m, "iPad", 4) == 0; }
        NSArray *fam = [NSBundle.mainBundle objectForInfoDictionaryKey:@"UIDeviceFamily"];
        compat = fam.count && [fam containsObject:@1] && ![fam containsObject:@2];
    });
    return gEnabled && isPad && (!gOnlyCompat || compat);
}

static CGRect target(CGRect orig) {
    BOOL land = orig.size.width > orig.size.height;
    return CGRectMake(0, 0, land ? gH : gW, land ? gW : gH);
}

// Resize mode changes what the app thinks the screen is.
static BOOL resizeMode(void) { return shouldApply() && gDisplay == 0; }

%hook UIScreen
- (CGRect)bounds {
    CGRect r = %orig;
    return (resizeMode() && self == UIScreen.mainScreen) ? target(r) : r;
}
- (CGRect)applicationFrame {
    CGRect r = %orig;
    return resizeMode() ? target(r) : r;
}
- (CGFloat)scale {
    CGFloat s = %orig;
    return (shouldApply() && self == UIScreen.mainScreen) ? s * gResScale : s;
}
- (CGFloat)nativeScale {
    CGFloat s = %orig;
    return (shouldApply() && self == UIScreen.mainScreen) ? s * gResScale : s;
}
%end

%hook UIWindow
- (void)setFrame:(CGRect)frame {
    %orig(resizeMode() ? target(frame) : frame);
}

// Scale to Fit / Stretch to Scale: app keeps its own layout, window is transformed.
%new
- (void)applyFill43 {
    if (!shouldApply() || gDisplay == 0) return;
    CGSize base = UIScreen.mainScreen.bounds.size;
    CGRect t = target(CGRectMake(0, 0, base.width, base.height));
    CGFloat sx = t.size.width / base.width;
    CGFloat sy = t.size.height / base.height;
    if (gDisplay == 1) sx = sy = MIN(sx, sy);
    self.transform = CGAffineTransformIdentity;
    self.center = CGPointMake(t.size.width / 2.0, t.size.height / 2.0);
    self.transform = CGAffineTransformMakeScale(sx, sy);
}
- (void)makeKeyAndVisible {
    %orig;
    [self applyFill43];
}
- (void)becomeKeyWindow {
    %orig;
    [self applyFill43];
}
%end

%ctor {
    loadPrefs();
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
        prefsChanged, CFSTR("com.navy.fill43/prefschanged"), NULL,
        CFNotificationSuspensionBehaviorCoalesce);
}
