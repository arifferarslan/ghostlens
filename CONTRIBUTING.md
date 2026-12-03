# Ghostlens'e Katkıda Bulunma / Contributing to Ghostlens

Ghostlens'e ilgi gösterdiğiniz için teşekkürler! Hata bildirimleri, özellik önerileri, çeviri iyileştirmeleri ve Pull Request'ler her zaman memnuniyetle karşılanır.

Thank you for your interest in Ghostlens! Bug reports, feature ideas, localization improvements, and pull requests are all welcome.

## Gereksinimler / Prerequisites

- macOS 14+ (Apple Silicon)
- Xcode 16+ / Swift 6+

## Yerel Geliştirme / Local Development

```bash
# 1. Depoyu klonlayın / Clone the repository
git clone https://github.com/arifferarslan/ghostlens.git
cd ghostlens

# 2. Derleyin ve testleri çalıştırın / Build and run unit tests
swift build
swift test

# 3. Uygulama paketini (.app) oluşturun / Build the macOS .app bundle
./scripts/build-app.sh
open "build/Ghostlens.app"
```

Yeniden derledikten sonra macOS Erişilebilirlik izni yenilenmezse sıfırlayıp tekrar verebilirsiniz:

```bash
tccutil reset Accessibility com.arifferarslan.ekranasistani
```

## Pull Request Kuralları / Pull Request Guidelines

- Değişikliklerinizi küçük, odaklı ve anlaşılır PR'lar hâlinde gönderin.
- Yeni davranış veya hata düzeltmeleri için mümkünse `Tests/EkranAsistaniTests/` altına birim testi ekleyin.
- PR açmadan önce `swift build` ve `swift test` komutlarının hatasız geçtiğini doğrulayın.
- Yeni kullanıcı arayüzü metinlerini `L10n.t("Türkçe", "English")` biçiminde hem Türkçe hem İngilizce ekleyin.
- Gizli anahtarlar, API token'ları, kişisel dosya yolları veya gerçek ekran görüntüleri kesinlikle commit'lenmemelidir.

## Hata ve Özellik Bildirimi / Issues & Feedback

- Özellik önerisi veya UX geri bildirimi için **Topluluk Önerisi / Geri Bildirim** şablonunu kullanabilirsiniz.
- Güvenlik açıkları için lütfen genel Issue açmayın; [SECURITY.md](SECURITY.md) dosyasındaki özel bildirim kanalını kullanın.
