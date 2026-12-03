import Foundation

/// Derleme anında `scripts/build-app.sh` tarafından üretilen sabitlerin taşıyıcısı.
///
/// Worker adresi, imza açık anahtarı, build kimliği ve beklenen sertifika parmak izi Info.plist'te
/// değil, çalıştırılabilir dosyanın içinde tutulur. Info.plist'i düzenleyip yeniden imzalamak bu
/// değerleri değiştirmez. Değerler düz metin olarak durmaz; her derlemede rastgele bir anahtarla
/// maskelenir, böylece `strings` çıktısında okunmaz.
///
/// Bu dosyadaki boş sabitler geliştirme (`swift build`, `swift test`) içindir. Betik derlemeden önce
/// dosyayı yazar, derlemeden sonra git'teki hâline döndürür. Hiçbiri gizli değer değildir:
/// token, cihaz özel anahtarı ve Worker imza özel anahtarı bu pakete asla girmez.
struct SealedValues: Codable, Equatable {
    var url: String
    var signingKey: String
    var buildID: String
    var certHash: String
    /// Güncelleme besleme tabanı (HTTPS). Eski mühürlerde yoktur; yoksa güncelleme kapalıdır.
    var updateBase: String? = nil
}

enum BuildSeal {
    static let mask: [UInt8] = []
    static let blob: [UInt8] = []

    static func values() -> SealedValues? { unseal(blob: blob, mask: mask) }

    /// `blob`, JSON'un `mask` ile (döngüsel) XOR'lanmış hâlidir.
    static func unseal(blob: [UInt8], mask: [UInt8]) -> SealedValues? {
        guard !blob.isEmpty, !mask.isEmpty else { return nil }
        var plain = [UInt8](repeating: 0, count: blob.count)
        for i in 0..<blob.count { plain[i] = blob[i] ^ mask[i % mask.count] }
        return try? JSONDecoder().decode(SealedValues.self, from: Data(plain))
    }

    /// Betiğin ve testlerin kullandığı ters işlem.
    static func seal(_ values: SealedValues, mask: [UInt8]) -> [UInt8] {
        guard let json = try? JSONEncoder().encode(values), !mask.isEmpty else { return [] }
        return json.enumerated().map { $0.element ^ mask[$0.offset % mask.count] }
    }
}
