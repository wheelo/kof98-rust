// kof98-rust on iOS: UIKit shell, CAMetalLayer, 120 Hz display link, the four Metal filters, and
// the stick/buttons that were tuned on the phone in the C port. Rust owns the board
// (portable-kof98/src/capi.rs) and hands over the native 320x224 RGBA frame.
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>
#include <stdint.h>

typedef struct Kof98 Kof98;
Kof98 *kof98_create(const char *roms);
void kof98_free(Kof98 *ctx);
int kof98_native_width(void);
int kof98_native_height(void);
int kof98_render_native(Kof98 *ctx, uint8_t *out);
void kof98_set_pad(Kof98 *ctx, uint16_t bits);
void kof98_set_speed(Kof98 *ctx, float speed);

typedef struct { float source_size[2], picture_size[2], drawable_size[2]; uint32_t filter, linear_light; } Uniforms;
enum { PAD_UP=1<<0, PAD_DOWN=1<<1, PAD_LEFT=1<<2, PAD_RIGHT=1<<3, PAD_A=1<<4, PAD_B=1<<5, PAD_C=1<<6, PAD_D=1<<7, PAD_START=1<<8, PAD_COIN=1<<9 };

@interface KofGameView : UIView
@property(nonatomic, assign) Kof98 *game;
@property(nonatomic, strong) id<MTLDevice> device;
@property(nonatomic, strong) id<MTLCommandQueue> queue;
@property(nonatomic, strong) id<MTLRenderPipelineState> pipeline;
@property(nonatomic, strong) id<MTLTexture> source;
@property(nonatomic, strong) CADisplayLink *link;
@property(nonatomic, strong) NSMutableData *frameData;
@property(nonatomic, assign) uint16_t pad;   // active-low
@end

@implementation KofGameView
+ (Class)layerClass { return CAMetalLayer.class; }

- (instancetype)initWithFrame:(CGRect)frame game:(Kof98 *)game {
    if ((self = [super initWithFrame:frame])) {
        _game = game;
        _pad = 0xFFFF;
        _frameData = [NSMutableData dataWithLength:(NSUInteger)(kof98_native_width()*kof98_native_height()*4)];
        _device = MTLCreateSystemDefaultDevice();
        CAMetalLayer *layer = (CAMetalLayer *)self.layer;
        layer.device = _device; layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        layer.framebufferOnly = YES; layer.contentsScale = UIScreen.mainScreen.nativeScale;
        _queue = [_device newCommandQueue];
        NSURL *lib_url = [NSBundle.mainBundle URLForResource:@"filters" withExtension:@"metallib"];
        NSError *error = nil;
        id<MTLLibrary> lib = lib_url ? [_device newLibraryWithURL:lib_url error:&error] : nil;
        if (!lib) { NSLog(@"kof98-rust: filters.metallib missing: %@", error); return nil; }
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
        d.vertexFunction = [lib newFunctionWithName:@"fullscreen_vertex"];
        d.fragmentFunction = [lib newFunctionWithName:@"kof98_fragment"];
        d.colorAttachments[0].pixelFormat = layer.pixelFormat;
        _pipeline = [_device newRenderPipelineStateWithDescriptor:d error:&error];
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
            width:(NSUInteger)kof98_native_width() height:(NSUInteger)kof98_native_height() mipmapped:NO];
        td.usage = MTLTextureUsageShaderRead;
        _source = [_device newTextureWithDescriptor:td];
    }
    return self;
}

- (void)setPadValue:(uint16_t)value { _pad = value; }

- (void)start {
    self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(step:)];
    self.link.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
    [self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat s = UIScreen.mainScreen.nativeScale;
    ((CAMetalLayer *)self.layer).drawableSize = CGSizeMake(self.bounds.size.width*s, self.bounds.size.height*s);
}

- (void)step:(CADisplayLink *)link {
    (void)link;
    int w = kof98_native_width(), h = kof98_native_height();
    if (kof98_render_native(_game, (uint8_t *)_frameData.mutableBytes) != 0) return;
    kof98_set_pad(_game, _pad);
    [_source replaceRegion:MTLRegionMake2D(0,0,(NSUInteger)w,(NSUInteger)h) mipmapLevel:0
                 withBytes:_frameData.bytes bytesPerRow:(NSUInteger)(w*4)];
    id<CAMetalDrawable> drawable = [((CAMetalLayer *)self.layer) nextDrawable];
    if (!drawable) return;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = drawable.texture;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,1);
    id<MTLCommandBuffer> cmd = [_queue commandBuffer];
    id<MTLRenderCommandEncoder> enc = [cmd renderCommandEncoderWithDescriptor:pass];
    float dw = (float)drawable.texture.width, dh = (float)drawable.texture.height;
    float aspect = (float)w/(float)h, pw = dh*aspect, ph = dh;
    if (pw > dw) { pw = dw; ph = dw/aspect; }
    Uniforms u = {{(float)w,(float)h},{pw,ph},{dw,dh},2u,1u};
    [enc setRenderPipelineState:_pipeline];
    [enc setFragmentTexture:_source atIndex:0];
    [enc setFragmentBytes:&u length:sizeof u atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];
    [cmd presentDrawable:drawable];
    [cmd commit];
}
@end

// Stick and buttons, laid out like the C port: ring + a solid knob a third of its size.
@interface KofPad : UIView
@property(nonatomic, copy) void (^onPad)(uint16_t);
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *held;
@property(nonatomic, strong) NSNumber *stick;
@end

@implementation KofPad {
    CGPoint _knob;          // knob offset from the ring's centre
    CGPoint _ringCentre;
    CGFloat _radius, _knobRadius;
    CGRect _buttonRects[6];
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor; self.multipleTouchEnabled = YES;
        _held = [NSMutableDictionary dictionary];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds; CGFloat s = MIN(b.size.width, b.size.height);
    CGFloat pad = s*0.045, bottom = pad + s*0.075;
    _radius = s*0.1705; _knobRadius = _radius/3;
    _ringCentre = CGPointMake(pad + _radius + s*0.05, b.size.height - bottom - _radius);
    CGFloat bs = s*0.1466, gap = s*0.0207, right = b.size.width - pad - s*0.03, rowY = b.size.height - bottom - bs;
    for (int i = 0; i < 4; i++) _buttonRects[i] = CGRectMake(right-(CGFloat)(3-i)*(bs+gap)-bs, rowY-(CGFloat)i*bs*0.25, bs, bs);
    CGFloat cs = s*0.075, cw = cs*1.6, startX = right-cs-gap-cw, coinX = startX-gap-cw;
    _buttonRects[4] = CGRectMake(coinX, pad, cw, cs);
    _buttonRects[5] = CGRectMake(startX, pad, cw, cs);
}
- (CGPoint)clamp:(CGPoint)p {
    CGFloat dx = p.x-_ringCentre.x, dy = p.y-_ringCentre.y, d = sqrt(dx*dx+dy*dy), lim = _radius-_knobRadius;
    if (d <= lim || d < 0.0001) return CGPointMake(dx,dy);
    return CGPointMake(dx*lim/d, dy*lim/d);
}
- (uint16_t)stickBits {
    CGFloat t = _radius*0.30; uint16_t b = 0;
    if (fabs(_knob.x) > t) b |= (_knob.x > 0 ? PAD_RIGHT : PAD_LEFT);
    if (fabs(_knob.y) > t) b |= (_knob.y > 0 ? PAD_DOWN : PAD_UP);
    return b;
}
- (uint16_t)buttonAt:(CGPoint)p {
    static const uint16_t m[6] = { PAD_A, PAD_B, PAD_C, PAD_D, PAD_COIN, PAD_START };
    for (int i = 0; i < 6; i++) if (CGRectContainsPoint(_buttonRects[i], p)) return m[i];
    return 0;
}
- (void)publish {
    uint16_t held = [self stickBits];
    for (NSNumber *k in self.held) held |= (uint16_t)self.held[k].unsignedShortValue;
    if (self.onPad) self.onPad((uint16_t)(0xFFFF & ~held));
    [self setNeedsDisplay];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e {
    (void)e;
    for (UITouch *t in touches) {
        CGPoint p = [t locationInView:self];
        CGFloat dx = p.x-_ringCentre.x, dy = p.y-_ringCentre.y;
        if (!self.stick && sqrt(dx*dx+dy*dy) <= _radius*1.25) { self.stick = @(t.hash); _knob = [self clamp:p]; }
        else self.held[@(t.hash)] = @([self buttonAt:p]);
    }
    [self publish];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e {
    (void)e;
    for (UITouch *t in touches) {
        CGPoint p = [t locationInView:self];
        if (self.stick && t.hash == self.stick.unsignedIntegerValue) _knob = [self clamp:p];
        else self.held[@(t.hash)] = @([self buttonAt:p]);
    }
    [self publish];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e { [self releaseTouches:touches]; }
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e { [self releaseTouches:touches]; }
- (void)releaseTouches:(NSSet<UITouch *> *)touches {
    for (UITouch *t in touches) {
        if (self.stick && t.hash == self.stick.unsignedIntegerValue) { self.stick = nil; _knob = CGPointZero; }
        [self.held removeObjectForKey:@(t.hash)];
    }
    [self publish];
}
- (void)drawRect:(CGRect)r {
    (void)r;
    CGContextRef g = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(g, [UIColor colorWithWhite:1 alpha:0.10].CGColor);
    CGContextFillEllipseInRect(g, CGRectMake(_ringCentre.x-_radius, _ringCentre.y-_radius, _radius*2, _radius*2));
    CGContextSetStrokeColorWithColor(g, [UIColor colorWithWhite:1 alpha:0.28].CGColor);
    CGContextSetLineWidth(g, 2);
    CGContextStrokeEllipseInRect(g, CGRectMake(_ringCentre.x-_radius, _ringCentre.y-_radius, _radius*2, _radius*2));
    CGPoint k = CGPointMake(_ringCentre.x+_knob.x, _ringCentre.y+_knob.y);
    CGContextSetFillColorWithColor(g, [UIColor colorWithWhite:1 alpha:0.55].CGColor);
    CGContextFillEllipseInRect(g, CGRectMake(k.x-_knobRadius, k.y-_knobRadius, _knobRadius*2, _knobRadius*2));
    static const char *labels[6] = {"A","B","C","D","COIN","START"};
    for (int i = 0; i < 6; i++) {
        CGContextSetFillColorWithColor(g, [UIColor colorWithWhite:1 alpha:0.18].CGColor);
        CGContextFillEllipseInRect(g, _buttonRects[i]);
        NSDictionary *a = @{NSFontAttributeName:[UIFont boldSystemFontOfSize:_buttonRects[i].size.height*0.36],
                            NSForegroundColorAttributeName:UIColor.whiteColor};
        NSString *t = @(labels[i]); CGSize ts = [t sizeWithAttributes:a];
        [t drawAtPoint:CGPointMake(CGRectGetMidX(_buttonRects[i])-ts.width/2, CGRectGetMidY(_buttonRects[i])-ts.height/2) withAttributes:a];
    }
}
@end

@interface KofController : UIViewController
@property(nonatomic, assign) Kof98 *game;
@property(nonatomic, strong) KofGameView *gameView;
- (void)setPadValue:(uint16_t)value;
@property(nonatomic, strong) KofPad *padView;
@property(nonatomic, strong) UILabel *status;
@end

@implementation KofController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    NSString *roms = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject
        stringByAppendingPathComponent:@"roms"];
    _game = kof98_create(roms.fileSystemRepresentation);
    if (!_game) {
        UILabel *l = [[UILabel alloc] initWithFrame:self.view.bounds];
        l.text = @"kof98-rust needs your own KOF '98 ROM set.\nPut the files in the app's Documents/roms folder (Files app).";
        l.numberOfLines = 0; l.textAlignment = NSTextAlignmentCenter; l.textColor = UIColor.whiteColor;
        [self.view addSubview:l];
        return;
    }
    _gameView = [[KofGameView alloc] initWithFrame:self.view.bounds game:_game];
    _gameView.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_gameView];
    _padView = [[KofPad alloc] initWithFrame:self.view.bounds];
    _padView.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    __weak KofGameView *view = _gameView;
    _padView.onPad = ^(uint16_t value) { [view setPadValue:value]; };
    [self.view addSubview:_padView];
    kof98_set_speed(_game, 1.0f);
    [_gameView start];
}
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
@end

@interface KofAppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation KofAppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)o {
    (void)app; (void)o;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [KofController new];
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char **argv) {
    (void)argc; (void)argv;
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(KofAppDelegate.class)); }
}
