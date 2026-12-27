#include "levelup/audio_player.hpp"
#include "levelup/video_pipeline.hpp"
#include "video_decoder.hpp"
#ifdef LEVELUP_NATIVE
#import "Rendering/VideoSurface.h"
#else
#include "video_renderer.hpp"
#include <borealis/extern/nanovg/nanovg_mtl.h>
#endif
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>

#include <SDL3/SDL.h>
#include <VideoToolbox/VideoToolbox.h>
#include <opus/opus.h>

#include <algorithm>
#include <array>
#include <chrono>
#include <cstring>
#include <iostream>
#include <stdexcept>
#include <thread>
#include <vector>

namespace {
using Bytes = std::vector<uint8_t>;
using Nals = std::vector<Bytes>;

void require(bool valid, const char* message) {
    if (!valid)
        throw std::runtime_error(message);
}

void encodedFrame(void* userdata, void*, OSStatus status, VTEncodeInfoFlags, CMSampleBufferRef sample) {
    if (status != noErr || !sample)
        return;
    auto& nals = *static_cast<Nals*>(userdata);
    const auto format = CMSampleBufferGetFormatDescription(sample);
    for (size_t index = 0; index < 2; ++index) {
        const uint8_t* data = nullptr;
        size_t length = 0;
        if (CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, index, &data, &length,
                                                              nullptr, nullptr) != noErr)
            return;
        nals.emplace_back(data, data + length);
    }
    const auto block = CMSampleBufferGetDataBuffer(sample);
    Bytes bytes(CMBlockBufferGetDataLength(block));
    if (CMBlockBufferCopyDataBytes(block, 0, bytes.size(), bytes.data()) != noErr)
        return;
    for (size_t i = 0; i + 4 < bytes.size();) {
        const size_t count = (size_t(bytes[i]) << 24) | (size_t(bytes[i+1]) << 16) |
                             (size_t(bytes[i+2]) << 8) | bytes[i+3];
        i += 4;
        if (count > bytes.size() - i)
            return;
        nals.emplace_back(bytes.begin() + i, bytes.begin() + i + count);
        i += count;
    }
}

Nals testPicture(int width, int height, int fps) {
    Nals nals;
    VTCompressionSessionRef encoder = nullptr;
    require(VTCompressionSessionCreate(kCFAllocatorDefault, width, height, kCMVideoCodecType_H264,
        nullptr, nullptr, nullptr, &encodedFrame, &nals, &encoder) == noErr, "H.264 encoder unavailable");
    VTSessionSetProperty(encoder, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse);
    VTSessionSetProperty(encoder, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue);
    CVPixelBufferRef pixels = nullptr;
    require(CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                nullptr, &pixels) == kCVReturnSuccess, "allocate source picture");
    require(CVPixelBufferLockBaseAddress(pixels, 0) == kCVReturnSuccess, "lock source picture");
    auto* base = static_cast<uint8_t*>(CVPixelBufferGetBaseAddress(pixels));
    const auto stride = CVPixelBufferGetBytesPerRow(pixels);
    const uint8_t red[] = {0, 0, 255, 255};
    for (int y = 0; y < height; ++y)
        for (int x = 0; x < width; ++x)
            std::memcpy(base + y * stride + x * 4, red, 4);
    CVPixelBufferUnlockBaseAddress(pixels, 0);
    const auto status = VTCompressionSessionEncodeFrame(encoder, pixels, CMTimeMake(0, fps),
                                                        CMTimeMake(1, fps), nullptr, nullptr, nullptr);
    CVPixelBufferRelease(pixels);
    VTCompressionSessionCompleteFrames(encoder, kCMTimeInvalid);
    VTCompressionSessionInvalidate(encoder);
    CFRelease(encoder);
    require(status == noErr && nals.size() >= 3, "encode test picture");
    return nals;
}

void videoTest(int width, int height, int fps) {
    const auto nals = testPicture(width, height, fps);
    levelup::video::VideoPipeline video;
    video.start(width, height, fps);
    uint16_t sequence = 1;
    auto pushPicture = [&](uint32_t ts) {
    for (size_t i = 0; i < nals.size(); ++i) {
        const auto& nal = nals[i];
        const bool lastNal = i + 1 == nals.size();
        constexpr size_t fragmentSize = 1200;
        if (nal.size() <= fragmentSize) {
            video.pushRtp(sequence++, 96, nal.data(), nal.size(), lastNal, ts);
            continue;
        }
        for (size_t offset = 1; offset < nal.size(); offset += fragmentSize) {
            const auto end = std::min(offset + fragmentSize, nal.size());
            const bool last = end == nal.size();
            Bytes fragment{
                static_cast<uint8_t>((nal[0] & 0xe0) | 28),
                static_cast<uint8_t>((nal[0] & 0x1f) | (offset == 1 ? 0x80 : 0) | (last ? 0x40 : 0))
            };
            fragment.insert(fragment.end(), nal.begin() + offset, nal.begin() + end);
            video.pushRtp(sequence++, 96, fragment.data(), fragment.size(), lastNal && last, ts);
        }
    }
    };
    pushPicture(90000);
    std::shared_ptr<const levelup::video::MacVideoFrame> frame;
    for (int i = 0; i < 200 && !frame; ++i) {
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
        frame = video.latestMacFrame();
    }
    require(frame && frame->width == width && frame->height == height, "decoded picture size");
    require(CVPixelBufferGetIOSurface(frame->pixels), "decoded picture has a shared IOSurface");
    @autoreleasepool {
#ifdef LEVELUP_NATIVE
        LUVideoSurface *view = [LUVideoSurface new];
        auto *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
            width:width height:height+100 mipmapped:NO];
        desc.usage = MTLTextureUsageRenderTarget;
        desc.storageMode = MTLStorageModeShared;
        id<MTLTexture> out = [view.device newTextureWithDescriptor:desc];
        auto command = [view render:frame->pixels to:out drawable:nil];
        [command waitUntilCompleted];
        require(command && command.status == MTLCommandBufferStatusCompleted, "native Metal submit");
        uint8_t bgra[4]{};
        [out getBytes:bgra bytesPerRow:4 fromRegion:MTLRegionMake2D(width/2, height/2+50, 1, 1) mipmapLevel:0];
        require(bgra[2] > 180 && bgra[1] < 70 && bgra[0] < 70, "native Metal red center");
        [out getBytes:bgra bytesPerRow:4 fromRegion:MTLRegionMake2D(width/2, 1, 1, 1) mipmapLevel:0];
        require(bgra[2] < 10 && bgra[1] < 10 && bgra[0] < 10, "aspect ratio black bar");
#else
        CAMetalLayer* layer = [CAMetalLayer layer];
        layer.device = MTLCreateSystemDefaultDevice();
        layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        auto* context = nvgCreateMTL((__bridge void*)layer, NVG_DOUBLE_BUFFER);
        require(context, "create NanoVG Metal context");
        levelup::video::MacVideoRenderer renderer;
        const int image = renderer.update(context, frame);
        require(image > 0, "submit decoded picture to Metal");
        id<MTLCommandQueue> queue = (__bridge id<MTLCommandQueue>)mnvgCommandQueue(context);
        id<MTLCommandBuffer> fence = [queue commandBuffer];
        [fence commit];
        [fence waitUntilCompleted];
        Bytes rgba(width * height * 4);
        mnvgReadPixels(context, image, 0, 0, width, height, rgba.data());
        const auto* pixel = rgba.data() + (height / 2 * width + width / 2) * 4;
        require(pixel[0] > 180 && pixel[1] < 70 && pixel[2] < 70, "GPU output pixel should be red");
        renderer.reset(context);
        nvgDeleteMTL(context);
#endif
    }
    if (width == 1920) {
        // Repeated IDR after a missing sequence and a minimize/restore boundary.
        for (int i = 1; i <= 120; ++i) {
            if (i == 40) { ++sequence; video.requestRecoveryKeyFrame("test packet gap"); }
            if (i == 80) { video.setPaused(true); video.setPaused(false); }
            pushPicture(90000 + i*1500);
            std::this_thread::sleep_for(std::chrono::milliseconds(17));
        }
        auto stats = video.stats();
        require(stats.decodedFrames >= 110 && stats.decodeErrors == 0 && stats.queueFullDrops == 0,
                "recovery after loss or pause failed");
        std::cout << "decoded=" << stats.decodedFrames << " gaps=" << stats.rtpGaps << std::endl;
    }
    video.stop();
    require(!video.latestMacFrame(), "stop clears decoded picture");
    std::cout << "PASS: " << width << "x" << height << " RTP -> VideoToolbox IOSurface -> Metal\n";
}

void audioTest() {
    SDL_SetHint(SDL_HINT_AUDIO_DRIVER, "dummy");
    levelup::audio::AudioPlayer player;
    require(player.start(), "create SDL audio stream");
    int error = 0;
    auto* encoder = opus_encoder_create(48000, 2, OPUS_APPLICATION_AUDIO, &error);
    require(encoder, "create Opus test encoder");
    const std::array<opus_int16, 480 * 2> silence{};
    std::array<unsigned char, 1500> packet{};
    const int count = opus_encode(encoder, silence.data(), 480, packet.data(), packet.size());
    opus_encoder_destroy(encoder);
    require(count > 0, "encode Opus silence");
    const auto began = std::chrono::steady_clock::now();
    for (uint16_t seq = 1; seq <= 150; seq += 3) {
        std::this_thread::sleep_until(began + std::chrono::milliseconds((seq - 1) * 10));
        // Deliver 30 ms in one burst, with the last two packets reordered.
        for (uint16_t n : {seq, static_cast<uint16_t>(seq + 2), static_cast<uint16_t>(seq + 1)}) {
            if (n != 60)
                player.pushOpusPacket(packet.data(), count, n);
        }
    }
    require(player.decodedPackets() >= 130, "paced Opus decoded and queued PCM to SDL");
    require(player.concealedPackets() == 1, "recover the intentionally missing Opus packet");
    require(player.underruns() == 0, "no underruns during bursty 10 ms Opus delivery");
    player.setPaused(true);
    require(player.isPaused() && player.latencyMs() == 0, "pause clears queued audio");
    player.setPaused(false);
    player.stop();
    std::cout << "PASS: bursty Opus -> buffered SDL device with one concealed packet and no underruns\n";
}
}

int main() {
    try {
        videoTest(128, 96, 60);
        videoTest(1920, 1080, 60);
        audioTest();
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
