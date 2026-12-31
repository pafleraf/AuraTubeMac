import SwiftUI
import AuraTubeCore

/// Renders either a YouTube thumbnail (`AsyncImage`) or a native Retina silicon sound-chip card for local `.vgm`/`.vgz` tracks.
struct TrackArtworkView: View {
    let track: Track
    var size: CGFloat = 44
    var cornerRadius: CGFloat = 10

    var body: some View {
        Group {
            if let url = URL(string: track.thumbnailUrl), url.scheme == "https" || url.scheme == "http" {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    case .failure:
                        fallbackOrVgmArtwork
                    case .empty:
                        ZStack {
                            fallbackOrVgmArtwork
                            if size >= 120 {
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                    @unknown default:
                        fallbackOrVgmArtwork
                    }
                }
            } else {
                fallbackOrVgmArtwork
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private var fallbackOrVgmArtwork: some View {
        if track.isLocalVgmTrack || track.vgmMetadata != nil {
            VGMChipArtwork(
                gameTitle: track.vgmMetadata?.gameTitle ?? track.title,
                systemName: track.vgmMetadata?.systemName ?? "Retro Hardware",
                chipLabel: track.vgmMetadata?.chips.first ?? "VGM",
                compact: size < 80,
                canvasSize: size
            )
        } else {
            fallbackPlaceholder
        }
    }

    private var fallbackPlaceholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.07, green: 0.08, blue: 0.12), Color(red: 0.12, green: 0.14, blue: 0.20)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "waveform")
                .font(.system(size: max(14, size * 0.34), weight: .semibold))
                .foregroundStyle(Color.accentColor.opacity(0.85))
        }
    }
}

private struct VGMChipArtwork: View {
    let gameTitle: String
    let systemName: String
    let chipLabel: String
    let compact: Bool
    let canvasSize: CGFloat

    private var initials: String {
        let trimmed = gameTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(2)).uppercased().isEmpty ? "VG" : String(trimmed.prefix(2)).uppercased()
    }

    var body: some View {
        let scale = max(1.0, canvasSize / 210.0)
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.043, green: 0.055, blue: 0.090),
                    Color(red: 0.082, green: 0.098, blue: 0.149),
                    Color(red: 0.118, green: 0.086, blue: 0.039)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if compact {
                VStack(spacing: 2) {
                    Image(systemName: "cpu")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("VGM")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.85))
                }
            } else {
                VStack(spacing: 12 * scale) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
                            .fill(Color(red: 0.035, green: 0.039, blue: 0.059))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
                                    .strokeBorder(Color.accentColor.opacity(0.75), lineWidth: 2)
                            )

                        VStack(spacing: 6 * scale) {
                            Text(initials)
                                .font(.system(size: 32 * scale, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.accentColor)

                            Text(chipLabel.prefix(18).uppercased())
                                .font(.system(size: 11 * scale, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                                .lineLimit(1)

                            Text("VGM · 44.1 KHZ")
                                .font(.system(size: 9.5 * scale, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                        .padding(12 * scale)
                    }
                    .frame(width: 148 * scale, height: 122 * scale)

                    Text(systemName.prefix(24).uppercased())
                        .font(.system(size: 10.5 * scale, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 10 * scale)
                        .padding(.vertical, 4 * scale)
                        .background(
                            RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                                .fill(Color.black.opacity(0.45))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                                        .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1)
                                )
                        )
                }
                .padding(16 * scale)
            }
        }
    }
}
