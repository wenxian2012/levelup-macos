import CryptoKit
import ImageIO
import SwiftUI

@MainActor enum Covers {
  private static let cache: NSCache<NSString, NSImage> = {
    let cache = NSCache<NSString, NSImage>()
    cache.totalCostLimit = 72 * 1024 * 1024
    return cache
  }()
  static func cached(_ path: String) -> NSImage? { cache.object(forKey: path as NSString) }
  private static var requests = [String: Task<NSImage?, Never>]()
  nonisolated private static func decode(_ data: Data, limit: Int) -> CGImage? {
    guard data.count < 8_388_608, let source = CGImageSourceCreateWithData(data as CFData, nil)
    else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: limit,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }
  static func artwork(_ game: Game, _ path: String) async -> NSImage? {
    await load(path: path) { game.cover }
  }
  static func load(
    path: String, limit: Int = 1080, remote: (@MainActor () async -> String)? = nil
  ) async -> NSImage? {
    if let image = cached(path) { return image }
    if let existing = requests[path] { return await existing.value }
    let request = Task<NSImage?, Never> {
      defer { requests[path] = nil }
      let file = URL(fileURLWithPath: path)
      var decoded = await Task.detached(priority: .utility) { () -> CGImage? in
        guard let data = try? Data(contentsOf: file) else { return nil }
        return decode(data, limit: limit)
      }.value
      #if !OFFLINE_TESTS
        if decoded == nil {
          guard let remote, let url = URL(string: await remote()), url.scheme == "https",
            let (data, response) = try? await URLSession.shared.data(from: url),
            (response as? HTTPURLResponse)?.statusCode == 200
          else { return nil }
          decoded = await Task.detached(priority: .utility) { () -> CGImage? in
            guard let image = decode(data, limit: limit) else { return nil }
            try? data.write(to: file, options: .atomic)
            return image
          }.value
        }
      #endif
      guard let decoded else { return nil }
      let image = NSImage(cgImage: decoded, size: .zero)
      cache.setObject(image, forKey: path as NSString, cost: decoded.bytesPerRow * decoded.height)
      return image
    }
    requests[path] = request
    return await request.value
  }
  // Only warm the next visible group after navigation settles.
  static func warm(_ games: [Game], core: LUCore) async {
    do { try await Task.sleep(for: .milliseconds(110)) } catch { return }
    for game in games {
      guard !Task.isCancelled else { return }
      _ = await artwork(game, core.coverPath(game.id))
    }
  }
}

// Share the same wide image between the carousel and the immediate backdrop.
// A changed title URL invalidates both home images without touching portrait art.
struct HomeArtwork: Hashable {
  let portrait, title, scene: String
  init(game: Game, portrait: String) {
    self.portrait = portrait
    let version = SHA256.hash(data: Data(game.landscape.utf8)).prefix(8)
      .map { String(format: "%02x", $0) }.joined()
    title = portrait + ".title-" + version
    scene = portrait + ".scene-" + version
  }
}

struct HomeImage: View {
  let game: Game
  let core: LUCore
  var background = false
  @State private var loaded: (path: String, image: NSImage?)?
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    let files = HomeArtwork(game: game, portrait: core.coverPath(game.id))
    let scene = background ? Covers.cached(files.scene) : nil
    let wide = Covers.cached(files.title)
    let current = loaded?.path == files.title || (background && loaded?.path == files.scene)
    let image = current ? loaded?.image : (scene ?? wide)
    Color.clear.overlay {
      if let image {
        Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
          .id(ObjectIdentifier(image)).transition(.opacity)
      } else if loaded?.path == files.title {
        Poster(game: game, path: files.portrait, backdrop: true, radius: 0)
          .overlay(alignment: .bottomLeading) {
            if !background {
              Text(game.name).font(.headline).foregroundStyle(.white).lineLimit(1)
                .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                .background(
                  LinearGradient(
                    colors: [.clear, .black.opacity(0.88)],
                    startPoint: .top, endPoint: .bottom))
            }
          }
      } else if let portrait = Covers.cached(files.portrait) {
        Image(nsImage: portrait).resizable().scaledToFill()
      } else {
        Color.white.opacity(0.1)
          .overlay { if !background { Image(systemName: "photo").foregroundStyle(.secondary) } }
      }
    }
    .clipped().accessibilityHidden(true)
    .animation(reduced ? nil : .easeOut(duration: 0.22), value: image)
    .task(id: files) {
      if background {
        // Prefer an existing screenshot over flashing a title logo while fetching the clip.
        if let scene {
          loaded = (files.scene, scene)
          return
        }
        if let cached = await Covers.load(path: files.scene, limit: 1920) {
          guard !Task.isCancelled else { return }
          loaded = (files.scene, cached)
          return
        }
        guard !Task.isCancelled else { return }
      }
      let cover =
        game.landscape.isEmpty ? nil : await Covers.load(path: files.title) { game.landscape }
      guard !Task.isCancelled else { return }
      loaded = (files.title, cover)
      guard background, !game.landscape.isEmpty else { return }
      // Only resolve a detail screenshot once the user has settled on a game.
      do { try await Task.sleep(for: .milliseconds(420)) } catch { return }
      let still = await Covers.load(path: files.scene, limit: 1920) {
        await withCheckedContinuation { continuation in
          core.previewImageURL(game.id) { continuation.resume(returning: $0) }
        }
      }
      guard !Task.isCancelled, let still else { return }
      loaded = (files.scene, still)
    }
  }
}

// Each value is the desired vertical centre, as a percentage from the top.
// Key by artwork filename so a replacement cover does not inherit an old crop.
enum BannerCrop {
  private static let positions: [String: Int] = {
    guard let url = Bundle.main.url(forResource: "BannerFocus", withExtension: "json"),
      let data = try? Data(contentsOf: url)
    else { return [:] }
    return (try? JSONDecoder().decode([String: Int].self, from: data)) ?? [:]
  }()

  static func focus(for cover: String) -> CGFloat {
    let key = URL(string: cover)?.lastPathComponent ?? ""
    return CGFloat(positions[key] ?? 42) / 100
  }

  static func offset(image: CGSize, frame: CGSize, focus: CGFloat) -> CGFloat {
    guard image.width > 0 else { return 0 }
    let height = frame.width * image.height / image.width
    let limit = max(0, (height - frame.height) / 2)
    return min(limit, max(-limit, (0.5 - focus) * height))
  }
}

struct Poster: View {
  let game: Game
  let path: String
  var backdrop = false
  var radius: CGFloat = 12
  @State private var loaded: (path: String, image: NSImage?)?
  @Environment(\.accessibilityReduceMotion) private var reduced
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    let image = loaded?.path == path ? loaded?.image : Covers.cached(path)
    let pending = image == nil && loaded?.path != path
    Group {
      if backdrop { Rectangle() } else { Rectangle().aspectRatio(2.0 / 3, contentMode: .fit) }
    }
    .foregroundStyle(.quaternary)
    .overlay {
      if let image {
        if backdrop {
          GeometryReader { geo in
            Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
              .frame(width: geo.size.width, height: geo.size.height)
              .offset(
                y: BannerCrop.offset(
                  image: image.size, frame: geo.size, focus: BannerCrop.focus(for: game.cover)))
          }.transition(.opacity)
        } else {
          Image(nsImage: image).resizable().scaledToFit().transition(.opacity)
        }
      } else {
        LinearGradient(
          colors: [
            .accentColor.opacity(0.18), .secondary.opacity(0.08), .accentColor.opacity(0.08),
          ],
          startPoint: .topLeading, endPoint: .bottomTrailing
        )
        .overlay {
          Image(systemName: pending ? "photo" : "gamecontroller.fill")
            .font(radius < 6 ? .body : .title).foregroundStyle(.secondary)
            .symbolEffect(.pulse, options: .repeating, isActive: pending && !reduced)
        }
      }
    }
    .clipShape(shape)
    .overlay { if !backdrop { shape.strokeBorder(.primary.opacity(0.09)) } }
    .accessibilityHidden(true)
    .task(id: path) {
      if let image = Covers.cached(path) {
        loaded = (path, image)
        return
      }
      let image = await Covers.artwork(game, path)
      guard !Task.isCancelled else { return }
      withAnimation(reduced ? nil : .easeOut(duration: 0.2)) { loaded = (path, image) }
    }
  }
}

struct Avatar: View {
  let url: URL?
  let size: CGFloat
  @Environment(\.colorScheme) private var scheme

  static func remoteURL(_ link: String?) -> URL? {
    guard let link, let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
      url.scheme?.lowercased() == "https", url.host?.isEmpty == false,
      url.user == nil, url.password == nil
    else { return nil }
    return url
  }

  private var placeholder: some View {
    let tint = scheme == .dark ? Color.cream : .accentColor
    return Circle()
      .fill(scheme == .dark ? Color(white: 0.18) : tint.opacity(0.12))
      .overlay {
        Image(systemName: "person.fill").font(.system(size: size * 0.48, weight: .medium))
          .foregroundStyle(tint)
      }
      .overlay { Circle().strokeBorder(tint.opacity(0.25)) }
  }

  var body: some View {
    Group {
      if let url {
        AsyncImage(url: url) { phase in
          if case .success(let image) = phase {
            image.resizable().scaledToFill()
          } else {
            placeholder
          }
        }.id(url)
      } else {
        placeholder
      }
    }
    .frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
  }
}

struct GameTile: View {
  let model: Library
  let game: Game
  @State private var hover = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    let favorite = model.favorites.contains(game.id)
    let focused =
      (model.padMode || model.immersive) && model.lobbyFocus == .games && model.selected == game.id
    VStack(alignment: .leading, spacing: 8) {
      Button {
        model.pick(game)
      } label: {
        Poster(game: game, path: model.core.coverPath(game.id))
          .overlay(alignment: .bottomLeading) {
            if hover {
              Label("查看详情", systemImage: "arrow.up.right").font(.callout.bold())
                .foregroundStyle(.white).padding(8).background(.black.opacity(0.68), in: Capsule())
                .padding(9)
            }
          }
          .shadow(color: .black.opacity(hover ? 0.23 : 0.11), radius: hover ? 8 : 4, y: 3)
          .ring(focused || hover, radius: 15)
      }.buttonStyle(.plain).accessibilityLabel(game.name)
      HStack(spacing: 5) {
        Text(game.name).font(model.immersive ? .title3.bold() : .headline).lineLimit(1)
        Spacer(minLength: 0)
        Button {
          model.favorite(game)
        } label: {
          Image(systemName: favorite ? "heart.fill" : "heart")
            .foregroundStyle(favorite ? Color.pink : .secondary).frame(width: 26, height: 24)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help(favorite ? "取消收藏" : "添加收藏").accessibilityLabel(
          favorite ? "取消收藏" : "添加收藏")
      }
      Text(game.tags.prefix(2).joined(separator: " · ")).font(.subheadline)
        .foregroundStyle(.secondary).lineLimit(1)
    }.task(id: game.id) {
      guard let index = model.filtered.firstIndex(where: { $0.id == game.id }) else { return }
      let start = index + model.columns
      if start < model.filtered.count {
        await Covers.warm([model.filtered[start]], core: model.core)
      }
    }.contentShape(Rectangle()).onHover { hover = $0 }
      .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hover)
      .help(game.name)
      .contextMenu {
        Button("查看详情") { model.pick(game) }
        let action = model.session.request(game.id)
        Button(action.title) { model.launch(game) }
          .disabled(!action.enabled || model.retrying)
        Button(favorite ? "取消收藏" : "添加收藏") { model.favorite(game) }
      }
  }
}
