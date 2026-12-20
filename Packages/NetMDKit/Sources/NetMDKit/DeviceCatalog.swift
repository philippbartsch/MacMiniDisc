// Gerätetabelle aus netmd.ts (netmd-js, GPL-2.0).

/// Ein bekanntes NetMD-Gerätemodell.
public struct NetMDDeviceModel: Sendable, Hashable {
    public let vendorID: UInt16
    public let productID: UInt16
    public let name: String
    /// Das Gerät kann Mono-Titel direkt annehmen.
    public let nativeMonoUpload: Bool

    public init(vendorID: UInt16, productID: UInt16, name: String, nativeMonoUpload: Bool = false) {
        self.vendorID = vendorID
        self.productID = productID
        self.name = name
        self.nativeMonoUpload = nativeMonoUpload
    }
}

public enum NetMDDeviceCatalog {
    /// Alle Geräte, die netmd-js 4.4.1 kennt.
    public static let models: [NetMDDeviceModel] = [
        NetMDDeviceModel(vendorID: 0x04dd, productID: 0x7202, name: "Sharp IM-MT899H"),
        NetMDDeviceModel(vendorID: 0x04dd, productID: 0x9013, name: "Sharp IM-DR400"),
        NetMDDeviceModel(vendorID: 0x04dd, productID: 0x9014, name: "Sharp IM-DR80", nativeMonoUpload: true),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0034, name: "Sony PCLK-XX"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0036, name: "Sony"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0075, name: "Sony MZ-N1"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x007c, name: "Sony"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0080, name: "Sony LAM-1"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0081, name: "Sony MDS-JB980/MDS-NT1/MDS-JE780", nativeMonoUpload: true),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0084, name: "Sony MZ-N505"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0085, name: "Sony MZ-S1"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0086, name: "Sony MZ-N707"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x008e, name: "Sony CMT-C7NT"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0097, name: "Sony PCGA-MDN1"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x00ad, name: "Sony CMT-L7HD"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x00c6, name: "Sony MZ-N10"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x00c7, name: "Sony MZ-N910"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x00c8, name: "Sony MZ-N710/NF810"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x00c9, name: "Sony MZ-N510/N610"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x00ca, name: "Sony MZ-NE410/NF520D"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x00e7, name: "Sony CMT-M333NT/M373NT"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x00eb, name: "Sony MZ-NE810/NE910"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0101, name: "Sony LAM"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0113, name: "Aiwa AM-NX1"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x013f, name: "Sony MDS-S500"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x014c, name: "Aiwa AM-NX9"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x017e, name: "Sony MZ-NH1"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0180, name: "Sony MZ-NH3D"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0182, name: "Sony MZ-NH900"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0184, name: "Sony MZ-NH700/NH800"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0186, name: "Sony MZ-NH600"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0187, name: "Sony MZ-NH600D"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0188, name: "Sony MZ-N920"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x018a, name: "Sony LAM-3"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x01e9, name: "Sony MZ-DH10P"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0219, name: "Sony MZ-RH10"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x021b, name: "Sony MZ-RH710/MZ-RH910"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x021d, name: "Sony CMT-AH10"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x022c, name: "Sony CMT-AH10"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x023c, name: "Sony DS-HMD1"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0286, name: "Sony MZ-RH1"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x011a, name: "Sony CMT-SE7"),
        NetMDDeviceModel(vendorID: 0x054c, productID: 0x0148, name: "Sony MDS-A1"),
        NetMDDeviceModel(vendorID: 0x0b28, productID: 0x1004, name: "Kenwood MDX-J9"),
        NetMDDeviceModel(vendorID: 0x04da, productID: 0x23b3, name: "Panasonic SJ-MR250", nativeMonoUpload: true),
        NetMDDeviceModel(vendorID: 0x04da, productID: 0x23b6, name: "Panasonic SJ-MR270", nativeMonoUpload: true),
        NetMDDeviceModel(vendorID: 0x0411, productID: 0x0083, name: "Buffalo MD-HUSB"),
    ]

    /// Sucht das Modell zu einer USB-Kennung.
    public static func model(vendorID: UInt16, productID: UInt16) -> NetMDDeviceModel? {
        models.first { $0.vendorID == vendorID && $0.productID == productID }
    }

    /// Prüft, ob eine USB-Kennung zu einem bekannten NetMD-Gerät gehört.
    public static func isNetMD(vendorID: UInt16, productID: UInt16) -> Bool {
        model(vendorID: vendorID, productID: productID) != nil
    }
}
