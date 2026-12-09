import SwiftUI
import AuraTubeCore

/// Right column workspace pairing Biblioteca (Playlists + Listening History) and Canales (Channel Subscriptions).
struct LibraryWorkspaceView: View {
    let store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            // Workspace Header Switcher
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    workspaceTabButton(
                        tab: .library,
                        title: "Biblioteca",
                        systemImage: "books.vertical",
                        showDot: false
                    )
                    workspaceTabButton(
                        tab: .channels,
                        title: "Canales",
                        systemImage: "dot.radiowaves.left.and.right",
                        showDot: store.newCountByChannel.total > 0
                    )
                }

                Spacer()

                if store.rightActiveTab == .channels && store.newCountByChannel.total > 0 {
                    Button {
                        store.markAllEpisodesAsSeen()
                    } label: {
                        Label("Marcar vistos", systemImage: "checkmark.circle")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            // Active Tab Content
            if store.rightActiveTab == .library {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        PlaylistsSectionView(store: store)
                        Divider()
                        HistorySectionView(store: store)
                    }
                    .padding(18)
                }
            } else {
                ChannelsPanelView(store: store)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.regularMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func workspaceTabButton(
        tab: ActiveWorkspaceTab,
        title: String,
        systemImage: String,
        showDot: Bool
    ) -> some View {
        let isSelected = store.rightActiveTab == tab
        return Button {
            store.rightActiveTab = tab
        } label: {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.subheadline)
                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                if showDot {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 7, height: 7)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Color.primary : Color.clear)
            )
            .foregroundStyle(isSelected ? Color(nsColor: .windowBackgroundColor) : Color.secondary)
        }
        .buttonStyle(.plain)
    }
}
