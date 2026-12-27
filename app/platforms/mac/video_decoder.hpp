#pragma once

#include <CoreVideo/CoreVideo.h>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>

namespace levelup::video {

struct MacVideoFrame {
    explicit MacVideoFrame(CVPixelBufferRef image);
    ~MacVideoFrame();
    MacVideoFrame(const MacVideoFrame&) = delete;
    MacVideoFrame& operator=(const MacVideoFrame&) = delete;

    const CVPixelBufferRef pixels;
    const int width;
    const int height;
};

class MacVideoDecoder {
public:
    using Output = std::function<void(std::shared_ptr<const MacVideoFrame>)>;

    explicit MacVideoDecoder(Output output);
    ~MacVideoDecoder();

    bool submit(const uint8_t* annexB, size_t size, uint32_t rtpTimestamp, bool reset);

private:
    struct Impl;
    std::unique_ptr<Impl> m_impl;
};

} // namespace levelup::video
