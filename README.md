# AuraTube para macOS

Aplicación nativa de macOS escrita en **Swift 6** y **SwiftUI**, adaptada desde [AuraTube](https://github.com/pafleraf/auratube-reproductor-de-audio), para escuchar audio de enlaces de YouTube y archivos locales de música retro (`.vgm` / `.vgz`) en segundo plano sin necesidad de servidor Node.js.

**Versión:** `1.0.0` · **Plataforma:** macOS 14.0 (Sonoma) o posterior · **Arquitectura:** Apple Silicon (`arm64`)

---

## Qué incluye

- **Reproductor de YouTube sin servidor externo:** Resuelve metadatos directamente vía `oEmbed` y feeds RSS XML públicos (con resolución automática de `@handle` a `UC...`), reproduciendo a través de un puente `WKWebView` oculto servido en loopback `127.0.0.1` detrás del protocolo extensible `AudioPlaybackAdapter`.
- **Reproductor nativo `.vgm` / `.vgz` en Core Audio:** Descompresión GZIP nativa (`zlib`), lectura de tags GD3 UTF-16LE, detección de 18 chips de sonido retro y sintetizador en Swift puro conectado a `AVAudioEngine` → `AVAudioUnitTimePitch` → `AVAudioUnitEffect` (`DynamicsProcessor`). Los archivos importados se guardan en caché local (`~/Library/Application Support/AuraTube/VGM/`) para sobrevivir reinicios.
- **Integración nativa con macOS:**
  - Controles multimedia del sistema (`MPNowPlayingInfoCenter` + `MPRemoteCommandCenter`): teclas del teclado Mac, AirPods, Centro de control y pantalla de bloqueo.
  - Mini-reproductor en la barra de menús (`MenuBarExtra`).
  - Ventana nativa de **Ajustes** (`⌘,`) con tema Claro/Oscuro/Sistema, normalizador de volumen (*Suave*, *Normalizado*, *Estudio / Noche*) y copia de seguridad JSON v2.
  - Drag & Drop global de archivos `.vgm`/`.vgz` y enlaces de YouTube, además de apertura directa de `.vgm`/`.vgz` desde Finder.
- **Biblioteca completa y compatible con AuraTube Web:**
  - Cola de reproducción con búsqueda sin acentos y reordenación por Drag & Drop.
  - Listas personalizadas, historial de escucha (últimas 60 pistas) con punto de reanudación y gráfica de los últimos 7 días con **Swift Charts**.
  - Suscripciones a canales de YouTube con contador de episodios nuevos.
  - Exportación e importación de copias de seguridad `auratube-backup-*.json` (formato v2, 100% compatible con la versión web).

---

## Atajos de teclado

| Atajo | Acción |
|---|---|
| `⌘ P` | Reproducir / Pausar |
| `⌘ ←` / `⌘ →` | Pista anterior / Siguiente |
| `⌥ ⌘ ←` / `⌥ ⌘ →` | Retroceder / Adelantar 10 segundos |
| `⌘ R` | Cambiar modo de repetición |
| `⌥ ⌘ M` | Silenciar / Activar sonido |
| `⌘ N` | Añadir enlace de YouTube |
| `⇧ ⌘ V` | Pegar enlace del portapapeles y reproducir |
| `⌘ O` | Abrir archivo `.vgm` / `.vgz` |
| `⌘ L` | Mostrar / Ocultar Cola |
| `⌘ 1` / `⌘ 2` | Cambiar entre Biblioteca y Canales |
| `⇧ ⌘ R` | Actualizar feeds RSS de canales |
| `⇧ ⌘ E` | Exportar copia de seguridad JSON |
| `⌘ ,` | Abrir Ajustes |

---

## Arquitectura

```text
AuraTubeMac/
├── project.yml                      # Especificación XcodeGen (macOS 14+, arm64, Swift 6)
├── AuraTube.xcodeproj               # Proyecto Xcode generado
├── Packages/
│   └── AuraTubeCore/                # Módulo Swift puro (sin UI), 100% testeado
│       ├── Sources/AuraTubeCore/
│       │   ├── Models/              # Track, Playlist, Channel, Settings (Codable)
│       │   ├── Domain/              # LibraryDomain, PlaybackDomain, YouTubeID, Backup v2
│       │   ├── Services/            # YouTubeMetadataService, RSS XML, ChannelFeedService
│       │   ├── VGM/                 # Descompresión GZIP (zlib) + parser/sintetizador VGM
│       │   └── Persistence/         # LocalPersistenceStore atómico en Application Support
│       └── Tests/AuraTubeCoreTests/ # Suite Swift Testing
└── Sources/AuraTubeMac/             # App nativa macOS (SwiftUI + AppKit + AVFoundation)
    ├── App/                         # AuraTubeApp, AppStore, AuraTubeCommands
    ├── Audio/                       # PlaybackEngine, YouTubeWKBridge, VGMAudioEngine, NowPlaying
    ├── Services/                    # NetworkMonitor (NWPathMonitor)
    ├── Views/                       # PlayerStage, Queue, Library, Swift Charts, Channels, Settings, MenuBar
    └── Resources/                   # Assets.xcassets (AppIcon), Info.plist, Entitlements
```

---

## Requisitos y compilación

- macOS 14.0+ en Mac con Apple Silicon (`arm64`)
- Xcode 16+ / Swift 6+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (solo si editas `project.yml`)

### Ejecutar tests unitarios

```bash
swift test --package-path Packages/AuraTubeCore
```

### Compilar versión Release (Apple Silicon)

```bash
xcodebuild -project AuraTube.xcodeproj \
  -scheme AuraTube \
  -configuration Release \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath DerivedData \
  build
```

El ejecutable final queda en:
`DerivedData/Build/Products/Release/AuraTube.app`

### Instalar en Aplicaciones

```bash
cp -R DerivedData/Build/Products/Release/AuraTube.app /Applications/
open /Applications/AuraTube.app
```
