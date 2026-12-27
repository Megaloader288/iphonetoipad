#import "UIKit/UIKit.h"
#include <sys/sysctl.h>

#define DOM CFSTR("com.navy.fill43")

static BOOL gEnabled = YES, gOnlyCompat = YES;
static int gSize = 0;      // 0 = auto 4:3, 1 = custom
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
    if (cw > 0 && ch > 0) { gW = cw; gH = ch; } else { gW = 768.0; gH = 1024.0; }
}

static void prefsChanged(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef u) {
    loadPrefs();
}

static NSString *hwModel(void) {
    char m[32] = {0}; size_t l = sizeof(m);
    sysctlbyname("hw.machine", m, &l, NULL, 0);
    return [NSString stringWithUTF8String:m];
}

// Physical panel size in pixels (iPad 2 / mini 1 = 768x1024, other iPads = 1536x2048)
static CGSize panelPixels(void) {
    static CGSize s; static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [hwModel() hasPrefix:@"iPad2,"] ? CGSizeMake(768, 1024) : CGSizeMake(1536, 2048);
    });
    return s;
}

static BOOL shouldApply(void) {
    static BOOL isPad, compat; static dispatch_once_t once;
    dispatch_once(&once, ^{
        isPad = [hwModel() hasPrefix:@"iPad"] && ![NSBundle.mainBundle.bundleIdentifier hasPrefix:@"com.apple."];
        NSArray *fam = [NSBundle.mainBundle objectForInfoDictionaryKey:@"UIDeviceFamily"];
        compat = !fam.count || ([fam containsObject:@1] && ![fam containsObject:@2]);
    });
    return gEnabled && isPad && (!gOnlyCompat || compat);
}

static CGFloat origScale(void) {
    CGFloat s = UIScreen.mainScreen.scale;
    return gResScale > 0 ? s / gResScale : s;
}

static CGRect target(CGRect orig) {
    BOOL land = orig.size.width > orig.size.height;
    CGFloat w, h;
    if (gSize == 1) { w = gW; h = gH; }
    else { CGFloat sc = origScale(); w = panelPixels().width / sc; h = panelPixels().height / sc; }
    return CGRectMake(0, 0, land ? h : w, land ? w : h);
}

static BOOL resizeMode(void) { return shouldApply() && gDisplay == 0; }

@interface UIWindow (Fill43)
- (void)applyFill43;
@end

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
%end

%hook UIWindow
- (void)setFrame:(CGRect)frame {
    %orig(resizeMode() ? target(frame) : frame);
}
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

    // TEMP DEBUG popup, only in iPhone-only apps
    if (shouldApply()) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            NSString *s = [NSString stringWithFormat:@"model=%@\napply=%d mode=%d\nbounds=%@\nscale=%.1f\nnative=%@\nwindow=%@",
                hwModel(), shouldApply(), gDisplay,
                NSStringFromCGRect(UIScreen.mainScreen.bounds), UIScreen.mainScreen.scale,
                NSStringFromCGRect(UIScreen.mainScreen.nativeBounds),
                NSStringFromCGRect(UIApplication.sharedApplication.keyWindow.frame)];
            UIAlertView *a = [[UIAlertView alloc] initWithTitle:@"Fill43 debug" message:s delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil];
            [a show];
        });
    }
}

// ---- Probe: dump SpringBoard's view tree when an app comes to the front ----
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
@interface UIView (Fill43Dump)
- (id)recursiveDescription;
@end

static dispatch_source_t f43Timer;
static NSString *f43Last;

static void f43Probe(void) {
    UIApplication *app = UIApplication.sharedApplication;
    SEL fs = NSSelectorFromString(@"_accessibilityFrontMostApplication");
    if (![app respondsToSelector:fs]) return;
    id front = [app performSelector:fs];
    NSString *bid = front ? [front performSelector:NSSelectorFromString(@"bundleIdentifier")] : nil;
    if (!bid || [bid isEqualToString:f43Last]) return;
    f43Last = bid;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        NSMutableString *out = [NSMutableString stringWithFormat:@"front=%@\nscreen=%@ scale=%.1f\n\n",
            bid, NSStringFromCGRect(UIScreen.mainScreen.bounds), UIScreen.mainScreen.scale];
        for (UIWindow *w in UIApplication.sharedApplication.windows) {
            [out appendFormat:@"=== WINDOW %@ level=%.0f frame=%@\n%@\n\n",
                NSStringFromClass([w class]), w.windowLevel, NSStringFromCGRect(w.frame), [w recursiveDescription]];
        }
        [out writeToFile:[NSString stringWithFormat:@"/var/mobile/Fill43-dump-%@.txt", bid] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    });
}

__attribute__((constructor)) static void f43SpringBoardProbe(void) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        f43Timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(f43Timer, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), 2 * NSEC_PER_SEC, NSEC_PER_SEC / 2);
        dispatch_source_set_event_handler(f43Timer, ^{ f43Probe(); });
        dispatch_resume(f43Timer);
    });
}


// ---- In-app probe: window/layer geometry and screen-size related methods ----
#import <objc/runtime.h>

static void f43ListMethods(Class c, NSMutableString *out) {
    unsigned int n = 0;
    Method *ms = class_copyMethodList(c, &n);
    [out appendFormat:@"-- %s (%u methods matching)\n", class_getName(c), n];
    for (unsigned int i = 0; i < n; i++) {
        NSString *s = NSStringFromSelector(method_getName(ms[i]));
        NSString *l = s.lowercaseString;
        if ([l rangeOfString:@"jail"].location != NSNotFound || [l rangeOfString:@"compat"].location != NSNotFound ||
            [l rangeOfString:@"reference"].location != NSNotFound || [l rangeOfString:@"fixed"].location != NSNotFound ||
            [l rangeOfString:@"zoom"].location != NSNotFound || [l rangeOfString:@"scale"].location != NSNotFound ||
            [l rangeOfString:@"bounds"].location != NSNotFound || [l rangeOfString:@"size"].location != NSNotFound)
            [out appendFormat:@"  %@\n", s];
    }
    free(ms);
}

__attribute__((constructor)) static void f43AppProbe(void) {
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    if (!bid || [bid hasPrefix:@"com.apple."]) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (!shouldApply()) return;
        NSMutableString *out = [NSMutableString stringWithFormat:@"app=%@\nscreen bounds=%@ scale=%.1f native=%@\n\n",
            bid, NSStringFromCGRect(UIScreen.mainScreen.bounds), UIScreen.mainScreen.scale,
            NSStringFromCGRect(UIScreen.mainScreen.nativeBounds)];
        for (UIWindow *w in UIApplication.sharedApplication.windows) {
            CALayer *l = w.layer;
            [out appendFormat:@"WINDOW %@ frame=%@ bounds=%@ transform=%@ layer.bounds=%@ layer.pos=%@ m11=%.3f m22=%.3f m41=%.1f m42=%.1f contentsScale=%.1f\n",
                NSStringFromClass([w class]), NSStringFromCGRect(w.frame), NSStringFromCGRect(w.bounds),
                NSStringFromCGAffineTransform(w.transform), NSStringFromCGRect(l.bounds), NSStringFromCGPoint(l.position),
                l.transform.m11, l.transform.m22, l.transform.m41, l.transform.m42, l.contentsScale];
            [out appendFormat:@"  superlayer=%@\n", l.superlayer ? NSStringFromClass([l.superlayer class]) : @"nil"];
        }
        [out appendString:@"\n"];
        f43ListMethods(object_getClass([UIScreen class]), out);
        f43ListMethods([UIScreen class], out);
        f43ListMethods([UIWindow class], out);
        f43ListMethods([UIApplication class], out);
        [out writeToFile:[NSString stringWithFormat:@"/var/mobile/Fill43-app-%@.txt", bid]
              atomically:YES encoding:NSUTF8StringEncoding error:nil];
    });
}
