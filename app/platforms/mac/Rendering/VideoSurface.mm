#import "VideoSurface.h"

@implementation LUVideoSurface
{
    id<MTLCommandQueue> _queue;
    id<MTLRenderPipelineState> _pipeline;
    CVMetalTextureCacheRef _cache;
    CVPixelBufferRef _last;
    CGSize _size;
}

- (instancetype)init
{
    self = [super initWithFrame:NSZeroRect device:MTLCreateSystemDefaultDevice()];
    if (!self)
        return nil;
    self.paused                = YES;
    self.enableSetNeedsDisplay = NO;
    self.colorPixelFormat      = MTLPixelFormatBGRA8Unorm;
    _queue                     = [self.device newCommandQueue];
    CVMetalTextureCacheCreate(NULL, NULL, self.device, NULL, &_cache);
    NSString* shader       = @R"Metal(
#include <metal_stdlib>
using namespace metal;
struct Vertex { float4 pos [[position]]; float2 uv; };
vertex Vertex levelUpVertex(uint id [[vertex_id]]) {
    float2 uv = float2(id & 1, id >> 1);
    return { float4(uv * float2(2,-2) + float2(-1,1), 0, 1), uv };
}
fragment float4 sampleFrame(Vertex v [[stage_in]], texture2d<float> tex [[texture(0)]]) {
    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
    return float4(tex.sample(linearSampler, v.uv).rgb, 1);
}
)Metal";
    NSError* error         = nil;
    id<MTLLibrary> library = [self.device newLibraryWithSource:shader options:nil error:&error];
    if (library)
    {
        MTLRenderPipelineDescriptor* desc    = [MTLRenderPipelineDescriptor new];
        desc.vertexFunction                  = [library newFunctionWithName:@"levelUpVertex"];
        desc.fragmentFunction                = [library newFunctionWithName:@"sampleFrame"];
        desc.colorAttachments[0].pixelFormat = self.colorPixelFormat;
        _pipeline                            = [self.device newRenderPipelineStateWithDescriptor:desc error:&error];
    }
    if (!_pipeline)
        NSLog(@"Metal initialization failed: %@", error);
    return self;
}
- (void)dealloc
{
    if (_cache)
        CFRelease(_cache);
    if (_last)
        CVPixelBufferRelease(_last);
}
- (id<MTLCommandBuffer>)render:(CVPixelBufferRef)image to:(id<MTLTexture>)target drawable:(id<CAMetalDrawable>)drawable
{
    if (!_pipeline || !_cache || !target || !image)
        return nil;
    size_t w = CVPixelBufferGetWidth(image), h = CVPixelBufferGetHeight(image);
    CVMetalTextureRef source = nil;
    if (CVMetalTextureCacheCreateTextureFromImage(NULL, _cache, image, NULL, MTLPixelFormatBGRA8Unorm, w, h, 0, &source)
            != kCVReturnSuccess
        || !source)
        return nil;
    id<MTLCommandBuffer> command         = [_queue commandBuffer];
    MTLRenderPassDescriptor* pass        = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture     = target;
    pass.colorAttachments[0].loadAction  = MTLLoadActionClear;
    pass.colorAttachments[0].clearColor  = MTLClearColorMake(0, 0, 0, 1);
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> encoder  = [command renderCommandEncoderWithDescriptor:pass];
    if (!encoder)
    {
        CFRelease(source);
        return nil;
    }
    double scale = MIN(double(target.width) / w, double(target.height) / h);
    [encoder setViewport:MTLViewport { (target.width - w * scale) / 2, (target.height - h * scale) / 2, w * scale,
                             h * scale, 0, 1 }];
    [encoder setRenderPipelineState:_pipeline];
    [encoder setFragmentTexture:CVMetalTextureGetTexture(source) atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    [encoder endEncoding];
    CVPixelBufferRetain(image);
    [command addCompletedHandler:^(id<MTLCommandBuffer> buffer) {
        CVPixelBufferRelease(image);
        CFRelease(source);
    }];
    if (drawable)
        [command presentDrawable:drawable];
    [command commit];
    return command;
}
- (void)showFrame:(CVPixelBufferRef)image
{
    if (image == _last && CGSizeEqualToSize(_size, self.drawableSize))
        return;
    // Acquire directly from CAMetalLayer. MTKView.currentDrawable is cached until draw ends.
    id<CAMetalDrawable> drawable = [(CAMetalLayer*)self.layer nextDrawable];
    if (![self render:image to:drawable.texture drawable:drawable])
        return;
    CVPixelBufferRetain(image);
    if (_last)
        CVPixelBufferRelease(_last);
    _last = image;
    _size = self.drawableSize;
}
@end
