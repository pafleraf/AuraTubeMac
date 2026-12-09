import SwiftUI
import AuraTubeCore

/// Native macOS Settings window (⌘,) with Theme, Volume Leveling / DSP Compressor, and JSON Backup v2.
struct SettingsView: View {
    let store: AppStore

    @State private var importMode: BackupImportMode = .merge

    var body: some View {
        TabView {
            generalAndAudioTab
                .tabItem {
                    Label("General y audio", systemImage: "slider.horizontal.3")
                }

            backupTab
                .tabItem {
                    Label("Copia de seguridad", systemImage: "externaldrive")
                }
        }
        .frame(width: 480, height: 390)
        .preferredColorScheme(store.preferredColorScheme)
    }

    // MARK: - General & Audio Tab

    private var generalAndAudioTab: some View {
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

            Section("Normalizador de volumen") {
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
                        Text("Suaviza las diferencias de volumen entre vídeos, podcasts y archivos VGM.")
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

                    Text(store.playback.compressorSettings.preset.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Acerca de") {
                HStack {
                    Text("AuraTube para macOS")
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

            Section("Restaurar desde copia JSON (compatible con AuraTube web)") {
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
