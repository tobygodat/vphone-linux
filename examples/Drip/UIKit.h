typedef struct {
    float x, y, width, height;
} CGRect;

extern int UIApplicationMain(int argc, char **argv, id principal, id delegate);
extern void NSLog(id format, ...);

__attribute__((objc_root_class))
@interface NSObject
+ (id)alloc;
- (void)release;
@end

@interface NSString : NSObject
+ (id)stringWithFormat:(id)format, ...;
@end

@interface NSUserDefaults : NSObject
+ (id)standardUserDefaults;
- (void)setInteger:(int)value forKey:(id)key;
- (int)integerForKey:(id)key;
@end

@interface UIColor : NSObject
+ (id)clearColor;
+ (id)colorWithRed:(float)r green:(float)g blue:(float)b alpha:(float)a;
@end

@interface UIFont : NSObject
+ (id)boldSystemFontOfSize:(float)size;
@end

@interface CALayer : NSObject
- (void)setCornerRadius:(float)radius;
@end

@interface UIView : NSObject
- (id)initWithFrame:(CGRect)frame;
- (void)addSubview:(UIView *)view;
- (void)setBackgroundColor:(UIColor *)color;
- (CALayer *)layer;
@end

@interface UIWindow : UIView
- (void)makeKeyAndVisible;
@end

@interface UILabel : UIView
- (void)setFont:(UIFont *)font;
- (void)setText:(NSString *)text;
- (NSString *)text;
- (void)setTextColor:(UIColor *)color;
- (void)setTextAlignment:(int)alignment;
@end

@interface UIButton : UIView
- (UILabel *)titleLabel;
- (void)setTitle:(NSString *)title forState:(unsigned)state;
- (void)setTitleColor:(UIColor *)color forState:(unsigned)state;
- (void)addTarget:(id)target action:(SEL)action forControlEvents:(unsigned)events;
- (void)setTag:(int)tag;
- (int)tag;
@end
