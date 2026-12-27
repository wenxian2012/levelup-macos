#include "levelup/rumble_switch.hpp"
#include "levelup/crypto_util.hpp"
#include "levelup/log.hpp"

#include <SDL3/SDL.h>
#include <algorithm>
#include <cmath>

namespace levelup::input {
namespace {

bool supportsRumble(SDL_Gamepad* pad) {
    return SDL_GetBooleanProperty(SDL_GetGamepadProperties(pad),
                                  SDL_PROP_GAMEPAD_CAP_RUMBLE_BOOLEAN, false);
}

uint16_t motor(float amplitude) {
    return static_cast<uint16_t>(std::lround(std::clamp(amplitude, 0.f, 1.f) * 65535.f));
}

// The UI thread owns controller handles, including hot plugs.
// Use the same enumeration order as MacStreamInput and never cache a borrowed pointer.
SDL_Gamepad* firstOpenGamepad() {
    int count = 0;
    auto* ids = SDL_GetGamepads(&count);
    SDL_Gamepad* pad = nullptr;
    for (int i = 0; i < count && !pad; ++i)
        pad = SDL_GetGamepadFromID(ids[i]);
    SDL_free(ids);
    return pad;
}

uint64_t previewUntil = 0;

} // namespace

std::string testMacRumble(bool enabled, int strengthPercent) {
    if (!enabled || strengthPercent <= 0) return "请开启手柄震动并调高强度";
    auto* pad = firstOpenGamepad();
    if (!pad) return "未检测到手柄，请连接后重试";
    if (!supportsRumble(pad)) return "当前手柄或连接模式不支持震动";
    const auto strength = std::clamp(strengthPercent, 0, 100) / 100.f;
    if (!SDL_RumbleGamepad(pad, motor(0.55f * strength), motor(0.35f * strength), 320)) {
        logWarn(std::string("[Rumble] test failed: ") + SDL_GetError());
        return "震动指令发送失败，请重新连接手柄";
    }
    previewUntil = SDL_GetTicks() + 320;
    return "已发送短震动指令";
}

void playMacUiPulse(const UiHapticPulse& pulse) {
    if (!SDL_IsMainThread() || pulse.durationMs <= 0) return;
#ifndef LEVELUP_NATIVE
    if (!SDL_GetKeyboardFocus()) return;
#endif
    const auto now = SDL_GetTicks();
    if (now < previewUntil) return;
    auto* pad = firstOpenGamepad();
    if (!pad || !supportsRumble(pad)) return;
    // Ignore programmatic focus changes and keyboard/mouse navigation.
    bool pressed = false;
    for (int i = 0; i < SDL_GAMEPAD_BUTTON_COUNT && !pressed; ++i)
        pressed = SDL_GetGamepadButton(pad, static_cast<SDL_GamepadButton>(i));
    if (!pressed && std::abs(int(SDL_GetGamepadAxis(pad, SDL_GAMEPAD_AXIS_LEFTX))) < 12000 &&
                    std::abs(int(SDL_GetGamepadAxis(pad, SDL_GAMEPAD_AXIS_LEFTY))) < 12000)
        return;
    // Give eccentric motors time to spin up for short Switch HD haptic pulses.
    if (SDL_RumbleGamepad(pad, motor(pulse.ampLow), motor(pulse.ampHigh),
                          std::max(45, pulse.durationMs)))
        previewUntil = now + std::max(45, pulse.cooldownMs);
}

MacRumbleStats RumbleSwitch::macStats() const {
    std::lock_guard lock(m_mu);
    return m_macStats;
}

void RumbleSwitch::pollMacRumble(SDL_Gamepad* pad, bool active) {
    // The RTC callback only updates the coalescer. SDL owns this handle on the
    // window thread, so a disconnect cannot race an output on a stale handle.
    const auto id = pad && SDL_GamepadConnected(pad) ? SDL_GetGamepadID(pad) : 0;
    const bool changed = id != m_macPadId;
    if (changed) {
        m_macPadId = id;
        m_macLow = m_macHigh = 0;
        m_active.store(false);
    }
    const auto now = SDL_GetTicks();
    bool send = false;
    {
        std::lock_guard lock(m_mu);
        if (changed || (id && m_macStats.capability < 0))
            m_macStats.capability = id ? int(supportsRumble(pad)) : -1;
        auto& state = m_coalescers[0];
        if (!active || !m_running.load() || m_overlayPaused.load() || m_macStats.capability != 1) {
            state.reset();
            send = m_macLow || m_macHigh;
            m_macLow = m_macHigh = 0;
        } else {
            float low = 0.f, high = 0.f;
            if (state.tick(unixMillisNow(), low, high)) {
                const auto nextLow = motor(low), nextHigh = motor(high);
                send = nextLow != m_macLow || nextHigh != m_macHigh;
                m_macLow = nextLow;
                m_macHigh = nextHigh;
            }
        }
    }
    // Renew a bounded pulse while the coalescer is active. Its 3 s watchdog
    // handles a missing cloud stop packet even when the last amplitudes repeat.
    const bool driving = m_macLow || m_macHigh;
    if (!id || (!send && (!driving || now < m_macRefresh))) return;
    const bool ok = SDL_RumbleGamepad(pad, m_macLow, m_macHigh, driving ? 500 : 0);
    m_macRefresh = now + 200;
    const bool wasActive = m_active.exchange(ok && driving);
    std::lock_guard lock(m_mu);
    if (!ok) {
        if (++m_macStats.errors == 1)
            logWarn(std::string("[Rumble] output failed: ") + SDL_GetError());
    } else if (driving && (send || !wasActive)) {
        ++m_macStats.accepted;
    }
}

} // namespace levelup::input
