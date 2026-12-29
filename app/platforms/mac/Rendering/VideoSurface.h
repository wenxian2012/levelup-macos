#import <CoreVideo/CoreVideo.h>
#import <MetalKit/MetalKit.h>
NS_ASSUME_NONNULL_BEGIN
@interface LUVideoSurface : MTKView
@property (readonly) CGRect videoRect;
- (instancetype)init;
- (void)showFrame:(CVPixelBufferRef)image;
- (id<MTLCommandBuffer> _Nullable)render:(CVPixelBufferRef)image
                                      to:(id<MTLTexture>)target
                                drawable:(nullable id<CAMetalDrawable>)drawable;
@end
NS_ASSUME_NONNULL_END
