# Ghostlens

[![License: MIT](https://img.shields.io/badge/License-MIT-62d6ff.svg)](LICENSE)
[![Platform: macOS 14+](https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-8f6dff.svg)](#kurulum)
[![SwiftUI](https://img.shields.io/badge/Native-SwiftUI-f05138.svg)](#nasıl-çalışır)
[![Release](https://img.shields.io/github/v/release/arifferarslan/ghostlens?color=38d996)](https://github.com/arifferarslan/ghostlens/releases)

<p align="center"><a href="README.md">English</a> · <strong>Türkçe</strong></p>

<p align="center"><img src="assets/hero.jpg" alt="Ghostlens" width="100%"></p>

**Ekran paylaşımında görünmeyen, ekran kaydı izni istemeyen açık kaynaklı macOS yapay zekâ asistanı.**

> *Open-source native macOS screen assistant invisible to Zoom/Meet/Teams screen shares. Reads screen text via Accessibility API without Screen Recording permission, supports standing instructions & auto-watch, and connects directly to your own Claude, ChatGPT, OpenAI, or DeepSeek account.*

### Neden Ghostlens?

- **Kayıt uyarısı yok (Ekran Kaydı izni gerekmez):** Varsayılan **Metin + Pano** modu yazıyı macOS Erişilebilirlik API'siyle okur, ekran görüntüsü almaz ve Ekran Kaydı izni istemez; menü çubuğunda kayıt noktası çıkmaz. Tüm Ghostlens pencereleri ve seçim çerçevesi Zoom, Google Meet ve Teams ekran paylaşımlarına düşmez.
- **Kalıcı Talimat + Otomatik İzle:** Toplantı öncesi veya anında kalıcı bir talimat ver (*"Sorulursa 2 cümleyle madde madde cevap ver"*, *"Formdaki hataları yakala"*). **Otomatik izle** açıkken ekran değiştikçe sessizce takip eder, söyleyecek bir şey olduğunda konuşur.
- **%100 açık kaynak · sıfır aracı sunucu:** Abonelik veya davet token'ı yok. Kendi Claude / ChatGPT aboneliğin ya da API anahtarınla (Claude, OpenAI, DeepSeek) çalışır; isteklerin doğrudan seçtiğin sağlayıcıya gider.
- **Ghostlens'e Yön Ver — sıradaki özelliği sen belirle:** Özellik önerini ya da hata bildirimini uygulamanın içinden gönder; kod yazman veya GitHub hesabın gerekmez. Öneri bu repoda herkese açık bir issue olarak yayımlanır (yalnız yazdığın metin ve izin verirsen uygulama/macOS sürümü; ekran içeriği veya anahtar asla), değerlendirme için etiketlenir; hayata geçen öneriler sürüm notlarında anılır.

## Ne yapar

- **⌘⇧2** ile Shift+Cmd+4 gibi bir alan seçersin. Tıklarsan ya da Enter'a basarsan aktif pencereyi takip eder. Esc iptal eder.
- Alan kesik çizgili bir çerçeveyle işaretlenir. Yanında **yarı şeffaf bir panel** açılır ve sen **Bitir** diyene kadar alanı izler.
- Panele sorunu yazarsın, asistan alanın o anki hâline bakıp Türkçe cevap verir. Hazır düğmeler: Çevir, Açıkla, Ne yapmalıyım?, Panodaki.
- **Talimat**: kalıcı bir talimat yazarsın (ör. "cevapları madde madde ver"). Sen silene kadar her yanıtta uygulanır, uygulama kapanınca da kalır.
- **Otomatik izle** açıkken ekran her değişip durulduğunda talimata göre kendiliğinden bakar ve sadece söyleyecek bir şey varsa konuşur. Kapalıyken yalnızca sen sorduğunda çalışır.
- Yanıtların üstüne gelince **Kopyala**, yanıt sürerken **durdur** düğmesi çıkar.
- **⌃⌘⇧4** ile bir alanın görüntüsünü panoya alırsan asistan onu hemen yorumlar. Bunun için izin gerekmez.
- **⌘⇧1** paneli gösterir ya da gizler. Sesli yazmak için macOS diktesi (Fn Fn) panelde çalışır.

## Görme yöntemi

| Yöntem | Nasıl görür | İzin |
|---|---|---|
| **Metin + Pano** (varsayılan) | Erişilebilirlik API'siyle ekrandaki yazıları doğrudan okur. Görseller için pano kullanılır. | Erişilebilirlik |
| Ekran görüntüsü | Alanın görüntüsünü alır, resim ve diyagramları da görür. Daha pahalıdır. | Ekran ve Sistem Ses Kaydı |

Yöntem Ayarlar › Beyin sekmesinden değiştirilir. Ekran kaydı izni yalnızca ikinci yöntem seçilirse istenir.

Metin okuma tarayıcılarda (Chrome ve Electron uygulamaları için web erişilebilirliği otomatik açılır), Terminal'de (sadece görünen kısım okunur), Xcode'da, PDF görüntüleyicilerde ve standart macOS uygulamalarında çalışır. Resmin içindeki yazıyı ya da bir diyagramı göremez. Bunlar için ⌃⌘⇧4 ile panoya al.

## Beyin

Yanıtları bir "beyin" üretir; Ayarlar › Yapay Zekâ'nın en üstünden seçilir. Bu sürümde beş beyin çalışır:
- **Claude API**: kendi Anthropic anahtarını girersin, anahtar bu Mac'te şifreli olarak saklanır ve kullanım ücreti kendi hesabına yansır.
- **OpenAI API**: kendi OpenAI anahtarını girersin, anahtar ayrı bir kayıtta, bu Mac'te şifreli olarak saklanır. Model kimliği Ayarlar'daki metin alanında düzenlenir (varsayılan `gpt-6-astra`). Sorular ve otomatik kontroller aynı modeli kullanır. Token kullanımı kaydedilir, ancak uygulamada OpenAI fiyat tablosu olmadığı için panelde tutar yerine "tutar bilinmiyor" yazar.
- **DeepSeek API**: kendi DeepSeek anahtarını girersin, anahtar ayrı bir kayıtta (`deepseek-api-key`), bu Mac'te şifreli olarak saklanır. OpenAI uyumlu aynı istemci kullanılır; model listesi `/models` adresinden alınır ve varsayılan genel sohbet modeli `deepseek-chat`tir. Token kullanımı önbellek isabetiyle birlikte kaydedilir ve panelde yaklaşık tutar DeepSeek fiyatlarıyla gösterilir. Görsel göndermez; ekrandan okunan metin DeepSeek sunucularına (Çin) gider. Otomatik izleme açılabilir.
- **Claude aboneliği**: Mac'inde kurulu resmî Claude Code CLI'ı (`claude`) senin girişinle çalışır; ayrı anahtar gerekmez, cevaplar aboneliğinden düşer. Ghostlens oturum bilgilerini okumaz, saklamaz, taşımaz. Alan seçip oturum başlattığında CLI arka planda bir kez başlatılır ve süreç sıcak tutulur; ikinci sorudan itibaren ilk kelime daha çabuk gelir. Isıtmada istek gönderilmez, abonelik kotası harcanmaz. Otomatik izleme bu modda kapalıdır (ayrı karar); maliyet yerine "abonelik" yazar.
- **ChatGPT aboneliği**: Mac'te kurulu resmî OpenAI Codex CLI'ı (`codex`) senin ChatGPT girişinle çalışır; kullanım ChatGPT aboneliğinden düşer. Ghostlens hiçbir oturum/token dosyasını okumaz, saklamaz, taşımaz. Codex kendi varsayılan modelini kullanır; otomatik izleme bu beyinde kapalıdır. `codex` PATH'te yoksa ChatGPT masaüstü uygulamasının içindeki CLI kullanılır.

Beyin seçimi uygulamanın geri kalanını değiştirmez: oturum, pano ve sohbet aynı çalışır.

## Hız

Her istekte başlangıçtan **ilk kelimeye** (ilk metin parçasına) kadar geçen süre ölçülür ve
`~/Library/Logs/EkranAsistani.log` dosyasına şu biçimde yazılır:

```
ilk kelime: Claude aboneliği claude-opus-5-5 812 ms (soru, sıcak)
```

Parantez içi isteğin türünü (`soru` / `otomatik`) ve durumunu (`soğuk` / `sıcak`) söyler.
Soğuk, süreç ya da bağlantı yeni başladı demektir; sıcak, süreç önceden ısıtıldı ya da
önceki turdan hazır bekliyor demektir. Ölçüm tüm beyinlerde yapılır ve son 20 ölçüm bellekte
tutulur. Ölçüm için ek ağ
çağrısı yapılmaz.

Mac'te karşılaştırmak için:

1. Ayarlar › Yapay Zekâ'dan **Claude API**'yi seç, birkaç soru sor. Log'daki `soru` satırları
   API yolunun soğuk ve sıcak sürelerini verir.
2. **Claude aboneliği**ne geç, ⌘⇧2 ile alan seç (süreç arka planda ısıtılır), sorunu sor. Süreç
   ısındıysa satır `sıcak` yazar; hemen ikinci soruyu sor, ilk kelimenin daha erken geldiğini gör.
3. Aynı soruları iki modda sorup `ilk kelime` satırlarındaki ms değerlerini karşılaştır.
   Soğuk değeri görmek için uygulamayı yeniden başlatıp ısıtma tamamlanmadan sor.

ChatGPT aboneliği (Codex) kalıcı oturumun dışında: `codex exec` her soruda tek seferlik çalışır
ve yanıt parçalar hâlinde değil, tek seferde gelir.

### Claude Code oturumu

Abonelik yolu CLI'ı "hafif mod"da çalıştırır: araçlar (`--tools ""`), MCP ayarları, oturum
kalıcılığı ve eğik çizgi komutları kapalıdır; izin istemez. Süreç oturum boyunca açık kalır ve
her soru aynı stdin'e tek satır olarak yazılır; CLI kendi geçmişini hatırlar, Ghostlens eski
sohbeti yeniden göndermez. Sistem istemi (kalıcı talimat, izleme durumu) ya da model değişirse
süreç yeniden başlatılır. Durdurma, 120 saniyelik zaman aşımı, Bitir, sohbeti temizleme,
Ayarlar'da beyin değiştirme ve uygulamadan çıkış süreci sonlandırır; geçici çalışma klasörü de
silinir. Süreç beklenmedik şekilde biterse yanıt tek seferlik yola düşer ve sonraki istek yeni
süreç başlatır.

## Kurulum

### Hızlı kurulum (macOS Apple Silicon · macOS 14+)

```bash
curl -fsSL https://ghostlens.fulcrax.com/install.sh | bash
```

Alternatif olarak [Releases](https://github.com/arifferarslan/ghostlens/releases) sayfasından `Ghostlens.dmg` dosyasını indirebilir veya doğrudan kaynak koddan derleyebilirsin:

### Kaynak koddan derleme

Gereksinimler: macOS 14+ (Apple Silicon), Xcode / Swift 6+.

```bash
./scripts/build-app.sh
open "build/Ghostlens.app"
```

1. Açılış rehberinde veya Ayarlar › Beyin'de **İzin ver**'e bas ve listede Ghostlens'i aç (Erişilebilirlik).
2. Seçtiğin beynin anahtarını (Claude, OpenAI ya da DeepSeek) gir ve **Kaydet ve test et**'e bas — ya da Claude Code / Codex CLI'ı uygulama içinden tek tıkla bağla.
3. Kendi yerel derlemeni yeniden aldığında macOS erişilebilirlik izni listede açık görünse bile yenilenmeyebilir. Böyle olursa izni sıfırlayıp yeniden ver:

```bash
tccutil reset Accessibility com.arifferarslan.ekranasistani
```

## Nasıl çalışır

| Dosya | Görev |
|---|---|
| `main.swift` | Menü çubuğu simgesi, global kısayollar, izin akışı, Düzen menüsü |
| `RegionSelector.swift` | Alan seçici ve izlenen alanın çerçevesi |
| `ScreenReader.swift` | Erişilebilirlik API'siyle alandaki yazıları okuma |
| `ClipboardWatcher.swift` | Panoya alınan görüntü ve metinleri yakalama (parola yöneticilerini atlar) |
| `ScreenCapturer.swift` | İsteğe bağlı ekran görüntüsü yöntemi (ScreenCaptureKit) |
| `Assistant.swift` | Oturum, sohbet geçmişi, kalıcı talimat, izleme döngüsü |
| `ClaudeClient.swift` | Claude Messages API (ham HTTP, SSE akışı), bağlantı testi |
| `ClaudeCodeSession.swift` | Claude Code sürecini oturum boyunca sıcak tutan kalıcı süreç, ısıtma ve kapatma |
| `ClaudeCodeClient.swift` | CLI'ı tek seferlik çalıştırma (abonelik yedeği), ortak CLI yardımcıları |
| `CodexClient.swift` | Codex CLI'ı abonelikle başsız çalıştırma, JSON olay akışı, geçici çalışma klasörü |
| `OpenAIClient.swift` | OpenAI uyumlu Chat Completions API (ham HTTP, SSE akışı), mesaj çevirisi, model listesi, bağlantı testi; OpenAI ve DeepSeek tarafından paylaşılır |
| `PanelController.swift`, `ChatView.swift` | Her zaman üstte duran, buzlu cam panel |
| `SettingsView.swift`, `Settings.swift` | Sekmeli ayarlar, yerel şifreli depo |

Maliyeti düşük tutmak için:
- Ekran yalnızca değişip durulduğunda analiz edilir.
- İki otomatik analiz arasında en az bekleme süresi vardır (varsayılan 6 sn).
- Geçmişte yalnızca son 2 ekran gözlemi tam tutulur. Okunan metin 12.000 karakterle, görüntülerin uzun kenarı 1568 pikselle sınırlıdır.
- Otomatik analizler `effort: low`, sorular `effort: medium` ile çalışır.

Claude API'de varsayılan model Claude Opus 5.5'tir. Ayarlardan Sonnet 5.5 ya da Haiku 5.5 seçilebilir.
OpenAI API seçiliyken varsayılan model `gpt-6-astra`; Ayarlar'daki metin alanından değiştirilebilir.
DeepSeek API seçiliyken model listesi `/models`ten alınır; varsayılan model `deepseek-chat`tir.
Opus ve Sonnet'te, güvenlik reddi durumunda isteği uygun bir modele devreden sunucu tarafı yedek (`fallbacks: "default"`) açıktır.
ChatGPT aboneliği seçiliyken model seçimi kullanılmaz; Codex kendi varsayılan modelini kullanır.

## Gizlilik ve güvenlik

- **Aracı sunucu yok:** Ekrandan okunan metin veya görüntüler yalnızca doğrudan senin seçtiğin yapay zekâ sağlayıcısına (Anthropic, OpenAI veya DeepSeek) gönderilir.
- **Yerel şifreli anahtar deposu:** API anahtarları (`DeviceBoundStore.swift`) Keychain izin döngüsü oluşturmadan `Application Support` altındaki cihaza bağlı şifreli dosyada (AES-GCM, `IOPlatformUUID` tabanlı HKDF, `0600` izinli ve yedek dışı) tutulur. Dosya başka bir Mac'e kopyalanırsa açılmaz, oynanırsa reddedilir.
- **Parola yöneticisi koruması:** `ClipboardWatcher`, 1Password/Bitwarden/Keychain gibi parola yöneticilerinin gizli pano işaretlerini (`org.nspasteboard.ConcealedType` vb.) otomatik olarak atlar.
- **Geliştirici günlükleri ve test kancaları:** `Log` yazımı ve test amaçlı bildirim dinleyicileri yalnızca `#if DEBUG` derlemelerinde aktiftir; dağıtım paketlerinde kapalıdır.

Güvenlik açıklarını bildirmek için [SECURITY.md](SECURITY.md) dosyasına bakabilirsin.

## Katkıda bulunma

Hata bildirimleri, özellik önerileri ve Pull Request'ler memnuniyetle karşılanır. Kurulum, test komutları ve PR akışı için [CONTRIBUTING.md](CONTRIBUTING.md) dosyasına göz at.

## Lisans

Bu proje [MIT Lisansı](LICENSE) ile lisanslanmıştır. Üçüncü parti bileşen bildirimleri için [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) dosyasına bakabilirsin.

## Sonraki adımlar

- Uygulama içinde sesli soru sorma (Speech framework, tr-TR)
- Oturum geçmişini kaydetme ve öğrenilen İngilizce kelimeleri ikinci beyne aktarma
- Yerel model (Ollama) seçeneği
