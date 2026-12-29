import SwiftUI

struct PlayerProfile: Decodable {
  let name, expiry: String
  let headImg: String?
  let hasPower, idle: Bool
  let hp, mp, hpMinutes, mpMinutes: Int
}

struct PlayRecord: Decodable {
  let seconds: Int
  let last: String
  var duration: String {
    if seconds <= 0 { return "暂无时长" }
    if seconds < 60 { return "不足 1 分钟" }
    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes) 分钟" }
    return "\(minutes / 60) 小时" + (minutes % 60 == 0 ? "" : " \(minutes % 60) 分钟")
  }
}

struct PlayerPanel: View {
  let model: Library
  @State var player: Library.Player
  private func focused(_ index: Int) -> Bool { model.padMode && model.focus == index }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 12) {
        Avatar(url: model.avatarURL, size: 54)
        VStack(alignment: .leading, spacing: 4) {
          Text(model.account).font(.title.bold()).lineLimit(1).accessibilityAddTraits(.isHeader)
          if let p = player.profile, !p.expiry.isEmpty {
            Text("会员到期  \(p.expiry)").foregroundStyle(.secondary)
          } else {
            Text("个人中心").foregroundStyle(.secondary)
          }
        }
        Spacer()
        Button("刷新", systemImage: "arrow.clockwise") { model.profileAction(1) }
          .buttonStyle(RoundControl()).ring(focused(1), radius: 20)
          .disabled(player.profileBusy || !player.historyLoading.isEmpty)
        Button("完成") { model.dismiss() }.buttonStyle(ActionStyle()).ring(
          focused(0), radius: 20)
      }
      if let p = player.profile, p.hasPower {
        HStack(spacing: 12) {
          balance("HP", p.hp, p.hpMinutes, "heart.fill", .pink)
          balance("MP", p.mp, p.mpMinutes, "bolt.fill", .blue)
        }
        let quality = model.qualityLabel
        Text("预计可玩时长按\(p.idle ? "闲时" : "忙时")和当前画质（\(quality)）折算。")
          .font(.callout).foregroundStyle(.secondary)
      } else if player.profile != nil {
        Text("云端暂未返回余额信息").foregroundStyle(.secondary)
      } else {
        HStack {
          if player.profileBusy { ProgressView().controlSize(.small) }
          Text(player.profileBusy ? "正在获取账号信息…" : "无法获取账号信息，请稍后刷新或重新登录。")
        }.frame(maxWidth: .infinity, minHeight: 78).background(
          .quaternary, in: .rect(cornerRadius: 14))
      }
      HStack {
        Text("最近游玩").font(.title3.bold())
        Spacer()
        Text("本机收藏 \(model.favorites.count) 款").foregroundStyle(.secondary)
      }
      if player.historyGames.isEmpty {
        Text("暂无最近游玩记录").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 48)
      } else {
        VStack(spacing: 4) {
          ForEach(Array(player.historyGames.enumerated()), id: \.element.id) { i, game in
            Button {
              model.profileAction(i + 2)
            } label: {
              HStack(spacing: 12) {
                Poster(game: game, path: model.core.coverPath(game.id), radius: 4)
                  .frame(width: 32, height: 48)
                VStack(alignment: .leading, spacing: 4) {
                  Text(game.name).font(.headline).lineLimit(1)
                  if let record = player.history[game.id] {
                    Text(record.last.isEmpty ? "暂无上次游玩时间" : "上次游玩  \(record.last)")
                      .font(.callout).foregroundStyle(.secondary)
                  } else {
                    Text(player.historyLoading.contains(game.id) ? "正在查询…" : "暂无云端游玩数据")
                      .font(.callout).foregroundStyle(.secondary)
                  }
                }
                Spacer()
                if let record = player.history[game.id] {
                  Text(record.seconds > 0 ? "累计 \(record.duration)" : record.duration)
                    .monospacedDigit()
                }
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
              }.padding(.horizontal, 10).padding(.vertical, 5).contentShape(Rectangle())
            }.buttonStyle(.plain).ring(focused(i + 2))
          }
        }
      }
      Divider()
      HStack {
        if model.canReauthenticate {
          Button("重新扫码登录") { model.login() }.buttonStyle(.link)
            .ring(focused(model.profileActions - 1))
        } else {
          Text("结束游戏并确认释放后可重新登录").foregroundStyle(.secondary)
        }
        Spacer()
        Text("最近 3 款游戏的时长由云端提供").font(.caption).foregroundStyle(.secondary)
      }
    }
  }
  private func balance(
    _ title: String, _ points: Int, _ minutes: Int, _ icon: String, _ color: Color
  ) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Label(title + " 余额", systemImage: icon).foregroundStyle(color).font(.headline)
      HStack(alignment: .firstTextBaseline) {
        Text(points.formatted()).font(.title.bold()).monospacedDigit()
        Spacer()
        Text(minutes == 0 && points > 0 ? "不足 1 分钟" : "约 \(minutes) 分钟").foregroundStyle(.secondary)
      }
    }.padding(14).background(color.opacity(0.1), in: .rect(cornerRadius: 15))
  }
}
