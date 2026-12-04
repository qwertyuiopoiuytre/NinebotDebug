import Foundation

enum FirmwareProfile: String, CaseIterable, Identifiable {
    case mzMix2024 = "Mz MIX 2024"
    case mz3 = "Mz3 30 v2.37.8412"
    case mmax2 = "Mmax2 110P v6.4.1"
    case mzMix2025 = "MZ MIX 25 v3.1.5"

    var id: Self { self }

    static func match(_ code: String) -> Self? {
        switch code {
        case "0WDA": return .mzMix2024
        case "4LDA", "4LDB": return .mz3
        case "1RDA", "1RDF": return .mmax2
        case "2PDE": return .mzMix2025
        default: return nil
        }
    }

    func target(for board: Board) -> String {
        self == .mzMix2024 ? board.target : rawValue
    }
}

enum VehicleModel {
    private static let names = [
        "2PDE": "MzMIX 2025", "2PDA": "MzMAX 2025 / MMAX2 110P",
        "0WDA": "MzMIX 2024", "2PDD": "Mz110", "2VDA": "MMAX110 Mk2",
        "1RDA": "MMAX2 110P", "1RDF": "MMAX2 110P EVA",
        "N4DE": "Dz110P", "N4DI": "Dz110P Mk2", "1PDB": "Kz110",
        "0KDK": "F2z110 MAX", "0MDA": "Cz90", "26DA": "Fz1 60",
        "36DC": "Fz3 30", "36DB": "Fz3 110", "3QDB": "Fz5 110",
        "4LDA": "Mz3 30", "4LDB": "Mz3 30闪骑", "2HDC": "N3 70c",
    ]

    static func code(for serial: String) -> String {
        String(serial.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().prefix(4))
    }

    static func label(for serial: String) -> String? {
        let code = code(for: serial)
        return names[code].map { "\($0) (\(code))" }
    }

    static func isKnownAdvertisement(_ name: String) -> Bool {
        let serial = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return serial.range(of: "^[A-Z0-9]{14,15}$", options: .regularExpression) != nil
            && names[code(for: serial)] != nil
    }
}
