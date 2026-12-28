import AVFoundation
import Observation
import SwiftUI

struct PreviewSource: Equatable {
  let id: String
  let url: URL

  init?(id: String, link: String?) {
    guard let link, let url = URL(string: link), url.scheme?.lowercased() == "https",
      url.host?.isEmpty == false, url.user == nil, url.password == nil,
      url.pathExtension.lowercased() != "webm"
    else { return nil }
    self.id = id
    self.url = url
  }

  #if OFFLINE_TESTS
    init(fixture: URL) {
      precondition(fixture.isFileURL)
      id = "fixture"
      url = fixture
    }
  #endif
}

// This player never shares a session, audio route or controls with the game stream.
@MainActor @Observable final class HomePreview {
  enum Phase { case ready, loading, playing, paused, ended, failed }
  private(set) var phase = Phase.ready
  private(set) var source: PreviewSource?
  private(set) var elapsed = 0.0
  private(set) var duration = 12.0
  private(set) var visible = false
  private(set) var expanded = false
  private(set) var layer: AVPlayerLayer?
  @ObservationIgnored private var task: Task<Void, Never>?
  @ObservationIgnored private var asset: AVURLAsset?
  @ObservationIgnored private var generation = 0
  private static let limit = CMTime(seconds: 12, preferredTimescale: 600)

  var label: String {
    switch phase {
    case .ready: return "播放静音预览"
    case .loading: return "取消加载预览"
    case .playing: return "暂停预览"
    case .paused: return "继续预览"
    case .ended: return "重新播放"
    case .failed: return "预览不可用，点击重试"
    }
  }
  var icon: String {
    switch phase {
    case .loading: return "stop.fill"
    case .playing: return "pause.fill"
    case .ended, .failed: return "arrow.clockwise"
    default: return "play.fill"
    }
  }

  func select(_ next: PreviewSource?, autoplay: Bool) {
    guard next != source else { return }
    source = next
    if let next, autoplay { load(next, delayed: true) } else { reset() }
  }

  private func reset() {
    generation += 1
    task?.cancel()
    task = nil
    asset?.cancelLoading()
    asset = nil
    layer?.player?.pause()
    layer?.player?.replaceCurrentItem(with: nil)
    layer?.player = nil
    layer = nil
    visible = false
    expanded = false
    elapsed = 0
    duration = Self.limit.seconds
    phase = .ready
  }

  func toggle() {
    guard let source else { return }
    switch phase {
    case .loading: reset()
    case .playing:
      layer?.player?.pause()
      phase = .paused
    case .paused:
      phase = .playing
      layer?.player?.play()
    case .ready, .ended, .failed: load(source, delayed: false)
    }
  }

  func toggleExpanded() {
    guard let source else { return }
    if !expanded && (phase == .ready || phase == .ended || phase == .failed) {
      load(source, delayed: false)
    }
    expanded.toggle()
  }

  private func load(_ next: PreviewSource, delayed: Bool) {
    reset()
    let ticket = generation
    task = Task { [weak self] in
      if delayed {
        do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
      }
      guard let self, !Task.isCancelled, ticket == generation else { return }
      phase = .loading
      let asset = AVURLAsset(url: next.url)
      self.asset = asset
      let timeout = Task { [weak self] in
        do { try await Task.sleep(for: .seconds(9)) } catch { return }
        if let self, ticket == self.generation, !self.visible { self.fail() }
      }
      defer { timeout.cancel() }
      do {
        // Build just the video range. No audio tracks enter the preview player.
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
          throw CocoaError(.fileReadCorruptFile)
        }
        let (range, transform) = try await track.load(.timeRange, .preferredTransform)
        try Task.checkCancellation()
        let length = CMTimeMinimum(Self.limit, range.duration)
        let clip = AVMutableComposition()
        guard length.isNumeric, length.seconds > 0,
          let video = clip.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw CocoaError(.fileReadCorruptFile) }
        try video.insertTimeRange(
          CMTimeRange(start: range.start, duration: length), of: track, at: .zero)
        video.preferredTransform = transform
        let item = AVPlayerItem(asset: clip)
        item.preferredForwardBufferDuration = 2
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.actionAtItemEnd = .pause
        let surface = AVPlayerLayer(player: player)
        surface.videoGravity = .resizeAspectFill
        layer = surface
        duration = length.seconds
        player.play()
        var lastProgress = ContinuousClock.now
        while !Task.isCancelled {
          try await Task.sleep(for: .milliseconds(100))
          // A new selection can run after sleep completes but before this actor resumes.
          guard !Task.isCancelled, generation == ticket else { return }
          if item.status == .failed || player.status == .failed {
            fail()
            return
          }
          if phase == .paused {
            lastProgress = .now
            continue
          }
          let seconds = player.currentTime().seconds
          if seconds.isFinite && seconds > elapsed {
            elapsed = min(seconds, duration)
            lastProgress = .now
          }
          if !visible && surface.isReadyForDisplay {
            visible = true
            phase = .playing
            timeout.cancel()
          }
          if visible && elapsed >= duration - 0.05 {
            player.pause()
            elapsed = duration
            phase = .ended
            return
          }
          if lastProgress.duration(to: .now) > .seconds(9) {
            fail()
            return
          }
        }
      } catch {
        if !Task.isCancelled && ticket == generation { fail() }
      }
    }
  }
  private func fail() {
    reset()
    phase = .failed
  }
}

private struct PreviewSurface: NSViewRepresentable {
  let surface: AVPlayerLayer
  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    view.layer = surface
    view.wantsLayer = true
    return view
  }
  func updateNSView(_ view: NSView, context: Context) {
    if view.layer !== surface { view.layer = surface }
  }
}

struct PreviewVideo: View {
  let preview: HomePreview
  @Environment(\.accessibilityReduceMotion) private var reduced
  var body: some View {
    if let layer = preview.layer {
      PreviewSurface(surface: layer)
        .opacity(preview.visible ? 1 : 0)
        .animation(reduced ? nil : .easeIn(duration: 0.22), value: preview.visible)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
  }
}

struct PreviewControls: View {
  let model: Library
  var body: some View {
    let preview = model.preview
    let size: CGFloat = model.immersive ? 44 : 36
    HStack(spacing: 8) {
      Button(action: preview.toggle) {
        Image(systemName: preview.icon).frame(width: size, height: size).contentShape(Circle())
      }.help(preview.label + "（空格）").accessibilityLabel(preview.label)
      if preview.phase == .failed {
        Text("预览不可用").font(.caption)
      } else {
        Capsule().fill(.white.opacity(0.28)).frame(width: model.immersive ? 98 : 72, height: 3)
          .overlay(alignment: .leading) {
            Capsule().fill(Color.cream)
              .scaleEffect(x: preview.elapsed / preview.duration, anchor: .leading)
          }
        Text(String(format: "0:%02d", Int(ceil(preview.duration - preview.elapsed))))
          .font(.system(size: model.immersive ? 15 : 12, weight: .medium)).monospacedDigit()
      }
      Image(systemName: "speaker.slash.fill").accessibilityLabel("静音")
      let title = preview.expanded ? "返回主页" : "隐藏界面看预览"
      Button(action: preview.toggleExpanded) {
        Image(
          systemName: preview.expanded
            ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        )
        .frame(width: size, height: size).contentShape(Circle())
      }.help(title).accessibilityLabel(title)
    }
    .buttonStyle(.plain).foregroundStyle(.white)
    .font(.system(size: model.immersive ? 16 : 13, weight: .semibold))
    .padding(.horizontal, 2)
    .background(.black.opacity(0.46), in: Capsule())
    .background(.ultraThinMaterial, in: Capsule())
    .overlay { Capsule().strokeBorder(.white.opacity(0.16)) }
    .ring(model.lobbyFocus == .tool(.preview) && !preview.expanded, radius: size)
    .fixedSize()
  }
}
