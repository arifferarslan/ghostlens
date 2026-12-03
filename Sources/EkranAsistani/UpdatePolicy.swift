import Foundation

/// Güncelleme kararlarının saf (ağsız, Sparkle'sız) kuralları. Birim testleri bu kuralları kapsar.
///
/// Güncelleme kaynağı Info.plist'ten değil mühürden gelir: Info.plist'i değiştirip beslemeyi başka
/// bir adrese çevirmek işe yaramaz. Her pilot build kimliğinin kendi kanalı ve kendi `appcast.xml`'i
/// vardır; böylece kullanıcıya bağlı token'ın build kimliği güncellemeden sonra da aynı kalır.
enum UpdatePolicy {
    /// Beslemeyi yalnız HTTPS ve ana makine adı olan bir tabandan kurar; build kimliği yol parçası olur.
    static func feedURL(base: String, buildID: String) -> URL? {
        guard isValidBuildID(buildID),
              var components = URLComponents(string: base),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil
        else { return nil }
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        components.path = path + "/" + buildID + "/appcast.xml"
        return components.url
    }

    /// Standart (mühürsüz, imzalı) dağıtımlar için Info.plist'teki `SUFeedURL` değerini doğrular.
    static func isValidFeedURL(_ urlString: String) -> Bool {
        guard let components = URLComponents(string: urlString),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.fragment == nil
        else { return false }
        return true
    }

    /// `scripts/build-app.sh` ile aynı kural: harf/rakam/./-/_ ve en çok 200 karakter, "dev" değil.
    static func isValidBuildID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 200, id != "dev", id != ".", id != ".." else { return false }
        return id.unicodeScalars.allSatisfy {
            ($0.value < 128) && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0))
        }
    }

    /// Bir sürüm girdisi yalnız bu build kimliğinin kanalına aitse kurulabilir.
    /// Kanalsız (varsayılan kanal) ve başka kanala ait girdiler reddedilir.
    static func channelAllowed(itemChannel: String?, buildID: String) -> Bool {
        guard let itemChannel else { return false }
        return itemChannel == buildID
    }

    enum Decision: Equatable {
        case accept
        case reject(String)
    }

    /// Bir sürüm girdisinin kurulup kurulmayacağı: önce kanal, sonra sürüm. Reddedilirse mevcut kurulum dokunulmaz kalır.
    static func decide(itemChannel: String?, itemVersion: String, currentVersion: String, buildID: String) -> Decision {
        guard channelAllowed(itemChannel: itemChannel, buildID: buildID) else {
            return .reject("Güncelleme bu build kanalına ait değil; kurulmadı.")
        }
        guard isNewer(itemVersion, than: currentVersion) else {
            return .reject("Güncelleme mevcut sürümden yeni değil; kurulmadı.")
        }
        return .accept
    }

    /// `CFBundleVersion` karşılaştırması (Sparkle ile aynı sayısal kural: "10" > "9"). Adaydan yeni değilse kurulmaz.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        compare(candidate, current) > 0
    }

    static func compare(_ lhs: String, _ rhs: String) -> Int {
        let a = parts(lhs), b = parts(rhs)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y ? 1 : -1 }
        }
        return 0
    }

    private static func parts(_ version: String) -> [Int] {
        version.split(whereSeparator: { !$0.isNumber }).map { Int($0) ?? 0 }
    }
}
