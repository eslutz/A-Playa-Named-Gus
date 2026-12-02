#if os(visionOS)
    import AVFoundation
    import CoreGraphics
    import RealityKit
    import SwiftUI
    import UIKit

    /// The "Gus Cinema" immersive space — a RealityKit media room.
    ///
    /// Ported from PR #2's `JellyfinCinemaImmersiveView` (same structure: an inward-facing
    /// sphere backdrop with a soft vertical gradient, plus key/fill point lights), themed
    /// with the Winter Chill palette used by the windowed UI.
    struct GusCinema: View {
        static let spaceID = "gus-cinema"

        @Environment(CinemaModel.self) private var cinema
        @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

        var body: some View {
            RealityView { content, attachments in
                content.add(Self.makeRoom())
                updatePlayback(in: &content, attachments: attachments)
            } update: { content, attachments in
                updatePlayback(in: &content, attachments: attachments)
            } attachments: {
                if let playback = cinema.playbackPresentation {
                    Attachment(id: playback.id) {
                        CinemaTransport(playback: playback, close: close)
                            .id(playback.id)
                    }
                }
            }
            .onAppear { cinema.immersiveDidAppear() }
            .onDisappear { cinema.immersiveDidDisappear() }
            .accessibilityAction(.escape, close)
        }

        private func close() {
            guard cinema.beginClosing(returnToWindow: true) else { return }
            Task {
                await dismissImmersiveSpace()
                cinema.finishClosing()
            }
        }

        private static func makeRoom() -> Entity {
            let room = Entity()
            let backdrop = ModelEntity(
                mesh: .generateSphere(radius: 12),
                materials: [backdropMaterial()]
            )
            backdrop.scale = SIMD3<Float>(-1, 1, 1)
            room.addChild(backdrop)

            room.addChild(makeLight(
                color: GusCinemaPalette.keyLight,
                intensity: 1200,
                position: SIMD3<Float>(0, 2.5, -5)
            ))
            room.addChild(makeLight(
                color: GusCinemaPalette.fillLight,
                intensity: 600,
                position: SIMD3<Float>(-3, 1, -4)
            ))
            return room
        }

        private func updatePlayback(in content: inout RealityViewContent, attachments: RealityViewAttachments) {
            let playback = cinema.playbackPresentation
            let screenPrefix = Stereo3DScreen.rootName + "-"
            let screenName = playback.map { screenPrefix + $0.id.uuidString }
            for entity in content.entities.filter({ $0.name.hasPrefix(screenPrefix) && $0.name != screenName }) {
                content.remove(entity)
            }
            guard let playback, let screenName else { return }

            let screen: Entity
            if let current = content.entities.first(where: { $0.name == screenName }) {
                screen = current
            } else {
                screen = Stereo3DScreen.entity(
                    videoRenderer: playback.stereoRenderer.videoRenderer,
                    layout: playback.stereoLayout,
                    title: playback.title
                )
                screen.name = screenName
                content.add(screen)
            }
            if let transport = attachments.entity(for: playback.id), transport.parent !== screen {
                let screenHeight = Stereo3DScreenMetrics.screenSize(for: playback.stereoLayout)?.y ?? 1.2
                transport.position = [0, 1.6 - screenHeight / 2 - 0.24, -2.8]
                screen.addChild(transport)
            }
        }

        private static func makeLight(color: UIColor, intensity: Float, position: SIMD3<Float>) -> Entity {
            let entity = Entity()
            entity.components.set(PointLightComponent(color: color, intensity: intensity))
            entity.position = position
            return entity
        }

        private static func backdropMaterial() -> RealityKit.Material {
            if let texture = gradientTexture() {
                var material = UnlitMaterial()
                material.color = .init(tint: .white, texture: .init(texture))
                return material
            }
            return UnlitMaterial(color: GusCinemaPalette.backdropNight)
        }

        /// 8×512 vertical gradient (navy → black → navy) used as the backdrop texture.
        private static func gradientTexture() -> TextureResource? {
            let width = 8
            let height = 512
            let colorSpace = CGColorSpaceCreateDeviceRGB()

            guard let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }

            let colors = GusCinemaPalette.backdropCGColors as CFArray
            let locations: [CGFloat] = [0.0, 0.5, 1.0]

            guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) else {
                return nil
            }

            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: 0, y: height),
                options: []
            )

            guard let cgImage = context.makeImage() else { return nil }
            return try? TextureResource(image: cgImage, options: .init(semantic: .color))
        }
    }

    private struct CinemaTransport: View {
        let playback: CinemaPlaybackPresentation
        let close: () -> Void
        @State private var isEditing = false
        @State private var seekTarget: Double?

        var body: some View {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let isPlaying = playback.player.timeControlStatus != .paused
                VStack(alignment: .leading, spacing: 12) {
                    Text(playback.title)
                        .font(.headline)
                        .lineLimit(1)
                    HStack(spacing: 16) {
                        Button {
                            if isPlaying {
                                playback.player.pause()
                            } else {
                                playback.player.play()
                            }
                        } label: {
                            Label(isPlaying ? "Pause" : "Play", systemImage: isPlaying ? "pause.fill" : "play.fill")
                                .labelStyle(.iconOnly)
                        }
                        if let item = playback.player.currentItem, item.status == .readyToPlay,
                           let ranges = seekRanges(for: item),
                           let start = ranges.first?.lowerBound, let end = ranges.map(\.upperBound).max(),
                           end > start
                        {
                            let time = playback.player.currentTime().seconds
                            let position = time.isFinite ? min(max(time, start), end) : start
                            Slider(
                                value: Binding(
                                    get: { min(max(seekTarget ?? position, start), end) },
                                    set: { value in
                                        seekTarget = value
                                        if !isEditing {
                                            seek(to: value, in: ranges, item: item)
                                        }
                                    }
                                ),
                                in: start ... end,
                                onEditingChanged: { editing in
                                    isEditing = editing
                                    if !editing, let seekTarget {
                                        seek(to: seekTarget, in: ranges, item: item)
                                    }
                                }
                            ) { Text("Playback position") }
                                .accessibilityValue(PlaybackTime.accessibilityDuration(seconds: (seekTarget ?? position) - start))
                        }
                        Button(action: close) {
                            Label("Return to 2D", systemImage: "rectangle")
                        }
                    }
                    if let segment = playback.store.availableSkipSegment {
                        Button(segment.title) { Task { await playback.store.skip(segment) } }
                            .accessibilityIdentifier(segment.accessibilityIdentifier)
                    }
                }
                .padding(22)
                .frame(width: 512)
                .glassBackgroundEffect(in: RoundedRectangle(cornerRadius: 32))
            }
        }

        private func seekRanges(for item: AVPlayerItem) -> [ClosedRange<Double>]? {
            let ranges = NowPlayingController.seekableRanges(item)
            if !ranges.isEmpty {
                return ranges
            }
            let duration = item.duration.seconds
            return duration.isFinite && duration > 0 ? [0 ... duration] : nil
        }

        private func seek(to seconds: Double, in ranges: [ClosedRange<Double>], item: AVPlayerItem) {
            guard let target = NowPlayingController.clampedLiveSeek(seconds, to: ranges) else { return }
            let player = playback.player
            Task { @MainActor in
                guard player.currentItem === item else { return }
                _ = await player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
                if seekTarget == seconds {
                    seekTarget = nil
                }
            }
        }
    }

    private enum GusCinemaPalette {
        static let backdropNight = color("CinemaBackdropNight", fallback: UIColor(red: 0.043, green: 0.180, blue: 0.200, alpha: 1))
        static let keyLight = color("CinemaKeyLight", fallback: UIColor(red: 0.722, green: 0.890, blue: 0.914, alpha: 1))
        static let fillLight = color("CinemaFillLight", fallback: UIColor(red: 0.310, green: 0.486, blue: 0.510, alpha: 1))
        static let backdropCGColors = [
            backdropNight.cgColor,
            color("CinemaBackdropMid", fallback: UIColor(red: 0.024, green: 0.102, blue: 0.118, alpha: 1)).cgColor,
            backdropNight.cgColor,
        ]

        private static func color(_ name: String, fallback: UIColor) -> UIColor {
            UIColor(named: name) ?? fallback
        }
    }
#endif
