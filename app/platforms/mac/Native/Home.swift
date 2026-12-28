import SwiftUI

struct HomeBackdrop: View {
  let model: Library
  let game: Game
  @Environment(\.accessibilityReduceMotion) private var reduced
  var body: some View {
    let shade = Color(red: 0.035, green: 0.043, blue: 0.06)
    return Color.black
      .overlay { HomeImage(game: game, core: model.core, background: true) }
      .overlay { PreviewVideo(preview: model.preview) }
      .overlay {
        ZStack {
          LinearGradient(stops: [
            .init(color: shade.opacity(0.86), location: 0),
            .init(color: shade.opacity(0.61), location: 0.27),
            .init(color: shade.opacity(0.07), location: 0.63),
            .init(color: shade.opacity(0.05), location: 1),
          ], startPoint: .leading, endPoint: .trailing)
          LinearGradient(stops: [
            .init(color: shade.opacity(0.84), location: 0),
            .init(color: shade.opacity(0.34), location: 0.12),
            .init(color: .clear, location: 0.24),
            .init(color: .clear, location: 0.36),
            .init(color: shade.opacity(0.5), location: 0.49),
            .init(color: shade.opacity(0.91), location: 0.64),
            .init(color: shade, location: 1),
          ], startPoint: .top, endPoint: .bottom)
        }.opacity(model.preview.expanded ? 0 : 1)
         .animation(reduced ? nil : .easeOut(duration: 0.2), value: model.preview.expanded)
      }
      .allowsHitTesting(false)
  }
}

struct HomeLayout {
  static let ratio: CGFloat = 460.0 / 215
  let margin, width, heroHeight, heading, bottom, availableWidth: CGFloat
  init(size: CGSize, console: Bool, rows: Int) {
    margin = console ? 46 : 38
    availableWidth = size.width - margin * 2
    heading = console ? 42 : 38
    bottom = console ? 22 : 24
    let minimum: CGFloat = console ? 180 : 156
    let count = CGFloat(max(1, rows))
    let available = (size.height - bottom - minimum) / count - heading - 18
    let columns: CGFloat = console ? 4.4 : 5
    width = max(
      145, min((availableWidth + 16) / columns - 16, available * Self.ratio, console ? 366 : 298))
    heroHeight = max(minimum, size.height - bottom - count * (width / Self.ratio + heading + 18))
  }
}

struct Home: View {
  let model: Library
  let game: Game
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    GeometryReader { geo in
      let layout = HomeLayout(
        size: geo.size, console: model.immersive, rows: model.homeRows.count)
      ScrollViewReader { scroll in
        ScrollView {
          VStack(spacing: 0) {
            hero(layout).id("preview")
            ForEach(model.homeRows, id: \.self) { row in
              CoverRow(model: model, row: row, layout: layout).id(row)
            }
          }.padding(.bottom, layout.bottom)
        }.scrollBounceBehavior(.basedOnSize)
          .onChange(of: model.homeRow) { _, row in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
              if row == model.homeRows.first { scroll.scrollTo("preview", anchor: .top) }
              else { scroll.scrollTo(row, anchor: .bottom) }
            }
          }
      }
    }
    .foregroundStyle(.white)
  }

  private func hero(_ layout: HomeLayout) -> some View {
    let action = ActionStyle.game(immersive: model.immersive, overArtwork: true,
                                  compact: layout.availableWidth < 1108)
    let compact = layout.heroHeight < 224
    return VStack(alignment: .leading, spacing: compact ? 8 : 14) {
      if !game.tags.isEmpty {
        Text(game.tags.prefix(3).joined(separator: "  ·  "))
          .font(.system(size: model.immersive ? 16 : 13, weight: .semibold))
          .foregroundStyle(.white.opacity(0.88)).lineLimit(1)
          .shadow(color: .black, radius: 4)
      }
      Text(game.name)
        .font(.system(size: min(layout.heroHeight * 0.16, model.immersive ? 54 : 44), weight: .heavy))
        .tracking(-0.8).lineLimit(compact ? 1 : 2).minimumScaleFactor(0.72)
        .shadow(color: .black.opacity(0.65), radius: 8, y: 2)
        .accessibilityAddTraits(.isHeader)
      HStack(spacing: 12) {
        Button { model.pick(game) } label: {
          HStack(spacing: 8) {
            Image(systemName: "arrow.up.right").frame(width: 20)
            Text("游戏详情")
          }
        }.buttonStyle(action)
        FavoriteButton(model: model, game: game, size: action.height, overArtwork: true)
        Spacer(minLength: 8)
        if model.preview.source != nil && !model.preview.expanded { PreviewControls(model: model) }
      }
    }
    .padding(.horizontal, layout.margin)
    .padding(.bottom, compact ? 12 : min(32, layout.heroHeight * 0.07))
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(height: layout.heroHeight, alignment: .bottom)
  }
}

private struct CoverRow: View {
  let model: Library
  let row: HomeRow
  let layout: HomeLayout
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var hovered: String?
  var body: some View {
    let list = model.games(in: row)
    let selection = model.selection(in: row)
    let current = list.firstIndex { $0.id == selection } ?? 0
    let active = model.homeRow == row
    let width = layout.width
    let height = width / HomeLayout.ratio
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        Text(row.rawValue).font(model.immersive ? .title.bold() : .title2.bold())
          .accessibilityAddTraits(.isHeader)
        Text("\(list.count) 款").font(model.immersive ? .headline : .subheadline)
          .foregroundStyle(.white.opacity(0.75)).monospacedDigit()
        Spacer()
        if CGFloat(list.count) * (width + 16) - 16 > layout.availableWidth {
          Button("上一款", systemImage: "chevron.left") { model.moveCover(-1, in: row) }
            .disabled(current == 0)
          Button("下一款", systemImage: "chevron.right") { model.moveCover(1, in: row) }
            .disabled(current + 1 >= list.count)
        }
      }.buttonStyle(RoundControl(size: layout.heading - 4))
        .environment(\.colorScheme, .dark)
        .shadow(color: .black.opacity(0.55), radius: 4)
        .padding(.horizontal, layout.margin)
        .frame(height: layout.heading)
      ScrollViewReader { proxy in
        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(spacing: 16) {
            ForEach(list) { item in
              let selected = active && item.id == selection
              Button {
                if selected { model.pick(item) } else { model.choose(row, id: item.id) }
              } label: {
                HomeImage(game: item, core: model.core)
                  .frame(width: width, height: height)
                  .clipShape(.rect(cornerRadius: 12))
                  .overlay(alignment: .topTrailing) {
                    if model.favorites.contains(item.id) {
                      Image(systemName: "heart.fill").foregroundStyle(.pink).padding(6)
                        .background(.black.opacity(0.65), in: Circle()).padding(7)
                    }
                  }
                  .overlay {
                    let focused = selected && model.lobbyFocus == .games
                    RoundedRectangle(cornerRadius: focused ? 15 : 12)
                      .stroke(focused ? Color.cream : .white.opacity(hovered == item.id ? 0.9 : 0.16),
                              lineWidth: focused ? (model.immersive ? 4 : 2) : hovered == item.id ? 2 : 1)
                      .padding(focused ? -4 : 0)
                  }
                  .contentShape(.rect(cornerRadius: 12))
              }.buttonStyle(.plain).id(item.id)
                .onHover { inside in
                  if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
                }
                .accessibilityLabel(item.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(selected ? "查看详情" : item.name)
                .contextMenu {
                  Button("查看详情") {
                    model.choose(row, id: item.id)
                    model.pick(item)
                  }
                  Button(model.favorites.contains(item.id) ? "取消收藏" : "添加收藏") {
                    model.favorite(item)
                  }
                }
            }
          }.padding(.vertical, 9)
        }.contentMargins(.horizontal, 7, for: .scrollContent).padding(.horizontal, layout.margin - 7)
          .onAppear { if let selection { proxy.scrollTo(selection) } }
          .onChange(of: width) { _, _ in if let selection { proxy.scrollTo(selection) } }
          .onChange(of: selection) { _, id in
            guard let id else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
              proxy.scrollTo(id)
            }
          }
      }.frame(height: height + 18)
    }
    .task(id: list.map(\.landscape)) {
      do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
      for item in list where !item.landscape.isEmpty {
        guard !Task.isCancelled else { return }
        let files = HomeArtwork(game: item, portrait: model.core.coverPath(item.id))
        _ = await Covers.load(path: files.title) { item.landscape }
      }
    }
  }
}
