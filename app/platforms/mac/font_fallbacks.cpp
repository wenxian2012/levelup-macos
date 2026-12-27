#include "font_fallbacks.hpp"

#include "levelup/log.hpp"

#include <borealis/extern/nanovg/nanovg.h>

namespace levelup::ui {
namespace {

bool addFallback(NVGcontext* context, int regular, const char* name,
                 const std::filesystem::path& path, int face = 0) {
    std::error_code error;
    if (std::filesystem::file_size(path, error) == 0 || error)
        return false;
    const int font = nvgCreateFontAtIndex(context, name, path.c_str(), face);
    return font >= 0 && nvgAddFallbackFontId(context, regular, font) != 0;
}

} // namespace

void installMacFontFallbacks(NVGcontext* context, int regular,
                             const std::filesystem::path& resourceRoot) {
    if (!context || regular < 0)
        return;

    // Face 0 of the macOS Heiti collection is Traditional Chinese.
    // Face 1 supplies Simplified Chinese shapes for the LevelUp interface.
    const char* chinese = "levelup-macos-chinese";
    if (addFallback(context, regular, chinese, "/System/Library/Fonts/STHeiti Light.ttc", 1) ||
        addFallback(context, regular, chinese, "/System/Library/Fonts/STHeiti Medium.ttc", 1) ||
        addFallback(context, regular, chinese, "/System/Library/Fonts/Supplemental/Arial Unicode.ttf")) {
        logInfo("[Fonts] macOS Simplified Chinese fallback ready");
    } else {
        logWarn("[Fonts] macOS Chinese fallback unavailable");
    }

    if (addFallback(context, regular, "levelup-macos-symbols", "/System/Library/Fonts/Apple Symbols.ttf"))
        logInfo("[Fonts] macOS keyboard and symbol fallback ready");
    else
        logWarn("[Fonts] macOS symbol fallback unavailable");

    // NanoVG renders outline glyphs. The system color emoji font uses bitmaps.
    if (addFallback(context, regular, "levelup-macos-emoji", resourceRoot / "font/NotoEmoji.ttf"))
        logInfo("[Fonts] Noto Emoji fallback ready");
    else
        logWarn("[Fonts] Noto Emoji fallback unavailable");
}

} // namespace levelup::ui
