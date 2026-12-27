#pragma once
#include <SDL3/SDL.h>

#include <algorithm>
#include <utility>

#include "levelup/input_packet.hpp"

namespace levelup::input
{
inline GamepadState sampleGamepad(SDL_Gamepad* pad, bool invertY, bool swap)
{
    if (!pad)
        return {};
    GamepadState state;
    const std::pair<SDL_GamepadButton, uint16_t> buttons[] = {
        { SDL_GAMEPAD_BUTTON_SOUTH, swap ? kPadA : kPadB },
        { SDL_GAMEPAD_BUTTON_EAST, swap ? kPadB : kPadA },
        { SDL_GAMEPAD_BUTTON_WEST, swap ? kPadX : kPadY },
        { SDL_GAMEPAD_BUTTON_NORTH, swap ? kPadY : kPadX },
        { SDL_GAMEPAD_BUTTON_BACK, kPadBack },
        { SDL_GAMEPAD_BUTTON_START, kPadStart },
        { SDL_GAMEPAD_BUTTON_LEFT_STICK, kPadL3 },
        { SDL_GAMEPAD_BUTTON_RIGHT_STICK, kPadR3 },
        { SDL_GAMEPAD_BUTTON_LEFT_SHOULDER, kPadLB },
        { SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER, kPadRB },
        { SDL_GAMEPAD_BUTTON_DPAD_UP, kPadDPadUp },
        { SDL_GAMEPAD_BUTTON_DPAD_DOWN, kPadDPadDown },
        { SDL_GAMEPAD_BUTTON_DPAD_LEFT, kPadDPadLeft },
        { SDL_GAMEPAD_BUTTON_DPAD_RIGHT, kPadDPadRight },
    };
    for (const auto& [button, flag] : buttons)
    {
        if (SDL_GetGamepadButton(pad, button))
            state.buttons |= flag;
    }
    const auto axis = [pad](SDL_GamepadAxis index, bool flip = false) -> int16_t
    {
        const int value    = SDL_GetGamepadAxis(pad, index);
        const int adjusted = flip ? -value : value;
        return static_cast<int16_t>(std::clamp(adjusted, -32768, 32767));
    };
    state.lx           = axis(SDL_GAMEPAD_AXIS_LEFTX);
    state.ly           = axis(SDL_GAMEPAD_AXIS_LEFTY, !invertY);
    state.rx           = axis(SDL_GAMEPAD_AXIS_RIGHTX);
    state.ry           = axis(SDL_GAMEPAD_AXIS_RIGHTY, !invertY);
    state.leftTrigger  = std::max<int>(0, axis(SDL_GAMEPAD_AXIS_LEFT_TRIGGER)) * 255 / 32767;
    state.rightTrigger = std::max<int>(0, axis(SDL_GAMEPAD_AXIS_RIGHT_TRIGGER)) * 255 / 32767;
    return state;
}

} // namespace levelup::input
