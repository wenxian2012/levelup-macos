#include "levelup/rumble_switch.hpp"
#include <SDL3/SDL.h>
#include <cstdlib>
#include <iostream>

using namespace levelup::input;

namespace {
void require(bool ok, const char* what) {
    if (!ok) {
        std::cerr << "FAILED: " << what << " (" << SDL_GetError() << ")\n";
        std::exit(1);
    }
}
struct Motors {
    int low = 0, high = 0;
    bool fail = false;
};
bool SDLCALL output(void* user, Uint16 low, Uint16 high) {
    auto& motors = *static_cast<Motors*>(user);
    if (motors.fail) return SDL_SetError("simulated rumble failure");
    motors.low = low;
    motors.high = high;
    return true;
}
} // namespace

int main() {
    require(SDL_Init(SDL_INIT_GAMEPAD), "init");
    Motors motors;
    SDL_VirtualJoystickDesc desc{};
    SDL_INIT_INTERFACE(&desc);
    desc.type = SDL_JOYSTICK_TYPE_GAMEPAD;
    desc.naxes = SDL_GAMEPAD_AXIS_COUNT;
    desc.nbuttons = SDL_GAMEPAD_BUTTON_COUNT;
    desc.userdata = &motors;
    desc.Rumble = output;
    auto id = SDL_AttachVirtualJoystick(&desc);
    auto* pad = SDL_OpenGamepad(id);
    require(pad, "virtual gamepad");
    require(testMacRumble(false, 100) == "请开启手柄震动并调高强度" && !motors.low, "preview disabled");
    require(testMacRumble(true, 100) == "已发送短震动指令" && motors.low && motors.high, "local preview");
    SDL_Delay(350);
    SDL_PumpEvents();
    require(!motors.low && !motors.high, "preview stops");

    const uint8_t packet[] = {6,2,10,0,31,0,0,0,7,0,255,0,128,0};
    RumbleEvent ev;
    require(parseRumble(packet, sizeof(packet), ev), "control packet");
    RumbleSwitch rumble;
    rumble.setPlayerVPadIds(7, 9);
    rumble.setStrengthPercent(50);
    rumble.start();
    const auto poll = [&] { rumble.pollMacRumble(pad, true); };
    const auto stopped = [&] { return !motors.low && !motors.high && !rumble.isActive(); };
    rumble.submit({9, 255, 255});
    poll();
    require(stopped(), "ignore player two");
    std::thread rtc([&] { rumble.submit(ev); });
    rtc.join();
    poll();
    require(motors.low == 32768 && motors.high == 16448 && rumble.isActive(), "two motors at 50%");
    require(rumble.macStats().accepted == 1 && rumble.macStats().requests == 1, "counters");
    rumble.submit({7,0,0});
    poll();
    require(stopped(), "stop packet");
    rumble.submit(ev);
    poll();
    rumble.setOverlayPaused(true);
    poll();
    require(stopped(), "overlay");
    rumble.submit(ev);
    rumble.setOverlayPaused(false);
    poll();
    require(stopped(), "no stale rumble on resume");
    rumble.submit(ev);
    poll();
    rumble.pollMacRumble(pad, false);
    require(stopped(), "focus lost");
    rumble.submit(ev);
    rumble.setStrengthPercent(0);
    poll();
    require(stopped(), "pending packet silenced");
    rumble.setStrengthPercent(100);
    rumble.submit({7, 12345, 45678});
    poll();
    require(motors.low == 12345 && motors.high == 45678, "16-bit values");
    rumble.setEnabled(false);
    poll();
    require(stopped(), "disabled");
    rumble.setEnabled(true);
    motors.fail = true;
    rumble.submit(ev);
    poll();
    require(rumble.macStats().errors == 1 && stopped(), "driver failure");
    motors.fail = false;
    SDL_Delay(220);
    poll();
    require(motors.low == 65535 && rumble.isActive() && rumble.macStats().accepted == 5, "retry");
    for (int i = 0; i < 31; ++i) {
        SDL_Delay(100);
        SDL_PumpEvents();
        poll();
        if (i == 8) require(rumble.isActive() && motors.low, "refresh");
    }
    require(stopped(), "watchdog");
    rumble.submit(ev);
    poll();
    require(SDL_DetachVirtualJoystick(id), "disconnect");
    rumble.pollMacRumble(nullptr, false);
    SDL_CloseGamepad(pad);
    require(!rumble.isActive() && rumble.macStats().capability == -1, "no pad");
    motors = {};
    id = SDL_AttachVirtualJoystick(&desc);
    pad = SDL_OpenGamepad(id);
    require(pad, "reconnect");
    poll();
    require(stopped(), "no stale output after reconnect");
    rumble.submit(ev);
    poll();
    require(motors.low, "resumed after reconnect");
    rumble.stop();
    poll();
    require(stopped(), "session stop");
    SDL_CloseGamepad(pad);
    SDL_DetachVirtualJoystick(id);
    desc.Rumble = nullptr;
    id = SDL_AttachVirtualJoystick(&desc);
    pad = SDL_OpenGamepad(id);
    require(pad, "gamepad without rumble");
    rumble.start();
    rumble.submit(ev);
    poll();
    require(stopped() && rumble.macStats().capability == 0 && rumble.macStats().errors == 0,
            "unsupported device");
    rumble.stop();
    SDL_CloseGamepad(pad);
    SDL_DetachVirtualJoystick(id);
    SDL_Quit();
    std::cout << "macOS SDL rumble tests passed\n";
}
