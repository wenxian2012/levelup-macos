#include "font_fallbacks.hpp"

#include <borealis/extern/nanovg/nanovg_mtl.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>

#include <algorithm>
#include <array>
#include <cstdint>
#include <filesystem>
#include <iostream>

namespace {
constexpr int tile = 64;
using Pixels = std::array<uint8_t, tile * tile * 4>;

Pixels drawGlyph(NVGcontext* context, MNVGframebuffer* target, int font, const char* text) {
    mnvgBindFramebuffer(target);
    mnvgClearWithColor(context, nvgRGBA(0, 0, 0, 0));
    nvgBeginFrame(context, tile, tile, 1.0f);
    nvgFontFaceId(context, font);
    nvgFontSize(context, 35.0f);
    nvgTextAlign(context, NVG_ALIGN_LEFT | NVG_ALIGN_BASELINE);
    nvgFillColor(context, nvgRGBA(255, 255, 255, 255));
    nvgText(context, 8.0f, 47.0f, text, nullptr);
    nvgEndFrame(context);
    mnvgBindFramebuffer(nullptr);

    id<MTLCommandQueue> queue = (__bridge id<MTLCommandQueue>)mnvgCommandQueue(context);
    id<MTLCommandBuffer> fence = [queue commandBuffer];
    [fence commit];
    [fence waitUntilCompleted];
    Pixels output{};
    mnvgReadPixels(context, target->image, 0, 0, tile, tile, output.data());
    return output;
}

bool checkFonts(const std::filesystem::path& resources) {
    CAMetalLayer* layer = [CAMetalLayer layer];
    layer.device = MTLCreateSystemDefaultDevice();
    layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    auto* context = nvgCreateMTL((__bridge void*)layer, NVG_ANTIALIAS);
    if (!context)
        return false;
    auto* target = mnvgCreateFramebuffer(context, tile, tile, 0);
    const auto regularPath = resources / "font/switch_font.ttf";
    const int bare = nvgCreateFont(context, "bare", regularPath.c_str());
    const int regular = nvgCreateFont(context, "regular", regularPath.c_str());
    const int controller = nvgCreateFont(context, "controller", (resources / "font/switch_icons.ttf").c_str());
    const int material = nvgCreateFont(context, "material", (resources / "material/MaterialIcons-Regular.ttf").c_str());
    bool passed = target && bare >= 0 && regular >= 0 && controller >= 0 && material >= 0;
    if (passed) {
        nvgAddFallbackFontId(context, regular, controller);
        nvgAddFallbackFontId(context, regular, material);
        levelup::ui::installMacFontFallbacks(context, regular, resources);
        const struct { const char* glyph; const char* fallback; } glyphs[] = {
            {"戏", "levelup-macos-chinese"}, {"设", "levelup-macos-chinese"},
            {"时", "levelup-macos-chinese"}, {"⏎", "levelup-macos-symbols"},
            {"💀", "levelup-macos-emoji"}, {"📢", "levelup-macos-emoji"},
            {"\uE0E0", "controller"}, {"\uE0E1", "controller"}, {"\uE8B6", "material"},
        };
        for (const auto& [glyph, fallback] : glyphs) {
            const int referenceFont = nvgFindFont(context, fallback);
            if (referenceFont < 0) {
                passed = false;
                std::cerr << "Font not loaded: " << fallback << '\n';
                continue;
            }
            const auto output = drawGlyph(context, target, regular, glyph);
            const auto expected = drawGlyph(context, target, referenceFont, glyph);
            const auto missing = drawGlyph(context, target, bare, glyph);
            const bool visible = std::ranges::any_of(output, [](uint8_t byte) { return byte != 0; });
            const bool match = visible && output == expected && output != missing;
            if (!match)
                std::cerr << "Unexpected pixels for " << glyph << " from " << fallback << '\n';
            passed &= match;
        }
    }
    if (target)
        mnvgDeleteFramebuffer(target);
    nvgDeleteMTL(context);
    return passed;
}
}

int main(int argc, char** argv) {
    @autoreleasepool {
        if (argc != 2) {
            std::cerr << "Pass the LevelUp bundle's Contents/Resources/resources directory\n";
            return 2;
        }
        if (!checkFonts(argv[1]))
            return 1;
        std::cout << "PASS: Metal renders Simplified Chinese, Return, emoji, controller and Material icons\n";
        return 0;
    }
}
