if(POLICY CMP0131)
    cmake_policy(SET CMP0131 NEW)
endif()
enable_language(Swift)
set(mac "${CMAKE_SOURCE_DIR}/app/platforms/mac")
set(core "${CMAKE_SOURCE_DIR}/app/src/levelup")
set(core_sources api_client audio_player crypto_util h264_depacketizer input_packet net_readiness
    proto_lite rtc_session rumble_switch session_orchestrator store switch_input_bridge video_pipeline ytcx_client)
list(TRANSFORM core_sources PREPEND "${core}/")
list(TRANSFORM core_sources APPEND ".cpp")
add_library(LevelUpCore STATIC ${core_sources} ${mac}/video_decoder.cpp ${mac}/mac_rumble.cpp)
target_compile_features(LevelUpCore PUBLIC cxx_std_20)
target_compile_definitions(LevelUpCore PUBLIC LEVELUP_ENABLE_WEBRTC=1 LEVELUP_MACOS=1 LEVELUP_NATIVE=1)
target_include_directories(LevelUpCore PUBLIC app/src app/include ${mac}
    "${LEVELUP_RTC_SOURCE_DIR}/deps/json/include" "${LEVELUP_OPUS_INCLUDE_DIR}")
target_link_libraries(LevelUpCore PUBLIC SDL3::SDL3-static LibDataChannel::LibDataChannel
    CURL::libcurl OpenSSL::Crypto ZLIB::ZLIB "${LEVELUP_OPUS_LIBRARY}"
    "-framework CoreFoundation" "-framework CoreMedia" "-framework CoreVideo"
    "-framework VideoToolbox" "-framework Metal" "-framework MetalKit" "-framework AppKit"
    "-framework QuartzCore" "-framework CoreImage")
set_target_properties(LevelUpCore PROPERTIES OBJCXX_STANDARD 20)
target_sources(LevelUpCore PRIVATE ${mac}/Rendering/VideoSurface.mm)
target_compile_options(LevelUpCore PRIVATE "$<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>")
enable_testing()
function(native_test name source)
    add_executable(${name} EXCLUDE_FROM_ALL ${source})
    target_link_libraries(${name} PRIVATE LevelUpCore)
    target_compile_options(${name} PRIVATE -UNDEBUG "$<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>")
    set_target_properties(${name} PROPERTIES OBJCXX_STANDARD 20)
    add_test(NAME ${name} COMMAND ${name} WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}")
endfunction()
native_test(native-media tests/test_macos_media.mm)
native_test(native-store tests/test_m5_store_search.cpp)
native_test(native-rumble tests/test_macos_rumble.cpp)
target_sources(LevelUpCore PRIVATE ${mac}/Bridge/LevelUp.mm)
file(GLOB swift_files CONFIGURE_DEPENDS "${mac}/Native/*.swift")
add_executable(LevelUp MACOSX_BUNDLE ${swift_files})
# macOS releases are versioned independently of the upstream Switch client.
set(LEVELUP_MACOS_VERSION "1.1.0")
set_target_properties(LevelUp PROPERTIES Swift_LANGUAGE_VERSION 5
    MACOSX_BUNDLE_INFO_PLIST "${mac}/Info.plist.in"
    MACOSX_BUNDLE_BUNDLE_NAME "LevelUp"
    MACOSX_BUNDLE_GUI_IDENTIFIER "io.github.john-l-cn.levelup"
    MACOSX_BUNDLE_BUNDLE_VERSION "${LEVELUP_MACOS_VERSION}"
    MACOSX_BUNDLE_SHORT_VERSION_STRING "${LEVELUP_MACOS_VERSION}"
    MACOSX_BUNDLE_ICON_FILE "LevelUp.icns")
target_compile_options(LevelUp PRIVATE -parse-as-library -import-objc-header "${mac}/Bridge/LevelUp.h")
target_link_libraries(LevelUp PRIVATE "$<LINK_ONLY:LevelUpCore>" "-framework SwiftUI")
add_custom_target(levelup-native-resources ALL
    COMMAND "${CMAKE_COMMAND}" -E make_directory "$<TARGET_BUNDLE_DIR:LevelUp>/Contents/Resources/resources/levelup"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${PROJECT_RESOURCES}/levelup/games_library.json"
        "$<TARGET_BUNDLE_DIR:LevelUp>/Contents/Resources/resources/levelup/games_library.json"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${mac}/BannerFocus.json"
        "$<TARGET_BUNDLE_DIR:LevelUp>/Contents/Resources/BannerFocus.json"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${mac}/LevelUp.icns"
        "$<TARGET_BUNDLE_DIR:LevelUp>/Contents/Resources/LevelUp.icns"
    DEPENDS LevelUp VERBATIM)

native_test(native-journal tests/macos/journal.cpp)
native_test(native-protocol tests/test_m2_protocol.cpp)
native_test(native-input tests/test_m4_input_rumble.cpp)
native_test(native-jitter tests/test_m6_audio_jitter.cpp)
add_executable(native-workflow EXCLUDE_FROM_ALL ${swift_files} tests/macos/Workflow.swift)
set_target_properties(native-workflow PROPERTIES Swift_LANGUAGE_VERSION 5)
target_compile_options(native-workflow PRIVATE -parse-as-library -DOFFLINE_TESTS -import-objc-header "${mac}/Bridge/LevelUp.h")
target_link_libraries(native-workflow PRIVATE "$<LINK_ONLY:LevelUpCore>" "-framework SwiftUI")
add_test(NAME native-workflow COMMAND native-workflow WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}")
set_tests_properties(native-workflow PROPERTIES TIMEOUT 30)
add_custom_target(native-checks DEPENDS native-workflow native-media native-journal native-store
    native-rumble native-protocol native-input native-jitter)
