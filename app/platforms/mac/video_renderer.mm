#include "video_renderer.hpp"

#include "video_decoder.hpp"
#include "levelup/log.hpp"

#include <borealis/extern/nanovg/nanovg_mtl.h>
#import <Metal/Metal.h>

namespace levelup::video {
namespace {

NSString* const copyShader = @R"METAL(
#include <metal_stdlib>
using namespace metal;
kernel void convertVideo(texture2d<float, access::read> source [[texture(0)]],
                         texture2d<float, access::write> target [[texture(1)]],
                         uint2 pixel [[thread_position_in_grid]]) {
    if (pixel.x >= target.get_width() || pixel.y >= target.get_height())
        return;
    target.write(float4(source.read(pixel).rgb, 1), pixel);
}
)METAL";

} // namespace

struct MacVideoRenderer::Impl {
    ~Impl() {
        if (cache)
            CFRelease(cache);
    }

    bool prepare(NVGcontext* vg) {
        if (device)
            return pipeline && cache;
        device = (__bridge id<MTLDevice>)mnvgDevice(vg);
        if (!device)
            return false;

        NSError* error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:copyShader options:nil error:&error];
        if (library) {
            id<MTLFunction> kernel = [library newFunctionWithName:@"convertVideo"];
            pipeline = [device newComputePipelineStateWithFunction:kernel error:&error];
        }
        if (!pipeline) {
            const char* details = error.localizedDescription.UTF8String;
            logError(std::string("[Video] Metal video pipeline failed: ") + (details ? details : "unknown error"));
            return false;
        }
        const auto status = CVMetalTextureCacheCreate(kCFAllocatorDefault, nullptr, device, nullptr, &cache);
        if (status != kCVReturnSuccess) {
            logError("[Video] CoreVideo Metal cache failed: " + std::to_string(status));
            return false;
        }
        return true;
    }

    id<MTLDevice> device = nil;
    id<MTLComputePipelineState> pipeline = nil;
    CVMetalTextureCacheRef cache = nullptr;
    std::shared_ptr<const MacVideoFrame> lastFrame;
    int image = 0;
    int width = 0;
    int height = 0;
    bool textureErrorLogged = false;
};

MacVideoRenderer::MacVideoRenderer() : m_impl(std::make_unique<Impl>()) {}
MacVideoRenderer::~MacVideoRenderer() = default;

int MacVideoRenderer::update(NVGcontext* vg, const std::shared_ptr<const MacVideoFrame>& frame) {
    auto& renderer = *m_impl;
    if (!frame || !renderer.prepare(vg))
        return 0;
    if (renderer.image > 0 && renderer.lastFrame == frame)
        return renderer.image;
    if (renderer.image > 0 && (frame->width != renderer.width || frame->height != renderer.height)) {
        reset(vg);
    }

    if (renderer.image <= 0) {
        renderer.image = nvgCreateImageRGBA(vg, frame->width, frame->height, 0, nullptr);
        renderer.width = frame->width;
        renderer.height = frame->height;
    }
    if (renderer.image <= 0)
        return 0;

    // The NanoVG handle accessor waits only when the image was a render target.
    // Our video image is a sampled texture. Queue this compute pass before
    // NanoVG submits the draw so the GPU performs both operations in order.
    id<MTLTexture> target = (__bridge id<MTLTexture>)mnvgImageHandle(vg, renderer.image);
    CVMetalTextureRef source = nullptr;
    const auto status = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, renderer.cache,
        frame->pixels, nullptr, MTLPixelFormatBGRA8Unorm, frame->width, frame->height, 0, &source);
    if (!target || status != kCVReturnSuccess || !source) {
        if (source)
            CFRelease(source);
        if (!renderer.textureErrorLogged) {
            logError("[Video] CoreVideo Metal texture failed: " + std::to_string(status));
            renderer.textureErrorLogged = true;
        }
        return renderer.lastFrame ? renderer.image : 0;
    }

    id<MTLCommandQueue> queue = (__bridge id<MTLCommandQueue>)mnvgCommandQueue(vg);
    id<MTLCommandBuffer> command = [queue commandBuffer];
    id<MTLComputeCommandEncoder> encoder = [command computeCommandEncoder];
    if (!encoder) {
        CFRelease(source);
        return renderer.lastFrame ? renderer.image : 0;
    }
    [encoder setComputePipelineState:renderer.pipeline];
    [encoder setTexture:CVMetalTextureGetTexture(source) atIndex:0];
    [encoder setTexture:target atIndex:1];
    const auto columns = renderer.pipeline.threadExecutionWidth;
    const auto rows = renderer.pipeline.maxTotalThreadsPerThreadgroup / columns;
    [encoder dispatchThreads:MTLSizeMake(frame->width, frame->height, 1)
        threadsPerThreadgroup:MTLSizeMake(columns, rows, 1)];
    [encoder endEncoding];
    // Keep both the cache wrapper and its pixel buffer alive until GPU work ends.
    const auto retainedFrame = frame;
    [command addCompletedHandler:^(id<MTLCommandBuffer>) {
        (void)retainedFrame->pixels;
        CFRelease(source);
    }];
    [command commit];
    renderer.lastFrame = frame;
    return renderer.image;
}

void MacVideoRenderer::reset(NVGcontext* vg) {
    if (vg && m_impl->image > 0)
        nvgDeleteImage(vg, m_impl->image);
    m_impl->image = 0;
    m_impl->lastFrame.reset();
}

} // namespace levelup::video
