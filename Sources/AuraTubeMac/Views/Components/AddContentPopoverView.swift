import SwiftUI

/// Popover for loading a YouTube URL (or 1-click pasting from clipboard) and importing local `.vgm`/`.vgz` files.
struct AddContentPopoverView: View {
    let store: AppStore

    @State private var urlInput: String = ""
    @FocusState private var isInputFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Añadir contenido")
                .font(.headline)

            HStack(spacing: 8) {
                TextField("https://youtube.com/watch?v=...", text: $urlInput)
                    .textFieldStyle(.roundedBorder)
                    .focused($isInputFocused)
                    .disabled(store.isResolvingURL || store.isParsingVGM)
                    .onSubmit {
                        submitURL(playImmediately: true)
                    }

                if urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        Task {
                            if await store.pasteAndPlayFromClipboard() {
                                urlInput = ""
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if store.isResolvingURL {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "doc.on.clipboard")
                            }
                            Text("Pegar")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isResolvingURL || store.isParsingVGM)
                    .help("Pegar enlace del portapapeles y reproducir")
                } else {
                    Button {
                        submitURL(playImmediately: true)
                    } label: {
                        HStack(spacing: 5) {
                            if store.isResolvingURL {
                                ProgressView().controlSize(.small)
                            }
                            Text("Cargar")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isResolvingURL || store.isParsingVGM)
                }
            }

            if !urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    submitURL(playImmediately: false)
                } label: {
                    Label("Añadir al final de la cola", systemImage: "text.append")
                        .font(.subheadline)
                }
                .buttonStyle(.link)
                .disabled(store.isResolvingURL || store.isParsingVGM)
            }

            Divider()

            HStack {
                Button {
                    store.openVGMFilePanel(playImmediately: true)
                } label: {
                    HStack(spacing: 6) {
                        if store.isParsingVGM {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "cpu")
                        }
                        Text("Abrir archivo .vgm / .vgz…")
                    }
                    .font(.subheadline)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(store.isResolvingURL || store.isParsingVGM)

                Spacer()
            }
        }
        .padding(16)
        .frame(width: 380)
        .onAppear {
            isInputFocused = true
        }
    }

    private func submitURL(playImmediately: Bool) {
        let candidate = urlInput
        Task {
            if await store.addYouTubeURL(candidate, playImmediately: playImmediately) {
                urlInput = ""
            }
        }
    }
}
