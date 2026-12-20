#import "UIKit/UIKit.h"

static const CGFloat kW = 768.0, kH = 1024.0;

static BOOL isCompatApp(void) {
    static BOOL result; static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPad) return;
        NSArray *fam = [NSBundle.mainBundle objectForInfoDictionaryKey:@"UIDeviceFamily"];
        result = fam.count && [fam containsObject:@1] && ![fam containsObject:@2];
    });
    return result;
}

static CGRect target(CGRect orig) {
    BOOL land = orig.size.width > orig.size.height;
    return CGRectMake(0, 0, land ? kH : kW, land ? kW : kH);
}

%hook UIScreen
- (CGRect)bounds {
    CGRect r = %orig;
    return (isCompatApp() && self == UIScreen.mainScreen) ? target(r) : r;
}
- (CGRect)applicationFrame {
    CGRect r = %orig;
    return isCompatApp() ? target(r) : r;
}
%end

%hook UIWindow
- (void)setFrame:(CGRect)frame {
    %orig(isCompatApp() ? target(frame) : frame);
}
%end
