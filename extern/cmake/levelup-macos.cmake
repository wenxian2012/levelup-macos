# Build only the LevelUp application and the platform services it uses.
if (NOT BUNDLE_MACOS_APP OR NOT USE_SDL3 OR NOT CMAKE_OSX_ARCHITECTURES STREQUAL "arm64")
    message(FATAL_ERROR "The LevelUp macOS target requires an arm64 SDL3 application bundle")
endif ()

enable_language(OBJCXX)
set(CMAKE_POLICY_DEFAULT_CMP0077 NEW)
set(BUILD_SHARED_LIBS OFF)
set(NO_EXAMPLES ON)
set(NO_TESTS ON)
set(OPENSSL_USE_STATIC_LIBS ON)
set(LEVELUP_RTC_SOURCE_DIR "${CMAKE_SOURCE_DIR}/build/macos-deps/libdatachannel"
    CACHE PATH "Pinned libdatachannel source tree with its submodules")
if (NOT EXISTS "${LEVELUP_RTC_SOURCE_DIR}/deps/json/include/nlohmann/json.hpp")
    message(FATAL_ERROR "Initialize the macOS dependencies with scripts/build-macos.sh")
endif ()

find_package(CURL REQUIRED)
find_package(OpenSSL REQUIRED)
find_package(ZLIB REQUIRED)
find_path(LEVELUP_OPUS_INCLUDE_DIR opus/opus.h REQUIRED)
find_library(LEVELUP_OPUS_LIBRARY NAMES libopus.a opus REQUIRED)
add_subdirectory("${LEVELUP_RTC_SOURCE_DIR}" "${CMAKE_BINARY_DIR}/libdatachannel" EXCLUDE_FROM_ALL)
if (LEVELUP_NATIVE)
    set(SDL_SHARED OFF CACHE BOOL "" FORCE)
    set(SDL_STATIC ON CACHE BOOL "" FORCE)
    set(SDL_TEST_LIBRARY OFF CACHE BOOL "" FORCE)
    add_subdirectory(extern/borealis/library/lib/extern/SDL3 EXCLUDE_FROM_ALL)
else()
    add_subdirectory(extern/borealis/library EXCLUDE_FROM_ALL)
endif()

# Keep adjustments to the pinned dependencies in the build tree.
function(levelup_macos_replace_source target source original replacement)
    get_target_property(source_dir "${target}" SOURCE_DIR)
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${source_dir}/${source}")
    set(original_source "${source_dir}/${source}")
    file(READ "${original_source}" source_text)
    string(FIND "${source_text}" "${original}" match)
    if (match EQUAL -1)
        message(FATAL_ERROR "The LevelUp macOS patch no longer matches ${original_source}")
    endif ()
    string(REPLACE "${original}" "${replacement}" source_text "${source_text}")
    get_filename_component(source_name "${source}" NAME)
    set(patched "${CMAKE_BINARY_DIR}/macos-patches/${source_name}")
    file(CONFIGURE OUTPUT "${patched}" CONTENT "@source_text@" @ONLY)

    get_target_property(sources "${target}" SOURCES)
    list(REMOVE_ITEM sources "${source}" "${original_source}")
    list(APPEND sources "${patched}")
    # Target SOURCES lists may be relative to the directory that defined the target.
    set_property(TARGET "${target}" PROPERTY SOURCES "${sources}")
    if (target STREQUAL "datachannel")
        set_property(SOURCE "${patched}" TARGET_DIRECTORY datachannel APPEND
            PROPERTY COMPILE_OPTIONS "-iquote${source_dir}/src/impl")
    endif ()
endfunction()

if (NOT LEVELUP_NATIVE)
levelup_macos_replace_source(borealis lib/platforms/desktop/desktop_darwin.mm
    [=[        if (!runLoopImpl())
        {
            [sender invalidate];
            [NSApp stop:nil];
        }]=]
    [=[        // SDL teardown can run AppKit's loop before runLoopImpl returns.
        static bool inIteration = false;
        if (inIteration)
            return;
        struct ResetIteration { bool& state; ~ResetIteration() { state = false; } };
        inIteration = true;
        const ResetIteration reset{inIteration};
        if (!runLoopImpl())
        {
            [sender invalidate];
            [NSApp stop:nil];
            // stop: was invoked from a display-link callback, outside sendEvent:.
            // Wake the event pump so [NSApp run] can observe the stop request.
            [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined
                location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0
                context:nil subtype:0 data1:0 data2:0] atStart:YES];
        }]=])
levelup_macos_replace_source(borealis lib/platforms/sdl/sdl_video.cpp
    [=[nvgCreateMTL(metalLayer, NVG_STENCIL_STROKES | NVG_ANTIALIAS);]=]
    [=[nvgCreateMTL(metalLayer, NVG_STENCIL_STROKES | NVG_ANTIALIAS | NVG_DOUBLE_BUFFER);]=])
endif()
levelup_macos_replace_source(datachannel src/impl/track.cpp
    [=[		if (!transport)
			throw std::runtime_error("Track is not open");]=]
    [=[		if (!transport) {
			// A periodic RTCP report can race the remote transport closing.
			if (message->type == Message::Control)
				return false;
			throw std::runtime_error("Track is not open");
		}]=])

if (LEVELUP_NATIVE)
    include("${CMAKE_CURRENT_LIST_DIR}/levelup-native.cmake")
    return()
endif()

file(GLOB LEVELUP_SOURCES CONFIGURE_DEPENDS app/src/levelup/*.cpp app/src/levelup/ui/*.cpp)
set_source_files_properties(app/platforms/mac/video_renderer.mm tests/test_macos_media.mm PROPERTIES
    COMPILE_OPTIONS "-fobjc-arc")
add_executable(LevelUp MACOSX_BUNDLE app/src/main.cpp ${LEVELUP_SOURCES}
    app/platforms/mac/video_decoder.cpp app/platforms/mac/video_renderer.mm
    app/platforms/mac/stream_input.cpp app/platforms/mac/mac_rumble.cpp app/platforms/mac/font_fallbacks.cpp)
set_target_properties(LevelUp PROPERTIES
    CXX_STANDARD 20
    CXX_STANDARD_REQUIRED ON
    MACOSX_BUNDLE_INFO_PLIST "${CMAKE_SOURCE_DIR}/app/platforms/mac/Info.plist.in"
    MACOSX_BUNDLE_BUNDLE_NAME "LevelUp"
    MACOSX_BUNDLE_GUI_IDENTIFIER "io.github.john-l-cn.levelup"
    MACOSX_BUNDLE_BUNDLE_VERSION "${LEVELUP_VERSION}"
    MACOSX_BUNDLE_SHORT_VERSION_STRING "${LEVELUP_VERSION}"
    MACOSX_BUNDLE_ICON_FILE "LevelUp.icns")
target_compile_definitions(LevelUp PRIVATE
    LEVELUP_ENABLE_WEBRTC=1 LEVELUP_USE_BRLS_LOG=1 LEVELUP_MACOS=1
    SDL_ENABLE_OLD_NAMES APP_VERSION="${LEVELUP_VERSION}" BRLS_I18N_PREFIX="main/")
target_include_directories(LevelUp PRIVATE app/src app/include app/platforms/mac
    "${LEVELUP_RTC_SOURCE_DIR}/deps/json/include" "${LEVELUP_OPUS_INCLUDE_DIR}")
target_link_libraries(LevelUp PRIVATE borealis LibDataChannel::LibDataChannel
    CURL::libcurl OpenSSL::Crypto ZLIB::ZLIB "${LEVELUP_OPUS_LIBRARY}"
    "-framework CoreFoundation" "-framework CoreMedia" "-framework CoreVideo"
    "-framework VideoToolbox" "-framework Metal")

add_custom_target(levelup-macos-resources ALL
    COMMAND "${CMAKE_COMMAND}" -E copy_directory "${PROJECT_RESOURCES}"
        "$<TARGET_BUNDLE_DIR:LevelUp>/Contents/Resources/resources"
    COMMAND "${CMAKE_COMMAND}" -E copy_directory "${CMAKE_SOURCE_DIR}/app/platforms/mac/fonts"
        "$<TARGET_BUNDLE_DIR:LevelUp>/Contents/Resources/resources/font"
    COMMAND "${CMAKE_COMMAND}" -E rm -f
        "$<TARGET_BUNDLE_DIR:LevelUp>/Contents/Resources/resources/font/icon.ttf"
        "$<TARGET_BUNDLE_DIR:LevelUp>/Contents/Resources/resources/font/font.ttf1.ttf"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different
        "${CMAKE_SOURCE_DIR}/app/platforms/mac/LevelUp.icns"
        "$<TARGET_BUNDLE_DIR:LevelUp>/Contents/Resources/LevelUp.icns"
    DEPENDS LevelUp VERBATIM)

add_executable(levelup-macos-media-test EXCLUDE_FROM_ALL
    tests/test_macos_media.mm app/platforms/mac/video_decoder.cpp app/platforms/mac/video_renderer.mm
    app/src/levelup/video_pipeline.cpp app/src/levelup/h264_depacketizer.cpp
    app/src/levelup/crypto_util.cpp app/src/levelup/audio_player.cpp)
set_target_properties(levelup-macos-media-test PROPERTIES CXX_STANDARD 20 CXX_STANDARD_REQUIRED ON OBJCXX_STANDARD 20)
target_compile_definitions(levelup-macos-media-test PRIVATE LEVELUP_MACOS=1)
target_include_directories(levelup-macos-media-test PRIVATE app/src app/platforms/mac "${LEVELUP_OPUS_INCLUDE_DIR}")
target_link_libraries(levelup-macos-media-test PRIVATE borealis "${LEVELUP_OPUS_LIBRARY}"
    "-framework CoreFoundation" "-framework CoreMedia" "-framework CoreVideo"
    "-framework VideoToolbox" "-framework Metal")

add_executable(levelup-macos-font-test EXCLUDE_FROM_ALL
    tests/test_macos_fonts.mm app/platforms/mac/font_fallbacks.cpp)
set_target_properties(levelup-macos-font-test PROPERTIES CXX_STANDARD 20 OBJCXX_STANDARD 20)
set_source_files_properties(tests/test_macos_fonts.mm PROPERTIES COMPILE_OPTIONS "-fobjc-arc")
target_include_directories(levelup-macos-font-test PRIVATE app/src app/platforms/mac)
target_link_libraries(levelup-macos-font-test PRIVATE borealis "-framework Metal")

add_executable(levelup-macos-store-test EXCLUDE_FROM_ALL
    tests/test_m5_store_search.cpp app/src/levelup/store.cpp app/src/levelup/api_client.cpp
    app/src/levelup/crypto_util.cpp)
set_target_properties(levelup-macos-store-test PROPERTIES CXX_STANDARD 20)
target_compile_options(levelup-macos-store-test PRIVATE -UNDEBUG)
target_compile_definitions(levelup-macos-store-test PRIVATE LEVELUP_MACOS=1 LEVELUP_NO_CURL=1)
target_include_directories(levelup-macos-store-test PRIVATE app/src "${LEVELUP_RTC_SOURCE_DIR}/deps/json/include")
target_link_libraries(levelup-macos-store-test PRIVATE SDL3::SDL3)

add_executable(levelup-macos-rumble-test EXCLUDE_FROM_ALL
    tests/test_macos_rumble.cpp app/platforms/mac/mac_rumble.cpp app/src/levelup/rumble_switch.cpp
    app/src/levelup/input_packet.cpp app/src/levelup/crypto_util.cpp)
set_target_properties(levelup-macos-rumble-test PROPERTIES CXX_STANDARD 20)
target_compile_definitions(levelup-macos-rumble-test PRIVATE LEVELUP_MACOS=1)
target_include_directories(levelup-macos-rumble-test PRIVATE app/src)
target_link_libraries(levelup-macos-rumble-test PRIVATE SDL3::SDL3)
