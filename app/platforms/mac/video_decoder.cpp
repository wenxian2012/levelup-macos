#include "video_decoder.hpp"

#include "levelup/log.hpp"

#include <CoreMedia/CoreMedia.h>
#include <VideoToolbox/VideoToolbox.h>

#include <algorithm>
#include <span>
#include <utility>
#include <vector>

namespace levelup::video {
namespace {

struct StartCode {
    size_t offset;
    size_t payload;
};

StartCode findStartCode(std::span<const uint8_t> data, size_t from) {
    for (size_t i = from + 2; i < data.size(); ++i) {
        if (data[i] == 1 && data[i - 1] == 0 && data[i - 2] == 0) {
            const size_t prefix = i - 2 > from && data[i - 3] == 0 ? 4 : 3;
            return {i + 1 - prefix, i + 1};
        }
    }
    return {data.size(), data.size()};
}

} // namespace

MacVideoFrame::MacVideoFrame(CVPixelBufferRef image)
    : pixels(CVPixelBufferRetain(image)),
      width(static_cast<int>(CVPixelBufferGetWidth(image))),
      height(static_cast<int>(CVPixelBufferGetHeight(image))) {}

MacVideoFrame::~MacVideoFrame() { CVPixelBufferRelease(pixels); }

struct MacVideoDecoder::Impl {
    explicit Impl(Output callback) : output(std::move(callback)) {}
    ~Impl() { close(); }

    void close() {
        if (session) {
            VTDecompressionSessionWaitForAsynchronousFrames(session);
            VTDecompressionSessionInvalidate(session);
            CFRelease(session);
            session = nullptr;
        }
        if (format) {
            CFRelease(format);
            format = nullptr;
        }
    }

    static void decoded(void* context, void*, OSStatus status, VTDecodeInfoFlags,
                        CVImageBufferRef pixels, CMTime, CMTime) {
        if (status != noErr || !pixels || CVPixelBufferGetPixelFormatType(pixels) != kCVPixelFormatType_32BGRA)
            return;

        const auto width = CVPixelBufferGetWidth(pixels);
        const auto height = CVPixelBufferGetHeight(pixels);
        if (width == 0 || height == 0 || width > 4096 || height > 4096)
            return;
        try {
            static_cast<Impl*>(context)->output(std::make_shared<MacVideoFrame>(pixels));
        } catch (const std::exception& error) {
            logWarn(std::string("[Video] VideoToolbox frame delivery failed: ") + error.what());
        }
    }

    bool open() {
        const uint8_t* parameters[] = {sps.data(), pps.data()};
        const size_t sizes[] = {sps.size(), pps.size()};
        OSStatus status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
            kCFAllocatorDefault, 2, parameters, sizes, 4, &format);
        if (status != noErr)
            return false;

        int pixelFormat = kCVPixelFormatType_32BGRA;
        auto number = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &pixelFormat);
        auto surface = CFDictionaryCreate(kCFAllocatorDefault, nullptr, nullptr, 0,
                                         &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void* pixelKeys[] = {kCVPixelBufferPixelFormatTypeKey, kCVPixelBufferMetalCompatibilityKey,
                                   kCVPixelBufferIOSurfacePropertiesKey};
        const void* pixelValues[] = {number, kCFBooleanTrue, surface};
        auto attributes = CFDictionaryCreate(kCFAllocatorDefault, pixelKeys, pixelValues, 3,
                                            &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void* decoderKeys[] = {kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder};
        const void* decoderValues[] = {kCFBooleanTrue};
        auto specification = CFDictionaryCreate(kCFAllocatorDefault, decoderKeys, decoderValues, 1,
                                                &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        VTDecompressionOutputCallbackRecord callback{&Impl::decoded, this};
        status = VTDecompressionSessionCreate(kCFAllocatorDefault, format, specification, attributes,
                                              &callback, &session);
        CFRelease(specification);
        CFRelease(attributes);
        CFRelease(surface);
        CFRelease(number);
        if (status != noErr) {
            close();
            logWarn("[Video] VideoToolbox session creation failed: " + std::to_string(status));
            return false;
        }
        VTSessionSetProperty(session, kVTDecompressionPropertyKey_RealTime, kCFBooleanTrue);
        CFTypeRef hardware = nullptr;
        VTSessionCopyProperty(session, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,
                              kCFAllocatorDefault, &hardware);
        logInfo(hardware == kCFBooleanTrue ? "[Video] VideoToolbox hardware decoder active"
                                          : "[Video] VideoToolbox session active, hardware acceleration unavailable");
        if (hardware)
            CFRelease(hardware);
        return true;
    }

    Output output;
    CMVideoFormatDescriptionRef format = nullptr;
    VTDecompressionSessionRef session = nullptr;
    std::vector<uint8_t> sps, pps, sampleBytes;
    uint32_t lastTimestamp = 0;
    int64_t presentationTicks = 0;
    bool hasTimestamp = false;
};

MacVideoDecoder::MacVideoDecoder(Output output) : m_impl(std::make_unique<Impl>(std::move(output))) {}
MacVideoDecoder::~MacVideoDecoder() = default;

bool MacVideoDecoder::submit(const uint8_t* annexB, size_t size, uint32_t rtpTimestamp, bool reset) {
    auto& decoder = *m_impl;
    const std::span<const uint8_t> data(annexB, size);
    auto& bytes = decoder.sampleBytes;
    bytes.clear();
    bool picture = false, idr = false, formatChanged = false;
    for (auto start = findStartCode(data, 0); start.payload < size;) {
        auto next = findStartCode(data, start.payload);
        const auto nal = data.subspan(start.payload, next.offset - start.payload);
        start = next;
        if (nal.empty())
            continue;
        const auto type = nal[0] & 0x1f;
        if (type == 7 || type == 8) {
            auto& parameter = type == 7 ? decoder.sps : decoder.pps;
            if (!std::ranges::equal(nal, parameter)) {
                parameter.assign(nal.begin(), nal.end());
                formatChanged = true;
            }
            continue;
        }
        idr |= type == 5;
        picture |= type >= 1 && type <= 5;
        const auto length = static_cast<uint32_t>(nal.size());
        bytes.insert(bytes.end(), {uint8_t(length >> 24), uint8_t(length >> 16),
                                   uint8_t(length >> 8), uint8_t(length)});
        bytes.insert(bytes.end(), nal.begin(), nal.end());
    }
    // An IDR starts a fresh reference chain. Drain pre-loss callbacks, but keep
    // the hardware session when the SPS/PPS and pixel format are unchanged.
    if (reset && idr && !formatChanged && decoder.session) {
        VTDecompressionSessionWaitForAsynchronousFrames(decoder.session);
        decoder.hasTimestamp = false;
    } else if (formatChanged || reset) {
        decoder.close();
        decoder.hasTimestamp = false;
    }
    if (!picture)
        return true;
    if (!decoder.session && (decoder.sps.empty() || decoder.pps.empty() || !decoder.open()))
        return false;

    CMBlockBufferRef block = nullptr;
    OSStatus status = CMBlockBufferCreateWithMemoryBlock(
        kCFAllocatorDefault, nullptr, bytes.size(), kCFAllocatorDefault, nullptr,
        0, bytes.size(), kCMBlockBufferAssureMemoryNowFlag, &block);
    if (status != noErr)
        return false;
    status = CMBlockBufferReplaceDataBytes(bytes.data(), block, 0, bytes.size());
    CMSampleBufferRef sample = nullptr;
    const size_t length = bytes.size();
    if (decoder.hasTimestamp)
        decoder.presentationTicks += static_cast<int32_t>(rtpTimestamp - decoder.lastTimestamp);
    decoder.hasTimestamp = true;
    decoder.lastTimestamp = rtpTimestamp;
    const CMSampleTimingInfo timing{kCMTimeInvalid, CMTimeMake(decoder.presentationTicks, 90000),
                                     kCMTimeInvalid};
    if (status == noErr)
        status = CMSampleBufferCreateReady(kCFAllocatorDefault, block, decoder.format,
                                          1, 1, &timing, 1, &length, &sample);
    CFRelease(block);
    if (status != noErr)
        return false;
    status = VTDecompressionSessionDecodeFrame(decoder.session, sample,
                 kVTDecodeFrame_EnableAsynchronousDecompression, nullptr, nullptr);
    CFRelease(sample);
    if (status == kVTInvalidSessionErr || status == kVTVideoDecoderMalfunctionErr)
        decoder.close();
    return status == noErr;
}

} // namespace levelup::video
