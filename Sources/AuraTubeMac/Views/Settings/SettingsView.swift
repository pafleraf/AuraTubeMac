import SwiftUI
import AuraTubeCore

/// Native macOS Settings window (⌘,) with Appearance, Audio & YouTube Engine (yt-dlp + Core Audio DSP), and JSON Backup v2.
struct SettingsView: View {
    let store: AppStore

    @State private var importMode: BackupImportMode = .merge

    var body: some View {
        TabView {
            audioAndEngineTab
                .tabItem {
                    Label("Audio y motor", systemImage: "waveform.and.magnifyingglass")
                }

            appearanceTab
                .tabItem {
                    Label("Apariencia", systemImage: "paintbrush")
                }

            backupTab
                .tabItem {
                    Label("Copia de seguridad", systemImage: "externaldrive")
                }
        }
        .frame(width: 520, height: 450)
        .preferredColorScheme(store.preferredColorScheme)
    }

    // MARK: - Audio & YouTube Engine Tab

    private var audioAndEngineTab: some View {
        Form {
            Section("Motor de audio de YouTube") {
                Picker("Modo de reproducción", selection: Binding(
                    get: { store.playback.youtubeEngineMode },
                    set: { store.playback.setYouTubeEngineMode($0) }
                )) {
                    ForEach(YouTubeEngineMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text(store.playback.youtubeEngineMode.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ytDlpDiagnosticsRow
            }

            Section("Normalizador de volumen (Core Audio DSP)") {
                Toggle(isOn: Binding(
                    get: { store.playback.compressorSettings.enabled },
                    set: { enabled in
                        let next = DynamicCompressorSettings.withPreset(
                            store.playback.compressorSettings.preset,
                            enabled: enabled
                        )
                        store.playback.updateCompressorSettings(next)
                        store.notify(
                            enabled
                                ? "Igualación de volumen activada (\(next.preset.label))"
                                : "Igualación de volumen desactivada"
                        )
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Igualar volumen entre pistas")
                        Text("Aplica el compresor dinámico nativo de macOS en YouTube nativo y archivos VGM.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if store.playback.compressorSettings.enabled {
                    Picker("Perfil de compresión", selection: Binding(
                        get: { store.playback.compressorSettings.preset },
                        set: { preset in
                            let next = DynamicCompressorSettings.withPreset(preset, enabled: true)
                            store.playback.updateCompressorSettings(next)
                            store.notify("Perfil de volumen: \(preset.label)")
                        }
                    )) {
                        ForEach(DynamicCompressorPreset.allCases, id: \.self) { preset in
                            Text(preset.label).tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Text(store.playback.compressorSettings.preset.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if store.playback.isPlaying {
                            Text(String(format: "%.1f dB", store.playback.liveGainReductionDb))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var ytDlpDiagnosticsRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                switch store.playback.ytDlpStatus {
                case .available(let path, let version):
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("yt-dlp detectado (v\(version))")
                            .font(.subheadline.weight(.medium))
                        Text(path)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                case .notFound:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("yt-dlp no encontrado")
                            .font(.subheadline.weight(.medium))
                        Text("Instálalo con `brew install yt-dlp` para activar el motor nativo con DSP.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Button {
                    Task { await store.playback.refreshYtDlpStatus() }
                } label: {
                    if store.playback.isCheckingYtDlp {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Comprobar")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            HStack(spacing: 8) {
                if !store.playback.ytDlpStatus.isAvailable {
                    Button {
                        store.copyBrewInstallYtDlpCommand()
                    } label: {
                        Label("Copiar brew install yt-dlp", systemImage: "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                Button {
                    store.chooseYtDlpExecutableWithPanel()
                } label: {
                    Label("Elegir ejecutable…", systemImage: "folder")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if store.playback.ytDlpCustomPath != nil {
                    Button("Usar ruta automática") {
                        Task { await store.playback.setYtDlpCustomPath(nil) }
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
        }
        .padding(.top, 2)
    }

    // MARK: - Appearance Tab

    private var appearanceTab: some View {
        Form {
            Section("Apariencia") {
                Picker("Tema de interfaz", selection: Binding(
                    get: { store.state.themeMode },
                    set: { store.setThemeMode($0) }
                )) {
                    Text("Claro").tag(ThemeMode.light)
                    Text("Oscuro").tag(ThemeMode.dark)
                    Text("Sistema").tag(ThemeMode.system)
                }
                .pickerStyle(.segmented)
            }

            Section("Comportamiento en macOS") {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "menubar.rectangle")
                        .foregroundStyle(Color.accentColor)
                    Text("Al cerrar la ventana principal con ⌘W, AudioWave permanece activa en la barra de menús y el audio continúa sin interrupciones.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Acerca de") {
                HStack {
                    Text("AudioWave para macOS")
                    Spacer()
                    Text("v\(store.coreVersion) · Apple Silicon (arm64)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - JSON Backup v2 Tab

    private var backupTab: some View {
        Form {
            Section("Estado de tu biblioteca") {
                HStack {
                    Label("Resumen local", systemImage: "books.vertical")
                    Spacer()
                    Text("\(store.state.playlists.count) listas · \(store.state.subscriptions.count) canales · \(store.state.history.count) historial")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Button {
                        store.exportLibraryBackupWithPanel()
                    } label: {
                        Label("Exportar copia en archivo JSON…", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)

                    Spacer()

                    Button {
                        store.revealDataFolderInFinder()
                    } label: {
                        Label("Abrir en Finder", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                }

                if let label = store.lastBackupExportLabel {
                    Text("Última exportación: \(label)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Section("Restaurar desde copia JSON (compatible con AudioWave / AuraTube)") {
                Picker("Modo de importación", selection: $importMode) {
                    Text("Fusionar datos").tag(BackupImportMode.merge)
                    Text("Reemplazar todo").tag(BackupImportMode.replace)
                }
                .pickerStyle(.segmented)

                Text(
                    importMode == .merge
                        ? "Combina listas, cola, canales e historial sin duplicar pistas y manteniendo tu progreso local."
                        : "Sustituye tu biblioteca actual por el contenido del archivo seleccionado."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Button {
                    store.importLibraryBackupWithPanel(mode: importMode)
                } label: {
                    Label("Importar archivo JSON…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
            }
        }
        .formStyle(.grouped)
    }
}
