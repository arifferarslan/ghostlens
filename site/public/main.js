/* Ghostlens tanıtım sayfası. JavaScript çalışmazsa Türkçe içerik son hâliyle görünür kalır. */

/* İki dilli metin sözlüğü (varsayılan: tr) */
const I18N = {
  tr: {
    "meta.title": "Ghostlens — Arkanı kollayan görünmez Mac AI asistanın",
    "meta.desc": "Arkanı kollayan görünmez bir yapay zekâ asistanı. Ekran kaydı açmaz, ekran paylaşımın temiz kalır, mevcut Claude ya da ChatGPT üyeliğinle çalışır. MIT açık kaynak.",
    "nav.aria": "Sayfa içi bağlantılar",
    "nav.why": "Neden?",
    "nav.ui": "Gerçek arayüz",
    "nav.scenarios": "Senaryolar",
    "nav.diff": "Farkı",
    "nav.settings": "Ayarlar Rehberi",
    "nav.suggest": "Yön ver",
    "nav.install": "Kurulum",
    "nav.download": "Kur",
    "hero.eyebrow": "MIT Açık Kaynak · macOS (Apple Silicon)",
    "hero.h1a": "Arkanı kollayan",
    "hero.h1b": "görünmez bir yapay zekâ",
    "hero.h1c": "asistanın olsa?",
    "hero.ctaInstall": "Mac'e kur",
    "hero.ctaGithub": "GitHub'da İncele",
    "hero.cmdLabel": "Mac'e kur · Komutu kopyala, Terminal'e yapıştır, Enter'a bas",
    "hero.ctaHow": "Kurulum adımları",
    "cmd.copy": "Kopyala",
    "cmd.copied": "Kopyalandı ✓",
    "cmd.aria": "Tek satır kurulum komutu",
    "cmd.hint": "Terminal'i açmak için <kbd>⌘</kbd> + <kbd>Boşluk</kbd> → “Terminal” yaz → <kbd>Enter</kbd>. Uygulama otomatik kurulur ve açılır.",
    "hero.req": "macOS 14+ · MIT Açık Kaynak · Ücretsiz",
    "hero.vanish": "Paylaşımda görünmez.",
    "pillars.aria": "Temel avantajlar",
    "pillars.c1.title": "Kayıt uyarısı yok",
    "pillars.c1.desc": "Ekran kaydı izni açılmaz, menü çubuğunda kayıt noktası çıkmaz.",
    "pillars.c1.hint": "tespit edilemez",
    "pillars.c2.title": "Temiz paylaşım",
    "pillars.c2.desc": "Zoom, Meet ve Teams ekran paylaşımında görünmez.",
    "pillars.c3.title": "Ek ücret yok",
    "pillars.c3.desc": "Mevcut Claude / ChatGPT üyeliğinle ya da API anahtarınla doğrudan çalışır.",
    "pillars.c4.title": "%100 Açık Kaynak (MIT)",
    "pillars.c4.desc": "MIT lisansı; ne yaptığını GitHub'da satır satır gör.",
    "split.cap1": "Aynı an.<br><em>İki farklı görünüm.</em>",
    "split.cap2": "Seçtiğin alanı izler,<br><em>içerik değiştikçe anında yanıtlar.</em>",
    "split.cap3": "Notların sende kalır.<br><em>Ekran paylaşımın tertemiz.</em>",
    "split.youCap": "Senin Mac ekranın (Gerçek Ghostlens paneli)",
    "split.themCap": "Ekran paylaşımında görünen",
    "split.menuApp": "Keynote",
    "split.menuFile": "Dosya",
    "split.menuView": "Görünüm",
    "split.noRec": "Kayıt uyarısı yok",
    "split.live": "Ekran paylaşılıyor",
    "split.clean": "Ekran paylaşımına düşmez",
    "split.q": "Değişiklik algılandı · Slayt 6",
    "split.a": "Vurgu: %18 daha az sepet terki doğrudan gelir artışı demek. Olası soru (\"Eski kartlar ne olacak?\"): \"Kayıtlı kartlar kesintisiz yeni sisteme taşınıyor.\"",
    "split.fine": "Ghostlens paneli, seçim çerçevesi ve tüm pencereler macOS pencere katmanı sayesinde Zoom, Google Meet, Teams ve ekran kayıt araçlarına düşmez.",
    "slide.file": "Q4_Urun_Sunumu.key",
    "slide.page": "6 / 12",
    "slide.kicker": "Q4 ÜRÜN SUNUMU · SLAYT 6",
    "slide.title": "Yeni Ödeme Altyapısı",
    "slide.p1": "-18% sepet terki",
    "slide.p2": "4,2s → 1,4s",
    "slide.p3": "15 Ocak",
    "slide.body": "• Tek tıkla ödeme akışıyla sepet terk oranı <b>%18 azaldı</b>.<br>• Ortalama işlem süresi <b>4,2 sn → 1,4 sn</b> oldu.",
    "slide.next": "Sonraki: Canlı geçiş planı ve izleme metrikleri.",
    "panel.watching": "İzliyor",
    "panel.autoStatus": "· Otomatik izle",
    "panel.activeWindow": "· Aktif pencere",
    "panel.plan": "Claude",
    "panel.changeArea": "Alanı değiştir",
    "panel.stop": "Bitir",
    "panel.chipInst": "Kalıcı talimat",
    "panel.chipAuto": "Otomatik izle",
    "panel.instPreview": "Sunumumu takip et. Vurgulamam gereken ana noktayı ve gelebilecek zor bir soruya kısa cevabı hazır tut.",
    "panel.edit": "Talimat",
    "panel.qTranslate": "Çevir",
    "panel.qExplain": "Açıkla",
    "panel.qWhat": "Ne yapmalıyım?",
    "panel.qClip": "Panodaki",
    "panel.input": "Sor… (Enter gönderir)",
    "scenarios.eyebrow": "Gerçek Anlar · Ne Zaman Yanında?",
    "scenarios.h2": "İhtiyacın olduğu anda,<br><em>tam istediğin gibi.</em>",
    "scenarios.s1.tag": "Yabancı Dil & Global",
    "scenarios.s1.title": "Uluslararası Toplantı",
    "scenarios.s1.desc": "Dil bariyeri olmadan, akışta kal.",
    "scenarios.s2.tag": "Sunum & Webinar",
    "scenarios.s2.title": "Sunum ve Webinar",
    "scenarios.s2.desc": "Zor sorulara notlarınla hazır.",
    "scenarios.s3.tag": "Doküman & Analiz",
    "scenarios.s3.title": "Yoğun Dokümanlar",
    "scenarios.s3.desc": "Kritik detaylar gözünden kaçmaz.",
    "how.eyebrow": "Nasıl Çalışır · Bir Örnekle",
    "how.h2": "Dört adım.<br><em>Webinar sadece bir örnek.</em>",
    "how.lead": "Aynı adımlar toplantıda, dokümanda, kodda ya da bir hata ekranında da işler.",
    "how.s1t": "① Alanı seç",
    "how.s1d": "⌘⇧2 ile ekranın bir bölümünü seç; Ghostlens yalnız orayı okur.",
    "how.s2t": "② Talimatını ver",
    "how.s2d": "Ne yapacağını bir kez yaz: “Soru gelirse Türkçe özetle, İngilizce cevap öner.”",
    "how.s3t": "③ Okur ve cevaplar",
    "how.s3d": "Ekrandaki yazıyı okur; cevabı talimatına ve notlarına göre hazırlar.",
    "how.s4t": "④ Paylaşımda görünmez",
    "how.s4d": "Panel ekran paylaşımına düşmez; izleyiciler yalnız senin ekranını görür.",
    "how.cap": "Gerçek kayıt · canlı webinar örneği. Bekleme anları kısaltıldı.",
    "how.aria": "Ghostlens gerçek ekran kaydı",
    "talimat.eyebrow": "Kalıcı Talimat + Otomatik İzle",
    "talimat.h2": "Önceden talimatını ver.<br><em>Anında görevini yapsın.</em>",
    "talimat.lead": "Toplantı başlamadan önce ya da ekran paylaşımının ortasında Ghostlens'e ne yapacağını söyle. Sen silene kadar her yanıtta bu kuralı uygular; <b>Otomatik izle</b> açıkken (API anahtarıyla) ekran her değiştiğinde kendiliğinden kontrol eder.",
    "talimat.c1": "Toplantı öncesi rol ve format belirle (madde madde, 2 cümle, İngilizce/Türkçe)",
    "talimat.c2": "Ekran değiştiğinde yalnızca söyleyecek bir şey varsa sessizce uyarır",
    "talimat.c3": "Tek tıkla hazır komutlar: Çevir, Açıkla, Ne yapmalıyım?, Panodaki",
    "talimat.mockInfo": "Kalıcı talimatın her yanıtta uygulanıyor, ekran değişince kendiliğinden bakıyor.",
    "talimat.mockTitle": "Kalıcı talimat",
    "talimat.mockClear": "Sil",
    "talimat.mockDone": "Bitti",
    "talimat.mockBox": "Ekrana gelen İngilizce maddeleri ve tabloları takip et. Kritik bir tarih, sayı veya risk görürsen 2 kısa maddeyle uyar.",
    "talimat.mockHint": "Sen silene kadar her yanıtta uygulanır. Otomatik izle açık: ekran değişince de buna göre bakar.",
    "tm.eyebrow": "Ekran kaydı açmaz · Metin + Pano",
    "tm.h2": "Ekran kaydı izni istemez.<br>Menüde kayıt noktası çıkmaz.<br><em>Yalnız yazıyı okur.</em>",
    "tm.c1": "Ekran görüntüsü almadan Erişilebilirlik API'siyle doğrudan metni okur",
    "tm.c2": "macOS menü çubuğunda ekran kaydı uyarısı tetiklemez",
    "tm.c3": "İstediğinde ⌃⌘⇧4 ile kopyaladığın görseli de anında yorumlar",
    "tm.menuEdit": "Düzen",
    "tm.noRec": "Ekran kaydı yok",
    "tm.docTitle": "Hizmet Sözleşmesi",
    "tm.clause": "7.2 Taraflardan biri, sözleşmeyi en az otuz gün önceden yazılı bildirimde bulunarak feshedebilir.",
    "tm.panelTitle": "Metin + Pano",
    "tm.panelPill": "kayıt yok",
    "tm.answer": "Fesih için 30 gün önceden yazılı bildirim yeterli. Ek bir sebep gerekmiyor.",
    "keys.h2": "Elini klavyeden ayırma.",
    "keys.k1": "Alan seç, izlemeye başla",
    "keys.k2": "Paneli göster, gizle",
    "keys.k3": "Görüntüyü panoya al, hemen yorumlasın",
    "keys.k4": "Sesli yaz (macOS dikte)",
    "brains.h2": "Kendi hesabınla çalışır.",
    "brains.p": "Aboneliğini (Claude Code / Codex) ya da API anahtarını bağla. Yapay zekâ isteklerin aracı bir sunucudan geçmez, doğrudan seçtiğin sağlayıcıya gider.",
    "brains.sr": "Desteklenen sağlayıcılar: Claude, ChatGPT, OpenAI API ve DeepSeek.",
    "diff.aria": "Ekosistemdeki farkı",
    "diff.eyebrow": "Ekosistemdeki Farkı · Neden Ghostlens?",
    "diff.h2": "Benzer araçlardan<br><em>temelden ayrılır.</em>",
    "diff.lead": "Ekran paylaşımında görünmeyen yapay zekâ asistanlarının çoğu ya yüksek aylık abonelik ister ya da ağır ekran kaydıyla çalışır. Ghostlens baştan farklı bir mimari seçer.",
    "diff.c1.vs": "Ekran kaydı yerine",
    "diff.c1.title": "Ekran kaydı izni istemeyen varsayılan mimari",
    "diff.c1.desc": "Benzer araçların neredeyse tamamı sürekli ekran görüntüsü alarak çalışır; bu hem menü çubuğunda kayıt noktası çıkarır hem de görsel token maliyetini şişirir. Ghostlens varsayılan olarak Erişilebilirlik API'siyle doğrudan metni okur.",
    "diff.c2.vs": "Tam ekran tarama yerine",
    "diff.c2.title": "Bölge seçimi + kalıcı talimat + otomatik izle",
    "diff.c2.desc": "Tüm ekranı her seferinde yakalamak veya manuel kısayol basmak zorunda kalmazsın. Yalnızca seçtiğin alanı takip eder; içerik değişip durulduğunda kalıcı talimatına göre yalnızca söyleyecek bir şey varsa sessizce konuşur.",
    "diff.c3.vs": "Yüksek aylık paketler yerine",
    "diff.c3.title": "Mevcut aboneliğinle ek ücretsiz çalışır",
    "diff.c3.desc": "Ticari bulut araçlar görünmezlik özelliğini yüksek aylık aboneliklerin arkasına kilitler; açık kaynak alternatifler ise çoğunlukla yalnızca API anahtarı ister. Ghostlens resmî CLI üzerinden mevcut Claude veya ChatGPT aboneliğinle de doğrudan çalışır.",
    "diff.c4.vs": "Ağır Electron araçları yerine",
    "diff.c4.title": "Native macOS SwiftUI hafifliği",
    "diff.c4.desc": "Tarayıcı tabanlı ağır masaüstü çerçeveleri yerine doğrudan macOS için SwiftUI ile yazılmıştır. Çok daha düşük bellek ve işlemci tüketimiyle sistemle bütünleşik, hızlı ve pürüzsüz çalışır.",
    "diff.t.colFeat": "Kriter",
    "diff.t.colGl": "Ghostlens",
    "diff.t.colSaaS": "Ticari Bulut Araçlar",
    "diff.t.colOss": "Diğer Açık Kaynaklar",
    "diff.t.r1.k": "Görünmezlik maliyeti",
    "diff.t.r1.gl": "Ücretsiz (MIT)",
    "diff.t.r1.saas": "Yüksek aylık abonelik",
    "diff.t.r1.oss": "Ücretsiz / hibrit",
    "diff.t.r2.k": "Ekran okuma yöntemi",
    "diff.t.r2.gl": "Erişilebilirlik API (kayıt noktası yok)",
    "diff.t.r2.saas": "Ekran görüntüsü / kayıt",
    "diff.t.r2.oss": "Çoğunlukla ekran görüntüsü",
    "diff.t.r3.k": "Hesap & veri yolu",
    "diff.t.r3.gl": "Mevcut abonelik (CLI) veya API · aracı yok",
    "diff.t.r3.saas": "Kendi bulut sunucuları",
    "diff.t.r3.oss": "Genellikle yalnızca API anahtarı",
    "diff.t.r4.k": "Mimari & kaynak tüketimi",
    "diff.t.r4.gl": "Native macOS SwiftUI",
    "diff.t.r4.saas": "Bulut + masaüstü istemci",
    "diff.t.r4.oss": "Çoğunlukla Electron / Tauri",
    "diff.t.r5.k": "Takip akışı",
    "diff.t.r5.gl": "Bölge seçimi + kalıcı talimat + otomatik izle",
    "diff.t.r5.saas": "Tam ekran / ses odaklı",
    "diff.t.r5.oss": "Manuel kısayol / tam ekran",
    "suggest.eyebrow": "Sıradaki özelliği sen belirle · Açık Kaynak",
    "suggest.h2": "Ghostlens'e<br><em>yön ver.</em>",
    "suggest.lead": "Aklına gelen bir özellik, karşılaştığın bir pürüz ya da eklenmesini istediğin bir yapay zekâ mı var? Uygulamanın içinden kategori seç ve gönder; kod yazman ya da GitHub hesabın olması gerekmez. Öneriler yapay zekâ destekli olarak sınıflandırılır, açıkça geliştirilir ve sürüm notlarında anılır.",
    "suggest.c1": "Uygulama içinden tek tıkla kategori seçerek gönder (Özellik, UX, Hata, Yeni AI); GitHub hesabı gerekmez",
    "suggest.c2": "Ekran görüntüsü, metin veya API anahtarı asla gönderilmez; yalnızca yazdığın öneri gider",
    "suggest.c3": "Topluluk geri bildirimleri ve AI destekli önceliklendirmeyle her sürümde daha da güçlenir",
    "suggest.cardTitle": "Ghostlens'e Yön Ver",
    "suggest.cardPill": "doğrudan kanal",
    "suggest.tag1": "Özellik Önerisi",
    "suggest.tag2": "Kullanım & UX",
    "suggest.tag3": "Yeni AI / Model",
    "suggest.tag4": "Hata",
    "suggest.area1": "#Toplantı akışı",
    "suggest.area2": "#Kalıcı talimat",
    "suggest.area3": "#Kısayollar",
    "suggest.editorLabel": "Önerin",
    "suggest.editorBadge": "AI destekli sınıflandırma",
    "suggest.editorBox": "Uluslararası toplantı, teknik sunum ve doküman inceleme için tek tıkla seçilen hazır kalıcı talimat şablonları ekleyebilir misin?",
    "suggest.editorHint": "Açık bir GitHub kaydına dönüşür; sıradaki sürüm planına böyle girer.",
    "suggest.privacy": "Ekran verisi veya anahtar gönderilmez",
    "suggest.cta": "GitHub'da öneri aç →",
    "install.h2": "Üç adımda hazır.",
    "install.s1.t": "Terminal'i aç",
    "install.s1.p": "<kbd>⌘</kbd> + <kbd>Boşluk</kbd> ile Spotlight'ı aç, <b>Terminal</b> yaz ve <kbd>Enter</kbd>'a bas.",
    "install.s2.t": "Komutu yapıştır, Enter'a bas",
    "install.s2.p": "Ghostlens indirilir, <b>Uygulamalar</b> klasörüne kurulur ve kendiliğinden açılır. macOS'un “doğrulanamadı” uyarısı çıkmaz. Mac şifren istenirse yaz (yazarken ekranda görünmez) ve <kbd>Enter</kbd>'a bas.",
    "install.s2.note": "Güncellemek için de aynı komutu tekrar çalıştırman yeterli.",
    "install.s3.t": "Yapay zekânı seç, izni ver",
    "install.s3.p": "Ayarlar'dan Claude, ChatGPT, OpenAI veya DeepSeek hesabını bağla. Metin + Pano modu yalnızca Erişilebilirlik izni ister. <a class=\"inline-link\" href=\"ayarlar.html\">Tüm ayarlar rehberi →</a>",
    "facts.reqTitle": "Gerekenler",
    "facts.r1": "<b>Apple Silicon</b> işlemcili Mac (M serisi)",
    "facts.r2": "<b>macOS 14</b> veya üzeri",
    "facts.r3": "<b>Kendi yapay zekâ hesabın</b> (Claude/ChatGPT aboneliği veya Claude/OpenAI/DeepSeek API anahtarı)",
    "facts.r4": "<b>Ücretsiz ve açık kaynak (MIT)</b> — davet token'ı veya üyelik gerekmez",
    "facts.privTitle": "Gizlilik & Verilerin",
    "facts.p1": "Seçtiğin alandaki içerik, cevap üretilsin diye <b>doğrudan seçtiğin sağlayıcıya</b> gider. Aracı bir Ghostlens sunucusu yoktur.",
    "facts.p2": "API anahtarların yalnızca bu Mac'te şifreli olarak saklanır.",
    "facts.p3": "Tüm kaynak kod <a class=\"inline-link\" href=\"https://github.com/arifferarslan/ghostlens\" target=\"_blank\" rel=\"noopener\">GitHub'da açık</a> — ne gönderildiğini satır satır inceleyebilirsin.",
    "finale.h2": "Bir sonraki önemli toplantıda<br><em>Ghostlens yanında olsun.</em>",
    "finale.star": "GitHub'da Yıldızla",
    "finale.req": "MIT Lisansı · Açık kaynak macOS SwiftUI uygulaması",
    "foot.copy": "Ghostlens · MIT Açık Kaynak ·",
    "foot.notes": "Sürüm Notları"
  },
  en: {
    "meta.title": "Ghostlens — Private Mac AI assistant for meetings & presentations",
    "meta.desc": "A calm, private AI assistant for macOS. No screen recording dot, clean screen sharing, running on your own Claude or ChatGPT account. 100% open source.",
    "nav.aria": "Page sections",
    "nav.why": "Why?",
    "nav.ui": "Live UI",
    "nav.scenarios": "Scenarios",
    "nav.diff": "Why Us",
    "nav.settings": "Settings Guide",
    "nav.suggest": "Shape it",
    "nav.install": "Install",
    "nav.download": "Install",
    "hero.eyebrow": "MIT Open Source · macOS (Apple Silicon)",
    "hero.h1a": "What if an invisible AI",
    "hero.h1b": "assistant always had",
    "hero.h1c": "your back?",
    "hero.ctaInstall": "Install on Mac",
    "hero.ctaGithub": "View on GitHub",
    "hero.cmdLabel": "Install on Mac · Copy the command, paste it into Terminal, press Enter",
    "hero.ctaHow": "Install steps",
    "cmd.copy": "Copy",
    "cmd.copied": "Copied ✓",
    "cmd.aria": "One-line install command",
    "cmd.hint": "To open Terminal: <kbd>⌘</kbd> + <kbd>Space</kbd> → type “Terminal” → <kbd>Enter</kbd>. The app installs and launches automatically.",
    "hero.req": "macOS 14+ · MIT Open Source · Free",
    "hero.vanish": "Invisible in screen shares.",
    "pillars.aria": "Core advantages",
    "pillars.c1.title": "No recording dot",
    "pillars.c1.desc": "No screen recording permission needed; never triggers the menu bar recording dot.",
    "pillars.c1.hint": "undetectable",
    "pillars.c2.title": "Clean screen share",
    "pillars.c2.desc": "Invisible in Zoom, Meet, and Teams screen sharing.",
    "pillars.c3.title": "No extra fee",
    "pillars.c3.desc": "Works directly with your existing Claude / ChatGPT plan or API key.",
    "pillars.c4.title": "100% Open Source (MIT)",
    "pillars.c4.desc": "MIT licensed; inspect every line of code on GitHub.",
    "split.cap1": "Same moment.<br><em>Two different views.</em>",
    "split.cap2": "Watches your chosen area,<br><em>adapts the moment it changes.</em>",
    "split.cap3": "Your notes stay with you.<br><em>Your screen share stays clean.</em>",
    "split.youCap": "Your Mac screen (Real Ghostlens panel)",
    "split.themCap": "Visible in screen share",
    "split.menuApp": "Keynote",
    "split.menuFile": "File",
    "split.menuView": "View",
    "split.noRec": "No recording dot",
    "split.live": "Sharing screen",
    "split.clean": "Excluded from screen share",
    "split.q": "Change detected · Slide 6",
    "split.a": "Key point: 18% lower drop-off directly lifts revenue. Likely question (\"What about saved cards?\"): \"Saved cards migrate seamlessly with zero downtime.\"",
    "split.fine": "The Ghostlens panel, selection frame, and all app windows stay excluded from Zoom, Google Meet, Teams, and screen recorders via macOS window sharing settings.",
    "slide.file": "Q4_Product_Deck.key",
    "slide.page": "6 / 12",
    "slide.kicker": "Q4 PRODUCT DECK · SLIDE 6",
    "slide.title": "New Checkout Architecture",
    "slide.p1": "-18% drop-off",
    "slide.p2": "4.2s → 1.4s",
    "slide.p3": "Jan 15",
    "slide.body": "• One-click checkout cut cart drop-off by <b>18%</b>.<br>• Processing latency fell from <b>4.2s to 1.4s</b>.",
    "slide.next": "Next: Rollout plan and live monitoring metrics.",
    "panel.watching": "Watching",
    "panel.autoStatus": "· Auto-watch",
    "panel.activeWindow": "· Active window",
    "panel.plan": "Claude",
    "panel.changeArea": "Change area",
    "panel.stop": "Stop",
    "panel.chipInst": "Permanent rule",
    "panel.chipAuto": "Auto-watch",
    "panel.instPreview": "Follow my presentation. Highlight the key point to emphasize and keep a short answer ready for a tough question.",
    "panel.edit": "Rule",
    "panel.qTranslate": "Translate",
    "panel.qExplain": "Explain",
    "panel.qWhat": "What should I do?",
    "panel.qClip": "Clipboard",
    "panel.input": "Ask… (Enter sends)",
    "scenarios.eyebrow": "Real-Life Moments · Quiet Support",
    "scenarios.h2": "Right when you need it,<br><em>exactly how you want it.</em>",
    "scenarios.s1.tag": "Foreign Language & Global",
    "scenarios.s1.title": "Global Calls",
    "scenarios.s1.desc": "Stay in the flow, without the language barrier.",
    "scenarios.s2.tag": "Presentations & Webinars",
    "scenarios.s2.title": "Presentations & Webinars",
    "scenarios.s2.desc": "Ready for tough questions, with your own notes.",
    "scenarios.s3.tag": "Documents & Review",
    "scenarios.s3.title": "Dense Documents",
    "scenarios.s3.desc": "Spot what matters without losing pace.",
    "how.eyebrow": "How It Works · One Example",
    "how.h2": "Four steps.<br><em>The webinar is just one example.</em>",
    "how.lead": "The same steps work in a meeting, a document, code or an error screen.",
    "how.s1t": "① Select an area",
    "how.s1d": "Press ⌘⇧2 to select part of the screen; Ghostlens reads only that area.",
    "how.s2t": "② Set your instruction",
    "how.s2d": "Write once what it should do: “If a question comes in, summarize it in Turkish and suggest an English answer.”",
    "how.s3t": "③ It reads and answers",
    "how.s3d": "It reads the text on screen and drafts the answer from your instruction and notes.",
    "how.s4t": "④ Invisible in screen shares",
    "how.s4d": "The panel stays out of screen shares; your audience sees only your screen.",
    "how.cap": "Real recording · live webinar example. Waiting was trimmed.",
    "how.aria": "Ghostlens real screen recording",
    "talimat.eyebrow": "Permanent Instruction + Auto-Watch",
    "talimat.h2": "Set your rule once.<br><em>Let it handle the rest.</em>",
    "talimat.lead": "Tell Ghostlens what to look for before a meeting starts or mid-share. It applies your rule to every answer until you clear it; with <b>Auto-watch</b> on (API key), it checks automatically whenever the screen changes.",
    "talimat.c1": "Set role and format upfront (bullet points, 2 sentences, bilingual)",
    "talimat.c2": "Stays silent on screen updates unless there is something worth flagging",
    "talimat.c3": "One-click quick actions: Translate, Explain, What should I do?, Clipboard",
    "talimat.mockInfo": "Your permanent rule applies to every reply; auto-watch checks on screen changes.",
    "talimat.mockTitle": "Permanent instruction",
    "talimat.mockClear": "Clear",
    "talimat.mockDone": "Done",
    "talimat.mockBox": "Follow on-screen clauses, dashboards, and tables. Whenever a key date, metric, or risk appears, flag it in 2 short bullets.",
    "talimat.mockHint": "Active on every reply until cleared. Auto-watch is on: evaluates screen updates automatically.",
    "tm.eyebrow": "No screen recording · Text + Clipboard",
    "tm.h2": "No screen recording permission.<br>No menu bar recording dot.<br><em>Reads only the text.</em>",
    "tm.c1": "Reads text directly via the macOS Accessibility API without taking screenshots",
    "tm.c2": "Never triggers the macOS menu bar screen-recording indicator",
    "tm.c3": "Whenever you want, press ⌃⌘⇧4 to copy an image and get instant visual analysis",
    "tm.menuEdit": "Edit",
    "tm.noRec": "No screen recording",
    "tm.docTitle": "Service Agreement",
    "tm.clause": "7.2 Either party may terminate this Agreement by providing at least thirty days prior written notice.",
    "tm.panelTitle": "Text + Clipboard",
    "tm.panelPill": "no recording",
    "tm.answer": "30 days written notice is enough to terminate. No cause is required.",
    "keys.h2": "Keep your hands on the keyboard.",
    "keys.k1": "Select area, start watching",
    "keys.k2": "Show or hide panel",
    "keys.k3": "Copy region to clipboard for instant analysis",
    "keys.k4": "Dictate by voice (macOS Dictation)",
    "brains.h2": "Runs on your own account.",
    "brains.p": "Connect your existing subscription (Claude Code / Codex) or API key. Your AI requests never pass through a middleman server — they go straight to your provider.",
    "brains.sr": "Supported providers: Claude, ChatGPT, OpenAI API, and DeepSeek.",
    "diff.aria": "How Ghostlens stands apart",
    "diff.eyebrow": "How It Stands Apart · Why Ghostlens?",
    "diff.h2": "Built differently<br><em>from the ground up.</em>",
    "diff.lead": "Most screen-share-invisible AI assistants either lock privacy behind steep monthly fees or rely on heavy continuous screen capture. Ghostlens chooses a fundamentally different architecture.",
    "diff.c1.vs": "Instead of screen recording",
    "diff.c1.title": "No screen recording permission by default",
    "diff.c1.desc": "Almost every similar tool takes continuous screenshots — triggering the menu bar recording dot and inflating vision token costs. Ghostlens reads on-screen text directly via the macOS Accessibility API by default.",
    "diff.c2.vs": "Instead of full-screen capture",
    "diff.c2.title": "Region selection + permanent rule + auto-watch",
    "diff.c2.desc": "No need to capture your entire display or hit hotkeys every time. Watch only the area you choose; when content settles after a change, Ghostlens speaks up quietly only if your standing rule calls for it.",
    "diff.c3.vs": "Instead of steep monthly plans",
    "diff.c3.title": "Runs on your existing subscription at zero extra cost",
    "diff.c3.desc": "Commercial cloud tools lock screen-share invisibility behind expensive monthly tiers, while open-source alternatives typically require API keys only. Ghostlens works directly with your existing Claude or ChatGPT plan via official CLIs — or your own API key.",
    "diff.c4.vs": "Instead of heavy Electron apps",
    "diff.c4.title": "Native macOS SwiftUI footprint",
    "diff.c4.desc": "Built natively in SwiftUI for macOS rather than bundled browser frameworks. Lower memory and CPU usage, faster response, and clean system-level integration.",
    "diff.t.colFeat": "Criteria",
    "diff.t.colGl": "Ghostlens",
    "diff.t.colSaaS": "Commercial Cloud Tools",
    "diff.t.colOss": "Other Open-Source Tools",
    "diff.t.r1.k": "Stealth / invisibility cost",
    "diff.t.r1.gl": "Free (MIT)",
    "diff.t.r1.saas": "High monthly subscription",
    "diff.t.r1.oss": "Free / hybrid",
    "diff.t.r2.k": "Screen reading method",
    "diff.t.r2.gl": "Accessibility API (no recording dot)",
    "diff.t.r2.saas": "Screenshots / screen capture",
    "diff.t.r2.oss": "Mostly screenshots",
    "diff.t.r3.k": "Account & data path",
    "diff.t.r3.gl": "Existing plan (CLI) or API · no middleman",
    "diff.t.r3.saas": "Vendor cloud servers",
    "diff.t.r3.oss": "Usually API keys only",
    "diff.t.r4.k": "Architecture & footprint",
    "diff.t.r4.gl": "Native macOS SwiftUI",
    "diff.t.r4.saas": "Cloud + desktop client",
    "diff.t.r4.oss": "Mostly Electron / Tauri",
    "diff.t.r5.k": "Monitoring flow",
    "diff.t.r5.gl": "Region select + permanent rule + auto-watch",
    "diff.t.r5.saas": "Full-screen / audio focused",
    "diff.t.r5.oss": "Manual hotkey / full-screen",
    "suggest.eyebrow": "You decide what's next · Open Source",
    "suggest.h2": "Shape<br><em>Ghostlens.</em>",
    "suggest.lead": "Have a feature idea, spotted a rough edge, or want a new AI provider? Pick a category inside the app and send it — no code and no GitHub account needed. Suggestions are triaged with AI assistance, built in the open, and credited in the release notes.",
    "suggest.c1": "One-click categorized suggestions from inside the app (Feature, UX, Bug, New AI) — no GitHub account needed",
    "suggest.c2": "Zero screen content, text, or API keys are ever attached — only your message",
    "suggest.c3": "Community-driven feedback and AI-assisted prioritization for fast release cycles",
    "suggest.cardTitle": "Shape Ghostlens",
    "suggest.cardPill": "direct channel",
    "suggest.tag1": "Feature Idea",
    "suggest.tag2": "UX & Flow",
    "suggest.tag3": "New AI / Model",
    "suggest.tag4": "Bug",
    "suggest.area1": "#Meeting flow",
    "suggest.area2": "#Permanent rule",
    "suggest.area3": "#Shortcuts",
    "suggest.editorLabel": "Your suggestion",
    "suggest.editorBadge": "AI-assisted triage",
    "suggest.editorBox": "Could you add one-click permanent instruction presets for global calls, technical presentations, and document reviews?",
    "suggest.editorHint": "Becomes an open GitHub issue — that's how it enters the next release plan.",
    "suggest.privacy": "No screen data or keys attached",
    "suggest.cta": "Suggest on GitHub →",
    "install.h2": "Ready in three steps.",
    "install.s1.t": "Open Terminal",
    "install.s1.p": "Press <kbd>⌘</kbd> + <kbd>Space</kbd> to open Spotlight, type <b>Terminal</b> and press <kbd>Enter</kbd>.",
    "install.s2.t": "Paste the command, press Enter",
    "install.s2.p": "Ghostlens is downloaded, installed into <b>Applications</b> and launched automatically, with no macOS “could not verify” warning. If your Mac password is requested, type it (it stays invisible while typing) and press <kbd>Enter</kbd>.",
    "install.s2.note": "To update, just run the same command again.",
    "install.s3.t": "Pick your AI & grant access",
    "install.s3.p": "Connect Claude, ChatGPT, OpenAI, or DeepSeek in Settings. Text + Clipboard mode only needs Accessibility permission. <a class=\"inline-link\" href=\"ayarlar.html\">Read the full Settings Guide →</a>",
    "facts.reqTitle": "Requirements",
    "facts.r1": "<b>Apple Silicon</b> Mac (M-series)",
    "facts.r2": "<b>macOS 14</b> or newer",
    "facts.r3": "<b>Your own AI account</b> (Claude/ChatGPT subscription or Claude/OpenAI/DeepSeek API key)",
    "facts.r4": "<b>Free &amp; open source (MIT)</b> — no invite token or extra subscription",
    "facts.privTitle": "Privacy & Your Data",
    "facts.p1": "Content from your selected area goes <b>directly to the provider you chose</b>. There is no Ghostlens middleman server.",
    "facts.p2": "Your API keys are stored encrypted locally on your Mac only.",
    "facts.p3": "Full source code is <a class=\"inline-link\" href=\"https://github.com/arifferarslan/ghostlens\" target=\"_blank\" rel=\"noopener\">open on GitHub</a> — inspect every line yourself.",
    "finale.h2": "For your next big presentation,<br><em>Ghostlens is right beside you.</em>",
    "finale.star": "Star on GitHub",
    "finale.req": "MIT License · Open-source macOS SwiftUI app",
    "foot.copy": "Ghostlens · MIT Open Source ·",
    "foot.notes": "Release Notes"
  }
};

function readSavedLang() {
  try {
    const v = localStorage.getItem("ghostlens_lang");
    return v === "en" ? "en" : "tr";
  } catch (_) {
    return "tr";
  }
}

function saveLang(lang) {
  try { localStorage.setItem("ghostlens_lang", lang); } catch (_) {}
}

let currentLang = readSavedLang();

/* Sunum slaytını iki ekrana yerleştir */
const slide = document.getElementById("slide");
document.querySelectorAll(".slide-host").forEach((h) => h.append(slide.content.cloneNode(true)));

/* Cevapları kelimelere böl: kaydırdıkça akarak yazılsın */
function splitWords() {
  document.querySelectorAll("[data-words]").forEach((p) => {
    const words = p.textContent.trim().split(/\s+/);
    p.textContent = "";
    words.forEach((w, i) => {
      const s = document.createElement("span");
      s.className = "w"; s.textContent = w;
      p.append(s, i < words.length - 1 ? " " : "");
    });
  });
}

/* Metin + Pano sözleşme maddesini kelimelere böl */
function buildClauseSpans(text) {
  const clauseEl = document.getElementById("tmClause");
  const inboxEl = document.getElementById("tmInbox");
  if (clauseEl) {
    clauseEl.textContent = "";
    const words = text.trim().split(/\s+/);
    words.forEach((w, i) => {
      const s = document.createElement("span");
      s.textContent = w;
      clauseEl.append(s, i < words.length - 1 ? " " : "");
    });
  }
  if (inboxEl) inboxEl.textContent = text;
}

/* Dili DOM'a uygula */
function applyTranslations(lang) {
  const dict = I18N[lang] || I18N.tr;
  document.documentElement.lang = lang;
  document.title = dict["meta.title"];
  const metaDesc = document.querySelector('meta[name="description"]');
  if (metaDesc) metaDesc.setAttribute("content", dict["meta.desc"]);

  document.querySelectorAll("[data-i18n]").forEach((el) => {
    const key = el.getAttribute("data-i18n");
    if (dict[key] !== undefined) el.textContent = dict[key];
  });
  document.querySelectorAll("[data-i18n-html]").forEach((el) => {
    const key = el.getAttribute("data-i18n-html");
    if (dict[key] !== undefined) el.innerHTML = dict[key];
  });
  document.querySelectorAll("[data-i18n-aria]").forEach((el) => {
    const key = el.getAttribute("data-i18n-aria");
    if (dict[key] !== undefined) el.setAttribute("aria-label", dict[key]);
  });

  buildClauseSpans(dict["tm.clause"]);
  splitWords();

  document.querySelectorAll("[data-lang-opt]").forEach((opt) => {
    opt.classList.toggle("active", opt.getAttribute("data-lang-opt") === lang);
  });
}

/* İlk yüklemede dili uygula (GSAP sahneleri kurulmadan önce) */
applyTranslations(currentLang);

/* Maskot: etek dalgalanır, mercek imleci izler */
const NS = "http://www.w3.org/2000/svg";
let uid = 0;
function makeGhost(host) {
  const id = "g" + uid++;
  host.innerHTML = `
  <svg viewBox="0 0 400 430" xmlns="${NS}">
    <defs>
      <linearGradient id="${id}b" x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" stop-color="#9f8bff" stop-opacity=".62"/><stop offset=".55" stop-color="#5a78d8" stop-opacity=".5"/><stop offset="1" stop-color="#6fe0ff" stop-opacity=".82"/>
      </linearGradient>
      <linearGradient id="${id}s" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#bfe9ff"/><stop offset="1" stop-color="#b79bff"/></linearGradient>
      <radialGradient id="${id}l" cx=".42" cy=".38" r=".75"><stop offset="0" stop-color="#7fe6f2"/><stop offset=".55" stop-color="#1c7f9a"/><stop offset="1" stop-color="#0b2a44"/></radialGradient>
      <radialGradient id="${id}r" cx=".5" cy=".5" r=".5"><stop offset=".72" stop-color="#050a24"/><stop offset="1" stop-color="#3b4a86"/></radialGradient>
    </defs>
    <g class="body-layer">
      <path class="body" fill="url(#${id}b)" stroke="url(#${id}s)" stroke-width="4.5"/>
    </g>
    <g class="lens">
      <circle cx="200" cy="178" r="80" fill="none" stroke="#dfe7ff" stroke-opacity=".8" stroke-width="5"/>
      <circle cx="200" cy="178" r="72" fill="url(#${id}r)"/>
      <g class="iris">
        <circle cx="200" cy="178" r="52" fill="url(#${id}l)"/>
        <circle cx="200" cy="178" r="32" fill="none" stroke="#a9f0ff" stroke-opacity=".4" stroke-width="3"/>
        <circle cx="200" cy="178" r="19" fill="#04081d"/>
        <circle cx="215" cy="160" r="8.5" fill="#fff" opacity=".9"/>
        <circle cx="186" cy="195" r="4" fill="#fff" opacity=".45"/>
      </g>
    </g>
  </svg>`;
  const body = host.querySelector(".body"), iris = host.querySelector(".iris");
  const L = 62, R = 338, hem = 346, lobes = 3;
  const shape = (t) => {
    let d = `M${L} 196 C${L} -8 ${R} -8 ${R} 196 C${R} 256 ${R + 14} 292 ${R + 20} ${hem} `;
    const n = 28, flare = 20;
    for (let i = 0; i <= n; i++) {
      const u = i / n, x = (R + flare) - u * (R - L + flare * 2);
      const y = hem + 30 * (1 - Math.cos(u * Math.PI * 2 * lobes)) * .5 * Math.sin(u * Math.PI) ** .35 + 6 * Math.sin(t * 1.9 + u * 7) * Math.sin(u * Math.PI);
      d += `L${x.toFixed(1)} ${y.toFixed(1)} `;
    }
    return d + `C${L - 14} 292 ${L} 256 ${L} 196Z`;
  };
  return { host, body, iris, shape, x: 0, y: 0, cx: 0, cy: 0, visible: true };
}
const ghosts = [...document.querySelectorAll("[data-ghost]")].map(makeGhost);
const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
ghosts.forEach((g) => g.body.setAttribute("d", g.shape(0)));

if (!still) {
  const pointer = { x: innerWidth / 2, y: innerHeight / 3 };
  const updateGhostCenters = () => ghosts.forEach((g) => {
    const r = g.host.getBoundingClientRect();
    g.cx = r.left + r.width / 2;
    g.cy = r.top + r.height * .4;
  });
  updateGhostCenters();
  addEventListener("pointermove", (e) => { pointer.x = e.clientX; pointer.y = e.clientY; }, { passive: true });
  addEventListener("resize", updateGhostCenters, { passive: true });
  addEventListener("scroll", updateGhostCenters, { passive: true });
  const io = new IntersectionObserver((es) => es.forEach((e) => {
    const g = ghosts.find((x) => x.host === e.target);
    if (g) { g.visible = e.isIntersecting; if (g.visible) updateGhostCenters(); }
  }));
  ghosts.forEach((g) => io.observe(g.host));

  gsap.ticker.add((time) => {
    ghosts.forEach((g) => {
      if (!g.visible) return;
      g.body.setAttribute("d", g.shape(time));
      const dx = pointer.x - g.cx, dy = pointer.y - g.cy;
      const a = Math.atan2(dy, dx);
      const m = Math.min(1, Math.hypot(dx, dy) / 300) * 17;
      g.x += (Math.cos(a) * m - g.x) * .12; g.y += (Math.sin(a) * m - g.y) * .12;
      g.iris.setAttribute("transform", `translate(${g.x.toFixed(2)} ${g.y.toFixed(2)})`);
      g.host.style.transform = `translateY(${(Math.sin(time * 1.1) * 12).toFixed(1)}px)`;
    });
  });
}

/* Kaydırmaya bağlı sahneler: masaüstünde sinematik pin, mobilde akıcı ve ferah dikey akış */
gsap.registerPlugin(ScrollTrigger);
let mm = null;

function initScrollScenes(skipIntro = false) {
  if (mm) mm.revert();
  mm = gsap.matchMedia();

  mm.add("(prefers-reduced-motion: no-preference) and (min-width: 801px)", () => {
    ScrollTrigger.config({ ignoreMobileResize: true });
    const lenis = new Lenis({ lerp: .11 });
    lenis.on("scroll", ScrollTrigger.update);
    const raf = (t) => lenis.raf(t * 1000);
    gsap.ticker.add(raf); gsap.ticker.lagSmoothing(0);

    /* Üst menü bağlantıları Lenis ile akıcı kaydırılsın */
    const onNavClick = (e) => {
      const a = e.target.closest('a[href^="#"]');
      if (!a) return;
      const target = document.querySelector(a.getAttribute("href"));
      if (!target) return;
      e.preventDefault();
      lenis.scrollTo(target, { offset: -72, duration: 1.0 });
    };
    document.querySelector(".nav")?.addEventListener("click", onNavClick);

    /* Giriş */
    if (!skipIntro) {
      gsap.timeline({ defaults: { ease: "power4.out" } })
        .from(".mask > span", { yPercent: 112, duration: 1.15, stagger: .11 }, .1)
        .from("#hero .eyebrow", { autoAlpha: 0, y: 14, duration: .8 }, .25)
        .from(".lead, .cta, .hero-req", { autoAlpha: 0, y: 22, duration: .9, stagger: .08 }, .55)
        .from(".hero-ghost svg", { autoAlpha: 0, scale: .72, duration: 1.5 }, 0)
        .from(".nav", { yPercent: -160, duration: 1 }, .4);
    }

    /* Açılış: gövde silinir, yalnız mercek kalır */
    gsap.timeline({ scrollTrigger: { trigger: "#hero", start: "top top", end: "+=110%", pin: true, scrub: .7 } })
      .to(".hero-copy", { autoAlpha: 0, y: -60, ease: "none", duration: .35 }, 0)
      .to(".scroll-hint", { autoAlpha: 0, duration: .1 }, 0)
      .to(".hero-ghost svg", { x: () => { const r = document.querySelector(".hero-ghost").getBoundingClientRect(); return innerWidth / 2 - r.left - r.width / 2; }, scale: 1.25, ease: "power1.inOut", duration: .55 }, 0)
      .to("#hero .body-layer", { opacity: .05, ease: "none", duration: .5 }, .25)
      .to(".vanish", { opacity: 1, ease: "none", duration: .28 }, .5)
      .to("#hero .lens", { opacity: .32, duration: .25 }, .5)
      .to(".vanish", { scale: 1.1, duration: .3, ease: "none" }, .6);

    /* İki ekran */
    const split = gsap.timeline({
      defaults: { ease: "none" },
      scrollTrigger: { trigger: "#split", start: "top top", end: "+=250%", pin: true, scrub: .6, anticipatePin: 1 },
    });
    const youWords = (sel) => `.you ${sel} .w`;
    gsap.set(".cap-1", { autoAlpha: 1 });
    gsap.set(".cap-2, .cap-3", { autoAlpha: 0 });
    gsap.set(".you .sel-ring", { autoAlpha: 1 });
    gsap.set(".you .gpanel", { xPercent: 118 });
    gsap.set([youWords(".q"), youWords(".a")], { autoAlpha: 0 });
    gsap.set(".you .q", { autoAlpha: 0 });
    gsap.set(".them .clean", { autoAlpha: 0, y: -6 });
    split
      .to(".you .sel-ring", { borderColor: "#62d6ff", duration: .4 }, .2)
      .to(".you .sel-ring", { borderColor: "#8f6dff", duration: .4 }, .65)
      .to(".cap-1", { autoAlpha: 0, y: -18, duration: .22 }, 1.1)
      .fromTo(".cap-2", { autoAlpha: 0, y: 18 }, { autoAlpha: 1, y: 0, duration: .24 }, 1.38)
      .to(".you .gpanel", { xPercent: 0, duration: .5, ease: "power2.out" }, 1.1)
      .to(".them .clean", { autoAlpha: 1, y: 0, duration: .3 }, 1.55)
      .to(".you .q", { autoAlpha: 1, duration: .05 }, 1.6)
      .to(youWords(".q"), { autoAlpha: 1, stagger: .04, duration: .05 }, 1.6)
      .to(youWords(".a"), { autoAlpha: 1, stagger: .06, duration: .05 }, 2.05)
      .to(".cap-2", { autoAlpha: 0, y: -18, duration: .22 }, 3.15)
      .fromTo(".cap-3", { autoAlpha: 0, y: 18 }, { autoAlpha: 1, y: 0, duration: .24 }, 3.42)
      .to({}, { duration: .55 });

    /* Metin + Pano */
    const words = gsap.utils.toArray(".clause span");
    gsap.set(".tm-panel .w", { autoAlpha: 0 });
    gsap.set("#textmode .checks li", { autoAlpha: 0, x: -18 });
    const inbox = document.querySelector(".inbox");
    inbox.textContent = "";
    const tm = gsap.timeline({
      defaults: { ease: "none" },
      scrollTrigger: { trigger: "#textmode", start: "top top", end: "+=150%", pin: true, scrub: .6, anticipatePin: 1 },
    });
    tm.to("#textmode .checks li:nth-child(1)", { autoAlpha: 1, x: 0, duration: .25 }, .1);
    words.forEach((w, i) => {
      tm.to(w, { color: "#7a58ee", duration: .08 }, .4 + i * .07);
    });
    const clones = words.map((w) => {
      const c = document.createElement("span");
      c.textContent = w.textContent; c.style.display = "inline-block"; c.style.opacity = "0";
      c.style.marginRight = ".3em"; inbox.append(c); return c;
    });
    clones.forEach((c, i) => tm.fromTo(c, { y: 14, opacity: 0 }, { y: 0, opacity: 1, duration: .1 }, .46 + i * .07));
    tm.to("#textmode .checks li:nth-child(2)", { autoAlpha: 1, x: 0, duration: .25 }, .9)
      .to(".tm-panel .w", { autoAlpha: 1, stagger: .05, duration: .05 }, 1.45)
      .to("#textmode .checks li:nth-child(3)", { autoAlpha: 1, x: 0, duration: .25 }, 1.9)
      .to({}, { duration: .35 });

    /* Kurulum çizgisi */
    const steps = document.querySelector(".steps");
    ScrollTrigger.create({
      trigger: steps, start: "top 65%", end: "bottom 65%", scrub: .4,
      onUpdate: (s) => steps.style.setProperty("--p", s.progress.toFixed(3)),
    });
    steps.style.setProperty("--p", 0);
    gsap.utils.toArray(".steps li").forEach((li) => gsap.from(li, {
      autoAlpha: 0, x: 26, duration: .8, ease: "power3.out", scrollTrigger: { trigger: li, start: "top 80%" },
    }));

    /* Genel belirme */
    if (!skipIntro) {
      ScrollTrigger.batch("[data-rev]", {
        start: "top 86%", once: true,
        onEnter: (b) => gsap.fromTo(b, { autoAlpha: 0, y: 34 }, { autoAlpha: 1, y: 0, duration: .95, ease: "power3.out", stagger: .09, overwrite: true }),
      });
      gsap.set("[data-rev]", { autoAlpha: 0 });
    }

    /* Mıknatıslı düğme */
    document.querySelectorAll("[data-magnet]").forEach((b) => {
      const x = gsap.quickTo(b, "x", { duration: .5, ease: "power3" }), y = gsap.quickTo(b, "y", { duration: .5, ease: "power3" });
      b.addEventListener("pointermove", (e) => { const r = b.getBoundingClientRect(); x((e.clientX - r.left - r.width / 2) * .28); y((e.clientY - r.top - r.height / 2) * .36); });
      b.addEventListener("pointerleave", () => { x(0); y(0); });
    });

    /* Tuşlar yalnız bölüm ekrandayken sırayla basılır */
    const groups = gsap.utils.toArray(".caps").map((c) => [...c.children]);
    let g = 0, press = null;
    const startPress = () => {
      if (press) return;
      press = setInterval(() => {
        const keys = groups[g % groups.length]; g++;
        keys.forEach((k, i) => { setTimeout(() => k.classList.add("down"), i * 90); setTimeout(() => k.classList.remove("down"), 520 + i * 60); });
      }, 1250);
    };
    const stopPress = () => { if (press) { clearInterval(press); press = null; } };
    const keysEl = document.querySelector(".keys");
    const keysIo = keysEl ? new IntersectionObserver((es) => es.forEach((e) => (e.isIntersecting ? startPress() : stopPress()))) : null;
    if (keysEl && keysIo) keysIo.observe(keysEl);

    return () => {
      stopPress();
      keysIo?.disconnect();
      document.querySelector(".nav")?.removeEventListener("click", onNavClick);
      gsap.ticker.remove(raf);
      lenis.destroy();
    };
  });

  /* Mobil / Instagram içi tarayıcı: pin yok, hafif giriş animasyonu */
  mm.add("(prefers-reduced-motion: no-preference) and (max-width: 800px)", () => {
    if (!skipIntro) {
      gsap.from("#hero .eyebrow, #hero h1, #hero .lead, #hero .cta, #hero .hero-req", {
        autoAlpha: 0, y: 18, duration: .7, stagger: .07, ease: "power3.out", clearProps: "transform,opacity"
      });
      ScrollTrigger.batch("[data-rev]", {
        start: "top 90%", once: true,
        onEnter: (b) => gsap.fromTo(b, { autoAlpha: 0, y: 20 }, { autoAlpha: 1, y: 0, duration: .65, ease: "power2.out", stagger: .06, overwrite: true }),
      });
      gsap.set("[data-rev]", { autoAlpha: 0 });
    }
  });
}

initScrollScenes(false);
addEventListener("load", () => ScrollTrigger.refresh());

/* Dil değiştirici (TR | EN) */
const langBtn = document.getElementById("langToggle");
if (langBtn) {
  langBtn.addEventListener("click", () => {
    currentLang = currentLang === "tr" ? "en" : "tr";
    saveLang(currentLang);
    const scrollY = window.scrollY;
    if (mm) mm.revert();
    applyTranslations(currentLang);
    initScrollScenes(true);
    ScrollTrigger.refresh();
    window.scrollTo(0, scrollY);
  });
}

/* Tek satır kurulum komutu kopyalama */
document.querySelectorAll("[data-copy-cmd]").forEach((btn) => {
  btn.addEventListener("click", async () => {
    const cmd = btn.getAttribute("data-copy-cmd") || "";
    try {
      await navigator.clipboard.writeText(cmd);
    } catch (_) {
      const ta = document.createElement("textarea");
      ta.value = cmd;
      ta.style.position = "fixed";
      ta.style.opacity = "0";
      document.body.appendChild(ta);
      ta.select();
      document.execCommand("copy");
      document.body.removeChild(ta);
    }
    const dict = I18N[currentLang] || I18N.tr;
    btn.textContent = dict["cmd.copied"] || "Kopyalandı ✓";
    btn.classList.add("copied");
    clearTimeout(btn._copyTimer);
    btn._copyTimer = setTimeout(() => {
      const d = I18N[currentLang] || I18N.tr;
      btn.textContent = d["cmd.copy"] || "Kopyala";
      btn.classList.remove("copied");
    }, 2000);
  });
});
