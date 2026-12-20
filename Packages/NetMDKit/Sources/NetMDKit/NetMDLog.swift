import os

/// Protokollierung. In Console.app nach Subsystem „MacMiniDisc.NetMDKit“ filtern und
/// „Debug-Meldungen einschließen“ aktivieren. Befehle und Antworten stehen als Hex-Text im Log
/// (privacy: .public), damit sie nicht als <private> geschwärzt werden.
enum NetMDLog {
    static let `protocol` = Logger(subsystem: "MacMiniDisc.NetMDKit", category: "protocol")
    static let usb = Logger(subsystem: "MacMiniDisc.NetMDKit", category: "usb")
}
