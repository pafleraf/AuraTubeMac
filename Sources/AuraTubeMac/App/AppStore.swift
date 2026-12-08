import Foundation
import Observation
import AuraTubeCore

/// Root observable application state container for AuraTube macOS.
/// Will coordinate Library, PlaybackEngine, NetworkMonitor, and Settings across phases.
@MainActor
@Observable
final class AppStore {
    let appName: String = AuraTubeInfo.appName
    let coreVersion: String = AuraTubeInfo.coreVersion
    var statusMessage: String = "Fase 0 lista · Arquitectura base Apple Silicon (macOS 14+)"
}
