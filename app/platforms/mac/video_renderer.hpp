#pragma once

#include <memory>

struct NVGcontext;

namespace levelup::video {

struct MacVideoFrame;

class MacVideoRenderer {
public:
    MacVideoRenderer();
    ~MacVideoRenderer();

    // Returns the NanoVG image for the latest GPU-converted frame.
    int update(NVGcontext* vg, const std::shared_ptr<const MacVideoFrame>& frame);
    void reset(NVGcontext* vg);

private:
    struct Impl;
    std::unique_ptr<Impl> m_impl;
};

} // namespace levelup::video
