# AudioWave para macOS

Aplicación nativa de macOS escrita en **Swift 6** y **SwiftUI**, parte de la familia **AudioWave** (con soporte de copias de seguridad 100% compatible con AudioWave Android y [AuraTube Web](https://github.com/pafleraf/auratube-reproductor-de-audio)), para escuchar audio de YouTube, música retro de Zophar's Domain y archivos locales `.vgm`/`.vgz` en segundo plano sin necesidad de servidor Node.js.

**Versión:** `1.2.0` · **Plataforma:** macOS 14.0 (Sonoma) o posterior · **Arquitectura:** Apple Silicon (`arm64`)

---

## Qué incluye

- **Motor híbrido de YouTube (`yt-dlp` + Core Audio DSP + fallback `WKWebView`):**
  - En modo **Automático**, extrae streams nativos (`M4A`/`AAC` y `HLS` para directos) con `yt-dlp` del sistema y los reproduce directamente en `AVPlayer` con compresión dinámica real en tiempo real (`MTAudioProcessingTap` + `kAudioUnitSubType_DynamicsProcessor`), telemetría de reducción de ganancia en dB y renovación automática si una URL caduca (~6 h).
  - Si `yt-dlp` no está instalado o falla una extracción, conmuta silenciosamente al puente `WKWebView` en loopback `127.0.0.1`.
  - Resuelve metadatos directamente vía `oEmbed` y feeds RSS XML públicos (con resolución automática de `@handle` a `UC...`).
- **Segundo plano indestructible:** Al cerrar la ventana principal con `⌘W` o el botón rojo, la app sigue activa en la barra de menús (`MenuBarExtra`) y el audio continúa sin cortes en cualquiera de los motores.
- **Explorador integrado de Zophar's Domain Music (`zophar.net/music`):**
  - Árbol de directorios navegable (`Sistemas → Juegos → Pistas`) con filtro rápido *Solo VGM / VGZ* vs. *Todos los sistemas*, paginación y búsqueda global en Zophar.
  - Streaming HTTP/2 directo de pistas con el compresor **Core Audio DSP** en tiempo real (`-X.X dB`) e importación bajo demanda del paquete original `*(EMU).zophar.zip` con archivos `.vgm`/`.vgz` en caché local.
  - Importación automática de la **carátula real del juego** (`thumbs_large`) con extracción de paleta cromática para la vista inmersiva *En reproducción* y el Centro de control de macOS.
- **Reproductor nativo `.vgm` / `.vgz` en Core Audio:** Descompresión GZIP nativa (`zlib`), lectura de tags GD3 UTF-16LE, detección de 18 chips de sonido retro y sintetizador en Swift puro conectado a `AVAudioEngine` → `AVAudioUnitTimePitch` → `AVAudioUnitEffect` (`DynamicsProcessor`). Los archivos importados se guardan en caché local (`~/Library/Application Support/AudioWave/VGM/`, con migración automática desde `AuraTube/`) para sobrevivir reinicios.
- **Interfaz nativa siguiendo Apple Human Interface Guidelines (HIG):**
  - Estructura **`NavigationSplitView`** borde a borde con barra lateral translúcida (*En reproducción*, *Canales* con badge nativo, *Historial* y *Listas* directamente navegables).
  - **Vista inmersiva *En reproducción*** con aura ambiental multicapa borde a borde, medidor gráfico Core Audio DSP en vivo, etiquetas de chips VGM y **Modo enfoque** (`⌥⌘F`).
  - **Barra inferior *Now Playing*** persistente (`.bar`) con transporte, scrubber, velocidad/temporizador/repetición, telemetría DSP y volumen accesibles desde cualquier sección.
  - **Inspector lateral derecho de Cola (`.inspector`, `⌘L`)** no modal con Drag & Drop para reordenar y soltar archivos `.vgm`/`.vgz`.
  - Toolbar unificada con búsqueda nativa **`.searchable(placement: .toolbar)`** (`⌘F`), listas nativas con selección por teclado, acciones en *hover* y menús contextuales.
- **Integración nativa con macOS:**
  - Controles multimedia del sistema (`MPNowPlayingInfoCenter` + `MPRemoteCommandCenter`): teclas del teclado Mac, AirPods, Centro de control y pantalla de bloqueo.
  - Mini-reproductor en la barra de menús (`MenuBarExtra`).
  - Ventana nativa de **Ajustes** (`⌘,`) con tema Claro/Oscuro/Sistema, normalizador de volumen (*Suave*, *Normalizado*, *Estudio / Noche*) y copia de seguridad JSON v2.
  - Drag & Drop global de archivos `.vgm`/`.vgz` y enlaces de YouTube, además de apertura directa de `.vgm`/`.vgz` desde Finder.
- **Biblioteca completa y compatible con AudioWave Android / AuraTube Web:**
  - Cola de reproducción con búsqueda sin acentos y reordenación por Drag & Drop.
  - Listas personalizadas, historial de escucha (últimas 60 pistas) con punto de reanudación y gráfica de los últimos 7 días con **Swift Charts**.
  - Suscripciones a canales de YouTube con contador de episodios nuevos.
  - Exportación e importación de copias de seguridad `audiowave-backup-*.json` (formato v2, 100% compatible con AudioWave Android y AuraTube Web).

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
| `⌘ L` | Mostrar / Ocultar inspector de Cola |
| `⌥ ⌘ F` | Modo enfoque inmersivo |
| `⌘ F` | Buscar en la sección activa (toolbar) |
| `⌘ 1` / `⌘ 2` / `⌘ 3` / `⌘ 4` | En reproducción / Canales / Historial / Zophar Music |
| `⇧ ⌘ N` | Nueva lista de reproducción |
| `⇧ ⌘ R` | Actualizar feeds RSS de canales |
| `⇧ ⌘ E` | Exportar copia de seguridad JSON |
| `⌘ ,` | Abrir Ajustes |

---

## Arquitectura

```text
AuraTubeMac/
├── project.yml                      # Especificación XcodeGen (macOS 14+, arm64, Swift 6)
├── AudioWave.xcodeproj              # Proyecto Xcode generado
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
xcodebuild -project AudioWave.xcodeproj \
  -scheme AudioWave \
  -configuration Release \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath DerivedData \
  build
```

El ejecutable final queda en:
`DerivedData/Build/Products/Release/AudioWave.app`

### Instalar en Aplicaciones

```bash
cp -R DerivedData/Build/Products/Release/AudioWave.app /Applications/
open /Applications/AudioWave.app
```
