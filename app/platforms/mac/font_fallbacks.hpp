#pragma once

#include <filesystem>

struct NVGcontext;

namespace levelup::ui {

// Install fallback fonts before creating any labels that use the regular face.
void installMacFontFallbacks(NVGcontext* context, int regular,
                             const std::filesystem::path& resourceRoot);

} // namespace levelup::ui
