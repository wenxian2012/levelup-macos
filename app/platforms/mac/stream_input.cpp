#include "Gamepad.hpp"
#include "stream_input.hpp"

#include "levelup/session_orchestrator.hpp"

#include <algorithm>
#include <utility>

namespace levelup::input {
namespace {

uint16_t virtualKey(SDL_Scancode key) {
    if (key >= SDL_SCANCODE_A && key <= SDL_SCANCODE_Z)
        return 'A' + key - SDL_SCANCODE_A;
    if (key >= SDL_SCANCODE_1 && key <= SDL_SCANCODE_9)
        return '1' + key - SDL_SCANCODE_1;
    if (key >= SDL_SCANCODE_F1 && key <= SDL_SCANCODE_F12 && key != SDL_SCANCODE_F11)
        return 0x70 + key - SDL_SCANCODE_F1;
    switch (key) {
        case SDL_SCANCODE_0: return '0';
        case SDL_SCANCODE_BACKSPACE: return 0x08;
        case SDL_SCANCODE_TAB: return 0x09;
        case SDL_SCANCODE_RETURN: return 0x0D;
        case SDL_SCANCODE_SPACE: return 0x20;
        case SDL_SCANCODE_PAGEUP: return 0x21;
        case SDL_SCANCODE_PAGEDOWN: return 0x22;
        case SDL_SCANCODE_END: return 0x23;
        case SDL_SCANCODE_HOME: return 0x24;
        case SDL_SCANCODE_LEFT: return 0x25;
        case SDL_SCANCODE_UP: return 0x26;
        case SDL_SCANCODE_RIGHT: return 0x27;
        case SDL_SCANCODE_DOWN: return 0x28;
        case SDL_SCANCODE_INSERT: return 0x2D;
        case SDL_SCANCODE_DELETE: return 0x2E;
        case SDL_SCANCODE_LSHIFT: case SDL_SCANCODE_RSHIFT: return kVkShift;
        case SDL_SCANCODE_LCTRL: case SDL_SCANCODE_RCTRL: return kVkCtrl;
        case SDL_SCANCODE_LALT: case SDL_SCANCODE_RALT: return kVkAlt;
        default: return 0;
    }
}

constexpr uint8_t mouseCodes[] = {kMouseLeft, kMouseMiddle, kMouseRight};
constexpr SDL_MouseButtonFlags mouseMasks[] = {SDL_BUTTON_LMASK, SDL_BUTTON_MMASK, SDL_BUTTON_RMASK};

} // namespace

MacStreamInput::~MacStreamInput() {
    release();
    if (m_gamepad)
        SDL_CloseGamepad(m_gamepad);
}

void MacStreamInput::release() {
    m_session.pollMacRumble(m_gamepad, false);
    for (size_t i = 0; i < m_pressed.size(); ++i) {
        if (m_pressed[i])
            m_session.sendKeyboardKey(virtualKey(static_cast<SDL_Scancode>(i)), false);
    }
    m_pressed.fill(false);
    for (size_t i = 0; i < m_mouseButtons.size(); ++i) {
        if (m_mouseButtons[i])
            m_session.sendMacMouse(m_mouseX, m_mouseY, mouseCodes[i], false);
    }
    m_mouseButtons.fill(false);
    if (!(m_lastPad == GamepadState{}))
        m_session.sendMacGamepad({});
    m_lastPad = {};
    m_sentPointer = false;
    m_lastPadSend = 0;
}

bool MacStreamInput::poll(bool active, bool invertY, bool swap, int videoWidth, int videoHeight) {
    const bool* keyboard = SDL_GetKeyboardState(nullptr);
    const bool fullscreen = keyboard[SDL_SCANCODE_F11];
    if (fullscreen && !m_fullscreenHeld) {
        if (auto* window = SDL_GetKeyboardFocus())
            SDL_SetWindowFullscreen(window, !(SDL_GetWindowFlags(window) & SDL_WINDOW_FULLSCREEN));
    }
    m_fullscreenHeld = fullscreen;
    if (!active) {
        release();
        m_menuHeld = keyboard[SDL_SCANCODE_ESCAPE];
        return false;
    }

    const auto now = SDL_GetTicks();
    if (m_gamepad && !SDL_GamepadConnected(m_gamepad)) {
        m_session.pollMacRumble(nullptr, false);
        SDL_CloseGamepad(m_gamepad);
        m_gamepad = nullptr;
        m_nextPadScan = 0;
    }
    if (!m_gamepad && now >= m_nextPadScan) {
        m_nextPadScan = now + 500;
        int count = 0;
        SDL_JoystickID* ids = SDL_GetGamepads(&count);
        for (int i = 0; i < count && !m_gamepad; ++i)
            m_gamepad = SDL_OpenGamepad(ids[i]);
        SDL_free(ids);
    }

    const auto state = sampleGamepad(m_gamepad, invertY, swap);
    const bool menu = keyboard[SDL_SCANCODE_ESCAPE] ||
        (state.buttons & (kPadBack | kPadStart)) == (kPadBack | kPadStart);
    const bool opened = menu && !m_menuHeld;
    m_menuHeld = menu;
    if (opened) {
        release();
        return true;
    }
    m_session.pollMacRumble(m_gamepad, true);
    if (!(state == m_lastPad) || (m_gamepad && now - m_lastPadSend >= 32)) {
        if (m_session.sendMacGamepad(state)) {
            m_lastPad = state;
            m_lastPadSend = now;
        }
    }

    const auto modifiers = SDL_GetModState();
    const uint8_t mod = ((modifiers & SDL_KMOD_SHIFT) ? kModShift : 0) |
                        ((modifiers & SDL_KMOD_CTRL) ? kModCtrl : 0) |
                        ((modifiers & SDL_KMOD_ALT) ? kModAlt : 0);
    for (size_t i = 0; i < m_pressed.size(); ++i) {
        const auto key = virtualKey(static_cast<SDL_Scancode>(i));
        if (!key || keyboard[i] == m_pressed[i])
            continue;
        if (m_session.sendKeyboardKey(key, keyboard[i], mod))
            m_pressed[i] = keyboard[i];
    }

    auto* window = SDL_GetKeyboardFocus();
    int width = 0, height = 0;
    if (!window || SDL_GetMouseFocus() != window ||
        !SDL_GetWindowSize(window, &width, &height) || width <= 0 || height <= 0)
        return false;
    float x, y;
    const auto buttons = SDL_GetMouseState(&x, &y);
    float pictureW = width, pictureH = height;
    if (videoWidth > 0 && videoHeight > 0) {
        const float scale = std::min(float(width) / videoWidth, float(height) / videoHeight);
        pictureW = videoWidth * scale;
        pictureH = videoHeight * scale;
    }
    const auto nx = uint16_t(65535 * std::clamp((x - (width - pictureW) / 2) / pictureW, 0.f, 1.f));
    const auto ny = uint16_t(65535 * std::clamp((y - (height - pictureH) / 2) / pictureH, 0.f, 1.f));
    if (!m_sentPointer || nx != m_mouseX || ny != m_mouseY) {
        if (m_session.sendMacMouse(nx, ny, 0, false)) {
            m_mouseX = nx;
            m_mouseY = ny;
            m_sentPointer = true;
        }
    }
    for (size_t i = 0; i < m_mouseButtons.size(); ++i) {
        const bool down = (buttons & mouseMasks[i]) != 0;
        if (down != m_mouseButtons[i] && m_session.sendMacMouse(nx, ny, mouseCodes[i], down))
            m_mouseButtons[i] = down;
    }
    return false;
}

} // namespace levelup::input
