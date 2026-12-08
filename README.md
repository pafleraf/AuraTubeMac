# AuraTube para macOS

Aplicación nativa de macOS en Swift y SwiftUI inspirada en [AuraTube](https://github.com/pafleraf/auratube-reproductor-de-audio), diseñada para escuchar audio de YouTube y archivos locales de música retro (`.vgm` / `.vgz`) con integración nativa del sistema.

## Requisitos

- macOS 14.0 (Sonoma) o posterior
- Mac con Apple Silicon (`arm64`)
- Xcode 16+ / Swift 6+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (solo si modificas `project.yml`)

## Estructura

- `Packages/AuraTubeCore`: módulo Swift puro con el dominio, modelos, persistencia, backup JSON v2 y parser/sintetizador VGM.
- `Sources/AuraTubeMac`: aplicación SwiftUI nativa de macOS (reproductor, biblioteca, canales, ajustes, controles multimedia y barra de menús).
- `project.yml`: definición declarativa del proyecto Xcode (`AuraTube.xcodeproj`).

## Comandos

```bash
# Regenerar proyecto Xcode (si cambias project.yml)
xcodegen generate

# Ejecutar tests unitarios del núcleo
swift test --package-path Packages/AuraTubeCore

# Compilar la app macOS (Apple Silicon)
xcodebuild -project AuraTube.xcodeproj -scheme AuraTube -destination 'platform=macOS,arch=arm64' build
```
