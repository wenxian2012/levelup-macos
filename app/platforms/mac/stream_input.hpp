#pragma once

#include "levelup/input_packet.hpp"

#include <SDL3/SDL.h>
#include <array>
#include <cstdint>

namespace levelup {
class SessionOrchestrator;

namespace input {

class MacStreamInput {
public:
    explicit MacStreamInput(SessionOrchestrator& session) : m_session(session) {}
    ~MacStreamInput();

    // Run on the SDL window thread after it processes events. Returns true
    // when Escape or the controller's Back + Start combination opens the menu.
    bool poll(bool active, bool invertY, bool swapFaceButtons, int videoWidth, int videoHeight);
    void release();

private:
    SessionOrchestrator& m_session;
    SDL_Gamepad* m_gamepad = nullptr;
    GamepadState m_lastPad{};
    uint64_t m_nextPadScan = 0;
    uint64_t m_lastPadSend = 0;
    std::array<bool, SDL_SCANCODE_COUNT> m_pressed{};
    std::array<bool, 3> m_mouseButtons{};
    bool m_menuHeld = false;
    bool m_fullscreenHeld = false;
    bool m_sentPointer = false;
    uint16_t m_mouseX = 0, m_mouseY = 0;
};

} // namespace input
} // namespace levelup
