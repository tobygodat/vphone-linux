#include "UIKit.h"

enum {
    Ink = 0x26231F, Paper = 0xFCF8F0, Orange = 0xFF9662, Muted = 0x736A60,
    Clay = 0xEDE6DA, Tick = 0x565047, Soft = 0xC9BEB0, TouchUpInside = 1 << 6
};

static UIWindow *window;
static UILabel *doseLabel, *waterLabel;
static UIButton *ratios[3];
static UIView *ticks[35];
static int dose, ratio;

static UIColor *color(unsigned rgb) {
    return [UIColor colorWithRed:(rgb >> 16) / 255.f green:((rgb >> 8) & 255) / 255.f
                            blue:(rgb & 255) / 255.f alpha:1];
}

static id add(UIView *view) {
    [window addSubview:view];
    [view release];
    return view;
}

static UIView *bar(CGRect frame, int fill) {
    UIView *view = [[UIView alloc] initWithFrame:frame];
    [view setBackgroundColor:color(fill)];
    return add(view);
}

static UILabel *label(CGRect frame, NSString *text, int size, int ink) {
    UILabel *view = [[UILabel alloc] initWithFrame:frame];
    [view setBackgroundColor:[UIColor clearColor]];
    [view setText:text];
    [view setTextAlignment:1];
    [view setTextColor:color(ink)];
    [view setFont:[UIFont boldSystemFontOfSize:size]];
    return add(view);
}

@interface Drip : NSObject
@end

@implementation Drip
- (UIButton *)button:(NSString *)title frame:(CGRect)frame tag:(int)tag size:(int)size {
    UIButton *button = [[UIButton alloc] initWithFrame:frame];
    [button setTag:tag];
    [button setTitle:title forState:0];
    [button setTitleColor:color(tag ? Ink : Soft) forState:0];
    [[button titleLabel] setFont:[UIFont boldSystemFontOfSize:size]];
    if (tag) {
        [button setBackgroundColor:color(Clay)];
        [[button layer] setCornerRadius:frame.height / 2];
    }
    [button addTarget:self action:@selector(adjust:) forControlEvents:TouchUpInside];
    return add(button);
}

- (void)refresh {
    int water = dose * ratio;
    [doseLabel setText:[NSString stringWithFormat:@"%d g", dose]];
    [waterLabel setText:[NSString stringWithFormat:@"%d g", water]];
    for (int i = 0; i < 3; i++)
        [ratios[i] setBackgroundColor:color(ratio == 15 + i ? Orange : Clay)];
    for (int i = 0; i < 35; i++)
        [ticks[i] setBackgroundColor:color(i * 15 < water ? Orange : Tick)];
    NSUserDefaults *prefs = [NSUserDefaults standardUserDefaults];
    [prefs setInteger:dose forKey:@"dose"];
    [prefs setInteger:ratio forKey:@"ratio"];
    NSLog(@"Drip: %@ at 1:%d -> %@", [doseLabel text], ratio, [waterLabel text]);
}

- (void)adjust:(UIButton *)sender {
    int tag = [sender tag];
    if (!tag) {
        dose = 18;
        ratio = 16;
    } else if (tag >= 15) {
        ratio = tag;
    } else if (dose + tag >= 5 && dose + tag <= 30) {
        dose += tag;
    }
    [self refresh];
}

- (void)applicationDidFinishLaunching:(id)application {
    window = [[UIWindow alloc] initWithFrame:(CGRect){0, 0, 320, 480}];
    [window setBackgroundColor:color(Paper)];
    bar((CGRect){0, 0, 320, 242}, Ink);
    for (int i = 0; i < 4; i++)
        bar((CGRect){22 + 3*i, 24 + 4*i, 26 - 6*i, 3}, Orange);
    [[bar((CGRect){33, 43, 4, 4}, Orange) layer] setCornerRadius:2];
    label((CGRect){54, 15, 52, 38}, @"Drip", 22, Paper);
    [self button:@"Reset" frame:(CGRect){226, 12, 84, 44} tag:0 size:15];
    label((CGRect){0, 66, 320, 26}, @"Water to pour", 17, Soft);
    waterLabel = label((CGRect){0, 85, 320, 94}, 0, 74, Paper);
    for (int i = 0; i < 35; i++) {
        int h = i % 4 == 1 ? 23 : 13;
        ticks[i] = bar((CGRect){23 + 8*i, 210 - h, 3, h}, Tick);
    }
    label((CGRect){0, 259, 320, 24}, @"Ground coffee", 15, Muted);
    [self button:@"−" frame:(CGRect){24, 287, 50, 50} tag:-1 size:30];
    [self button:@"+" frame:(CGRect){246, 287, 50, 50} tag:1 size:30];
    doseLabel = label((CGRect){77, 284, 166, 56}, 0, 38, Ink);
    bar((CGRect){24, 356, 272, 1}, Clay);
    label((CGRect){0, 367, 320, 24}, @"Brew ratio", 15, Muted);
    for (int i = 0; i < 3; i++) {
        NSString *title = [NSString stringWithFormat:@"1:%d", 15 + i];
        ratios[i] = [self button:title frame:(CGRect){24 + i*94, 400, 84, 48} tag:15 + i size:18];
    }
    NSUserDefaults *prefs = [NSUserDefaults standardUserDefaults];
    dose = [prefs integerForKey:@"dose"] ?: 18;
    ratio = [prefs integerForKey:@"ratio"] ?: 16;
    [self refresh];
    [window makeKeyAndVisible];
}
@end

int main(void) {
    return UIApplicationMain(0, 0, 0, @"Drip");
}
