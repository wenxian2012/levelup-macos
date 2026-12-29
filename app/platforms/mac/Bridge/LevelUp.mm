#import "LevelUp.h"

#include <curl/curl.h>

#include <set>

#include "Gamepad.hpp"
#include "SessionJournal.hpp"
#include "levelup/crypto_util.hpp"
#include "levelup/session_orchestrator.hpp"
#include "levelup/store.hpp"
#include "video_decoder.hpp"

using namespace levelup;
using namespace levelup::input;
namespace
{
NSString* str(const std::string& s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }
NSArray<NSString*>* strings(const std::vector<std::string>& list)
{
    NSMutableArray* out = [NSMutableArray array];
    for (const auto& s : list)
        [out addObject:str(s)];
    return out;
}
NSData* encode(const nlohmann::json& value)
{
    auto text = value.dump(-1, ' ', false, nlohmann::json::error_handler_t::replace);
    return [NSData dataWithBytes:text.data() length:text.size()];
}
void mainAsync(dispatch_block_t block) { dispatch_async(dispatch_get_main_queue(), block); }
void work(dispatch_block_t block) { dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), block); }
}

@implementation LUCore
{
    Store _store;
    AppConfig _cfg;
    GamesLibrary _library;
    int _lock;
    SessionOrchestrator _session;
    bool _busy, _closing, _refreshing, _input, _neutral;
    std::atomic<unsigned> _login;
    SDL_Gamepad* _pad;
    GamepadState _last;
    uint64_t _scan, _sent;
    std::set<int> _keys, _buttons, _relativeButtons;
    bool _padActive;
    uint16_t _x, _y;
    double _sampleTime, _fps;
    uint64_t _frames;
    NSString* _game;
}
- (instancetype)init
{
    self = [super init];
    if (!self)
        return nil;
    _lock = -1;
    if (!_store.ensureDirectories())
        return self;
    _lock = open((_store.rootDir() + "/native.lock").c_str(), O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    if (_lock < 0)
        return self;
    if (flock(_lock, LOCK_EX | LOCK_NB))
    {
        close(_lock);
        _lock = -1;
        return self;
    }
    curl_global_init(CURL_GLOBAL_ALL);
    SDL_SetHint(SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, "1");
    SDL_Init(SDL_INIT_GAMEPAD);
    _cfg     = _store.loadConfig();
    _library = _store.loadLibrary();
    return self;
}
- (BOOL)ownsLock
{
    return _lock >= 0;
}
- (void)dealloc
{
    if (_pad)
        SDL_CloseGamepad(_pad);
    if (_lock >= 0)
        close(_lock);
}
- (BOOL)signedIn
{
    return !_cfg.cred.sessionKey.empty() && _cfg.cred.userId > 0;
}
- (NSString*)account
{
    if (!self.signedIn)
        return @"扫码登录";
    return _cfg.cred.nickName.empty() ? @"已登录" : str(_cfg.cred.nickName);
}
- (NSString*)pending
{
    SessionJournal journal(_store.rootDir(), _cfg.cred.userId);
    if (!journal.exists())
        return @"";
    auto id = journal.game();
    return id.empty() ? @"未知会话" : str(id);
}
- (NSDictionary*)settings
{
    return @{
        @"quality" : @(_cfg.videoProfile),
        @"volume" : @(_cfg.audioVolume),
        @"strength" : @(_cfg.rumbleStrength),
        @"rumble" : @(_cfg.rumbleEnabled),
        @"haptics" : @(_cfg.uiHapticEnabled),
        @"invert" : @(_cfg.invertStickY),
        @"layout" : @(_cfg.abxyLayoutMode),
        @"stats" : @(_cfg.showStatsHud),
        @"vq" : @(_cfg.vqFirst)
    };
}
- (BOOL)change:(NSString*)key value:(NSInteger)value
{
    auto next = _cfg;
    if ([key isEqual:@"quality"])
        next.videoProfile = normalizeVideoProfile(value);
    else if ([key isEqual:@"volume"])
        next.audioVolume = std::clamp<int>(value, 0, 100);
    else if ([key isEqual:@"strength"])
        next.rumbleStrength = std::clamp<int>(value, 0, 100);
    else if ([key isEqual:@"rumble"])
        next.rumbleEnabled = value;
    else if ([key isEqual:@"haptics"])
        next.uiHapticEnabled = value;
    else if ([key isEqual:@"invert"])
        next.invertStickY = value;
    else if ([key isEqual:@"layout"])
        next.abxyLayoutMode = normalizeAbxyLayoutMode(value);
    else if ([key isEqual:@"stats"])
        next.showStatsHud = value;
    else if ([key isEqual:@"vq"])
        next.vqFirst = value;
    else
        return NO;
    if (!_store.saveConfig(next))
        return NO;
    _cfg = next;
    if (_busy && !_closing && ![key isEqual:@"stats"])
    {
        _session.setAudioVolumePercent(next.audioVolume);
        _session.setRumbleEnabled(next.rumbleEnabled);
        _session.setRumbleStrengthPercent(next.rumbleStrength);
    }
    return YES;
}
- (NSString*)preview
{
    return str(testMacRumble(_cfg.rumbleEnabled, _cfg.rumbleStrength));
}
- (NSArray*)favorites
{
    return strings(_store.loadFavorites(_cfg.cred.userId));
}
- (NSArray*)recent
{
    NSMutableArray* out = [NSMutableArray array];
    for (auto& item : _store.loadRecent(_cfg.cred.userId))
        [out addObject:str(item.gameId)];
    return out;
}
- (BOOL)favorite:(NSString*)game
{
    std::vector<std::string> ids;
    return _store.toggleFavorite(_cfg.cred.userId, game.UTF8String, ids);
}
- (NSData*)catalog
{
    auto records = nlohmann::json::array();
    for (const auto& g : _library.games)
    {
        records.push_back({ { "id", g.gameId }, { "name", g.name }, { "full", g.fullName }, { "cover", g.coverUrl },
            { "landscape", g.titleUrl }, { "videoUrl", g.videoUrl },
            { "summary", g.description }, { "tags", g.categories } });
    }
    return encode(records);
}
- (NSString*)coverPath:(NSString*)game
{
    return str(_store.coverFilePath(game.UTF8String));
}
- (void)previewImageURL:(NSString*)game reply:(LUReply)reply
{
    // Public artwork only. Browsing previews needs neither account data nor a session.
    auto device = _cfg.deviceId;
    work(^{
        NSString* url = @"";
        try
        {
            api::Client client(device);
            api::GameDetailInfo detail;
            if (client.getGameDetailFull(game.UTF8String, detail) && detail.game.gameId == game.UTF8String)
                url = str(detail.previewImageUrl);
        }
        catch (const std::exception&)
        {
            // Keep the landscape cover when this game has no usable preview.
        }
        mainAsync(^{ reply(url); });
    });
}
- (NSArray*)search:(NSString*)query
{
    NSMutableArray* out = [NSMutableArray array];
    for (const auto& item : matchGames(_library.games, query.UTF8String))
        [out addObject:str(item.gameId)];
    return out;
}
// Only return display fields. Credentials and the phone number stay in the core.
- (void)loadProfile:(LUDataReply)reply
{
    auto config = _cfg;
    work(^{
        NSData* result = nil;
        try
        {
            api::Client client(config.deviceId, config.cred);
            api::UserInfo info;
            if (client.getUserInfo(info, nullptr, nullptr, 8) && info.userId > 0 && info.userId == config.cred.userId)
            {
                auto minutes = api::convertPowerToPeriodMinutes(info, videoProfileBillingTier(config.videoProfile));
                result       = encode({ { "name", info.nickName }, { "expiry", info.vipExpireTime }, { "headImg", info.headImg },
                          { "hasPower", info.hasPowerInfo }, { "idle", info.idleTime }, { "hp", info.hpPower },
                          { "mp", info.mpPower }, { "hpMinutes", minutes.hp }, { "mpMinutes", minutes.mp } });
            }
        }
        catch (const std::exception&)
        {
            // An incomplete or malformed response must not look like a zero balance.
        }
        mainAsync(^{
            const auto& active = self->_cfg.cred;
            reply(active.userId == config.cred.userId && active.sessionKey == config.cred.sessionKey ? result : nil);
        });
    });
}
- (void)playHistory:(NSString*)game reply:(LUDataReply)reply
{
    auto config = _cfg;
    work(^{
        NSData* result = nil;
        try
        {
            api::Client client(config.deviceId, config.cred);
            api::GameDetailInfo detail;
            if (client.getGameDetailFull(game.UTF8String, detail)
                && (detail.playedDuration > 0 || !detail.lastPlayTime.empty()))
                result = encode({ { "seconds", detail.playedDuration }, { "last", detail.lastPlayTime } });
        }
        catch (const std::exception&)
        {
            // Keep the local game visible if this individual history entry is unavailable.
        }
        mainAsync(^{ reply(self->_cfg.cred.userId == config.cred.userId ? result : nil); });
    });
}
- (void)syncLibrary:(LUReply)reply
{
    if (_refreshing)
    {
        reply(@"正在同步游戏库");
        return;
    }
    _refreshing   = true;
    auto config   = _cfg;
    auto prior    = _store.loadRecent(config.cred.userId);
    bool signedIn = self.signedIn;
    work(^{
        api::Client client(config.deviceId, config.cred);
        GamesLibrary updated;
        std::vector<RecentEntry> recent;
        bool gotRecent = false;
        try
        {
            // The recent channel is authoritative, including an empty list. No catalog filler.
            api::ListGamesResult history;
            if (signedIn && client.listGames(1, 100, history, nullptr, nullptr, "recent"))
            {
                std::set<std::string> seen;
                for (const auto& game : history.list)
                {
                    if (game.gameId.empty() || !seen.insert(game.gameId).second)
                        continue;
                    auto entry = std::find_if(
                        prior.begin(), prior.end(), [&](const auto& e) { return e.gameId == game.gameId; });
                    recent.push_back({ game.gameId, entry == prior.end() ? 0 : entry->playedAtUnix });
                    if (recent.size() >= Store::kMaxRecentGames)
                        break;
                }
                gotRecent = true;
            }
        }
        catch (const std::exception&)
        {
        }
        try
        {
            std::vector<api::GameListItem> list;
            for (int page = 1; page <= 50; ++page)
            {
                api::ListGamesResult data;
                if (!client.listGames(page, 100, data) || data.list.empty())
                    break;
                list.insert(list.end(), data.list.begin(), data.list.end());
                if (int(list.size()) >= data.count)
                {
                    // Keep the complete server order, without appending delisted cache entries.
                    updated = Store::mergeOnlineGames({}, list);
                    break;
                }
            }
        }
        catch (const std::exception&)
        {
        }
        mainAsync(^{
            self->_refreshing = false;
            if (self->_cfg.cred.userId != config.cred.userId || self->_cfg.cred.sessionKey != config.cred.sessionKey)
            {
                reply(@"");
                return;
            }
            bool saved = true;
            // A game may have received its first frame while the request was in flight.
            if (gotRecent && self->_store.loadRecent(config.cred.userId) == prior)
                saved = self->_store.saveRecent(config.cred.userId, recent);
            if (updated.games.empty())
            {
                reply(@"游戏库同步失败，正在使用本地缓存");
                return;
            }
            self->_library = updated;
            if (!self->_store.saveLibrary(updated) || !saved)
                reply(@"同步完成，缓存写入失败");
            else
                reply(signedIn && !gotRecent ? @"最近游玩同步失败，保留本机记录" : @"");
        });
    });
}
- (void)cancelLogin
{
    ++_login;
}
- (void)login:(void (^)(NSData*, NSString*, BOOL))reply
{
    if (_busy || _closing)
        return;
    unsigned ticket = ++_login;
    auto device     = _cfg.deviceId;
    work(^{
        api::Client client(device);
        api::QRCodeResult qr;
        std::string error;
        auto send = ^(NSData* image, NSString* message) {
            mainAsync(^{
                if (ticket == self->_login)
                    reply(image, message, NO);
            });
        };
        if (!client.getQRCode(qr, &error))
        {
            send(nil, @"二维码获取失败，请刷新");
            return;
        }
        auto bytes = base64Decode(qr.buffer);
        if (bytes.empty())
        {
            send(nil, @"二维码无效，请刷新");
            return;
        }
        send([NSData dataWithBytes:bytes.data() length:bytes.size()], @"请使用微信或 LevelUp App 扫码");
        for (int attempt = 0; attempt < 90 && ticket == self->_login; ++attempt)
        {
            std::this_thread::sleep_for(std::chrono::seconds(2));
            if (ticket != self->_login)
                return;
            api::LoginStateResult result;
            if (!client.pollQRCodeState(qr.codeId, result, &error))
                continue;
            if (result.state == 1)
                send(nil, @"已扫码，请在手机上确认");
            if (result.state != 2 || result.sessionKey.empty())
                continue;
            api::Credentials cred;
            cred.sessionKey = result.sessionKey;
            cred.ciKey      = result.ciKey;
            cred.secretKey  = result.secretKey;
            api::UserInfo info;
            if (!api::Client(device, cred).getUserInfo(info, &error) || info.userId <= 0)
            {
                send(nil, @"无法读取账号信息，请刷新重试");
                return;
            }
            cred.userId   = info.userId;
            cred.nickName = info.nickName;
            cred.mobile   = info.mobile;
            mainAsync(^{
                if (ticket != self->_login || self->_busy)
                    return;
                auto next = self->_cfg;
                if (next.cred.userId != cred.userId)
                {
                    next.lpUuid.clear();
                    next.lastPkgName = 0;
                }
                next.cred = cred;
                if (!self->_store.saveConfig(next))
                {
                    reply(nil, @"无法保存登录信息", NO);
                    return;
                }
                self->_cfg = next;
                reply(nil, @"登录成功", YES);
            });
            return;
        }
        send(nil, @"二维码已失效，请刷新");
    });
}
- (BOOL)begin:(NSString*)game
{
    if (_busy || _closing || !self.signedIn || self.pending.length || !game.length)
        return NO;
    auto found = std::find_if(
        _library.games.begin(), _library.games.end(), [&](const GameEntry& g) { return g.gameId == game.UTF8String; });
    if (found == _library.games.end())
        return NO;
    [self cancelLogin];
    _busy       = true;
    _game       = game;
    _frames     = 0;
    _fps        = -1;
    _sampleTime = CACurrentMediaTime();
    SessionLaunchConfig launch;
    launch.deviceId                       = _cfg.deviceId;
    launch.cred                           = _cfg.cred;
    launch.gameId                         = found->gameId;
    launch.gameName                       = found->name;
    std::tie(launch.width, launch.height) = resolveTargetResolution(false, _cfg.videoProfile);
    launch.maxFps                         = videoProfileMaxFps(_cfg.videoProfile);
    launch.videoLevel                     = videoProfileVideoLevel(_cfg.videoProfile);
    launch.billingTier                    = videoProfileBillingTier(_cfg.videoProfile);
    launch.vqFirst                        = _cfg.vqFirst;
    launch.dualPadAuto                    = false;
    launch.audioVolumePercent             = _cfg.audioVolume;
    launch.rumbleStrengthPercent          = _cfg.rumbleStrength;
    launch.rumbleEnabled                  = _cfg.rumbleEnabled;
    launch.invertStickY                   = _cfg.invertStickY;
    launch.swapAbXy                       = isGameXboxAbxy(_cfg.abxyLayoutMode);
    __weak LUCore* weakCore               = self;
    _session.setLearnedUnionCallback(
        [weakCore](const std::string& uuid, int64_t pkg)
        {
            auto value = uuid;
            mainAsync(^{
                LUCore* owner = weakCore;
                if (!owner || !owner->_busy)
                    return;
                owner->_cfg.lpUuid      = value;
                owner->_cfg.lastPkgName = pkg;
                owner->_store.saveConfig(owner->_cfg);
            });
        });
    _session.start(launch);
    return YES;
}
- (NSDictionary*)status
{
    if (!_busy || _closing)
        return @{};
    const auto snap = _session.stats();
    double now      = CACurrentMediaTime();
    if (now - _sampleTime >= 1)
    {
        _fps        = (snap.video.decodedFrames - _frames) / (now - _sampleTime);
        _frames     = snap.video.decodedFrames;
        _sampleTime = now;
    }
    if (snap.phase == SessionPhase::Failed)
    {
        NSString* reason = str(snap.errorText);
        if ([reason containsString:@"1001"] || [reason containsString:@"运行中"])
            reason = @"该账号已有游戏运行，请先在原设备结束。";
        return @{ @"error" : [NSString stringWithFormat:@"%@  %@", str(snap.stageText), reason] };
    }
    if (!snap.firstFrameDecoded)
        return @{ @"stage" : str(snap.stageText) };
    if (_game)
    {
        _store.recordRecent(_cfg.cred.userId, _game.UTF8String);
        _game = nil;
    }
    return @{
        @"playing" : @"1",
        @"width" : @(snap.video.width).stringValue,
        @"height" : @(snap.video.height).stringValue,
        @"fps" : [NSString stringWithFormat:@"%.0f", _fps],
        @"rttMs" : @(snap.rtc.rttMs).stringValue,
        @"lost" : @(snap.rtc.rtpPacketsLost).stringValue
    };
}
- (void)finish:(LUReply)reply
{
    if (!_busy || _closing)
        return;
    [self releaseControls];
    _closing = true;
    work(^{
        self->_session.stop();
        mainAsync(^{
            self->_busy = self->_closing = false;
            reply(self.pending.length ? @"未确认云端游戏已结束，请重试释放。" : @"");
        });
    });
}
- (void)retryRelease:(LUReply)reply
{
    if (_busy || _closing)
        return;
    auto cfg = _cfg;
    _closing = true;
    work(^{
        SessionJournal journal(self->_store.rootDir(), cfg.cred.userId);
        auto game = journal.game();
        std::string err;
        bool ok = !journal.exists()
            || (!game.empty() && api::Client(cfg.deviceId, cfg.cred).stopGame(game, &err, nullptr, 8, true)
                && journal.clear(game));
        mainAsync(^{
            self->_closing = false;
            reply(ok ? @"" : @"释放失败，请检查网络及登录状态后重试。");
        });
    });
}
- (void)render:(LUVideoSurface*)view
{
    if (!_busy || _closing)
        return;
    if (auto frame = _session.latestMacFrame())
        [view showFrame:frame->pixels];
}
- (void)suspend:(BOOL)hidden
{
    if (!_busy || _closing)
        return;
    if (hidden)
        [self releaseControls];
    _session.setBackgroundPowerSave(hidden);
    if (!hidden)
        _session.requestKeyFrame();
}
- (void)key:(int)vk down:(BOOL)pressed flags:(int)mod
{
    if (!_input || _closing || !vk)
        return;
    // A false result may mean queued data. Never replay a press or movement.
    // Keep uncertain releases for the next focus/mode cleanup.
    const bool sent = _session.sendKeyboardKey(vk, pressed, mod);
    if (pressed)
        _keys.insert(vk);
    else if (sent)
        _keys.erase(vk);
}
- (void)pointer:(double)x y:(double)y button:(int)button down:(BOOL)pressed
{
    if (!_input || _closing)
        return;
    _x = std::clamp(x, 0., 1.) * 65535;
    _y = std::clamp(y, 0., 1.) * 65535;
    const bool sent = _session.sendMacMouse(_x, _y, button, pressed);
    if (button)
    {
        if (pressed)
            _buttons.insert(button);
        else if (sent)
            _buttons.erase(button);
    }
}
- (void)moveByX:(int16_t)dx y:(int16_t)dy
{
    if (_input && !_closing)
        _session.sendMacDelta(dx, dy);
}
- (void)relativeButton:(int)button down:(BOOL)pressed
{
    if (!_input || _closing || button < kMouseLeft || button > kMouseRight)
        return;
    const bool sent = _session.sendMacButton(button, pressed);
    if (pressed)
        _relativeButtons.insert(button);
    else if (sent)
        _relativeButtons.erase(button);
}
- (void)scrollSteps:(int)steps
{
    if (!_input || _closing)
        return;
    for (int i = 0; i < std::abs(std::clamp(steps, -12, 12)); ++i)
        _session.sendMacWheel(steps);
}
- (void)releaseDesktopInput
{
    if (!_busy || _closing)
        return;
    for (int code : _keys)
        _session.sendKeyboardKey(code, false);
    for (int button : _buttons)
        _session.sendMacMouse(_x, _y, button, false);
    for (int button : _relativeButtons)
        _session.sendMacButton(button, false);
    _relativeButtons.clear();
    _keys.clear();
    _buttons.clear();
}
- (void)releaseControls
{
    if (!_busy || _closing)
        return;
    [self releaseDesktopInput];
    if (_input)
        _session.sendMacGamepad({});
    _last    = {};
    _input   = false;
    _neutral = false;
    _session.pollMacRumble(_pad, false);
    _session.setPausedForOverlay(true);
}
- (BOOL)controllerConnected
{
    return _pad && SDL_GamepadConnected(_pad);
}
- (BOOL)padActive { return _padActive; }
- (NSString*)controller
{
    const char* name = _pad ? SDL_GetGamepadName(_pad) : nullptr;
    return name ? str(name) : @"未连接手柄";
}
- (void)pulse
{
    if (_cfg.uiHapticEnabled && !_input)
        playMacUiPulse({ 0.11f, 160, 0.06f, 320, 48, 80, false });
}
- (NSInteger)poll:(BOOL)playing
{
    SDL_PumpEvents();
    SDL_FlushEvents(SDL_EVENT_FIRST, SDL_EVENT_LAST);
    auto now = SDL_GetTicks();
    if (_pad && !SDL_GamepadConnected(_pad))
    {
        if (_input)
        {
            _session.sendMacGamepad({});
            _session.pollMacRumble(_pad, false);
        }
        _last = {};
        _neutral = false;
        SDL_CloseGamepad(_pad);
        _pad  = nullptr;
        _scan = 0;
    }
    if (!_pad && now >= _scan)
    {
        _scan     = now + 500;
        int count = 0;
        auto* ids = SDL_GetGamepads(&count);
        for (int i = 0; i < count && !_pad; ++i)
            _pad = SDL_OpenGamepad(ids[i]);
        SDL_free(ids);
    }
    auto state = sampleGamepad(_pad, playing && _cfg.invertStickY,
        playing ? isGameXboxAbxy(_cfg.abxyLayoutMode) : isUiXboxAbxy(_cfg.abxyLayoutMode));
    _padActive = state.buttons || state.leftTrigger > 30 || state.rightTrigger > 30 ||
        std::abs(int(state.lx)) > 10000 || std::abs(int(state.ly)) > 10000 ||
        std::abs(int(state.rx)) > 10000 || std::abs(int(state.ry)) > 10000;
    if (playing && _busy && !_closing)
    {
        if (!_input)
        {
            _input = true;
            _session.setPausedForOverlay(false);
        }
        if ((state.buttons & (kPadBack | kPadStart)) == (kPadBack | kPadStart))
        {
            [self releaseControls];
            return -1;
        }
        if (!_neutral)
            _neutral = state.buttons == 0;
        if (!_neutral)
            state = {};
        _session.pollMacRumble(_pad, true);
        if (!(state == _last) || (_pad && now - _sent >= 32))
        {
            if (_session.sendMacGamepad(state))
            {
                _last = state;
                _sent = now;
            }
        }
        return 0;
    }
    if (_input)
        [self releaseControls];
    if (state.lx < -16000)
        state.buttons |= kPadDPadLeft;
    if (state.lx > 16000)
        state.buttons |= kPadDPadRight;
    if (state.ly > 16000)
        state.buttons |= kPadDPadUp;
    if (state.ly < -16000)
        state.buttons |= kPadDPadDown;
    return state.buttons;
}
@end
