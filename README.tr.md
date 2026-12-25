<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-tr-dark.webp">
    <img src="docs/images/hero-tr-light.webp" alt="BStoeq, birçok uygulama yerine tek menü çubuğu uygulaması" width="838">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.dmg"><img src="docs/images/download-tr.webp" alt="Mac için indir" height="48"></a>
</p>

<p align="center"><sub>macOS 27 veya üstü &nbsp;·&nbsp; Apple Silicon &nbsp;·&nbsp; Türkçe, İngilizce ve Almanca</sub></p>

<p align="center">
  <a href="docs/GUIDE.tr.md">Kullanım kılavuzu</a> &nbsp;·&nbsp;
  <a href="docs/INSTALL.tr.md">Kurulum kılavuzu</a> &nbsp;·&nbsp;
  <a href="https://github.com/BSARPEL/BStoeq/releases/latest">Sürüm notları</a> &nbsp;·&nbsp;
  <a href="README.md">English</a> / <b>Türkçe</b>
</p>

BStoeq, menü çubuğunu derli toplu tutar ve normalde her biri ayrı bir uygulama gerektiren işleri üstlenir: arşivler, dosya dönüştürme, disk temizliği, kopya dosyalar, uygulama kaldırma, indirmeler, sıcaklık ve fanlar, bir de 56 küçük araç. Dosyaların Mac’inde kalır.

<p align="center">
  <a href="docs/guide/menu-bar.tr.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-menubar-tr-dark.webp"><img src="docs/images/card-menubar-tr-light.webp" width="416" alt="Menü çubuğu. Hangi simgelerin göz önünde kalacağını seç. Gizliler bir tık ya da ⌥⌘B uzakta."></picture></a>
  <a href="docs/guide/converting-files.tr.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-converter-tr-dark.webp"><img src="docs/images/card-converter-tr-light.webp" width="416" alt="Dosya dönüştürme. Dosyaları sürüklerken Option’a bas, bir biçime bırak: görüntü, PDF, belge, video, ses."></picture></a>
  <a href="docs/guide/archives.tr.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-archives-tr-dark.webp"><img src="docs/images/card-archives-tr-light.webp" width="416" alt="Arşivler. ZIP, 7z, RAR ve TAR arşivlerini aç, önizle, test et, çıkart. ZIP, 7z ve TAR oluştur."></picture></a>
  <a href="docs/guide/disk-space-and-cleanup.tr.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-disk-tr-dark.webp"><img src="docs/images/card-disk-tr-light.webp" width="416" alt="Disk alanı ve temizlik. Bir diski ya da klasörü neyin doldurduğunu gör; eski önbellek, günlük ve kurulum dosyalarını temizle."></picture></a>
  <a href="docs/guide/duplicates-and-uninstalling.tr.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-duplicates-tr-dark.webp"><img src="docs/images/card-duplicates-tr-light.webp" width="416" alt="Kopya dosyalar ve uygulama kaldırma. İçeriği birebir aynı dosyaları bul. Uygulamayı verileriyle birlikte kaldır."></picture></a>
  <a href="docs/guide/downloads.tr.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-downloads-tr-dark.webp"><img src="docs/images/card-downloads-tr-light.webp" width="416" alt="Video ve müzik indirme. İndirmeye hakkın olan bir YouTube videosunu ya da oynatma listesini video, MP3 veya M4A olarak kaydet."></picture></a>
  <a href="docs/guide/toolbox.tr.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-toolbox-tr-dark.webp"><img src="docs/images/card-toolbox-tr-light.webp" width="416" alt="Araç kutusu. 56 küçük araç: ekran kaydı, pano geçmişi, pencere düzeni, zamanlayıcılar, metin tanıma."></picture></a>
  <a href="docs/guide/temperature-and-fans.tr.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/card-fans-tr-dark.webp"><img src="docs/images/card-fans-tr-light.webp" width="416" alt="Sıcaklık ve fan. Sıcaklıklar ve fan hızı menü çubuğunda. Fanları elle ya da kurallarla yönet."></picture></a>
</p>

> **Not:** Araç kutusu ve sıcaklık sayfası 2.3.1 sürümünden yeni olduğu için hazır pakette henüz yok. Sonraki sürümü beklemeden kullanmak için `./scripts/install.sh` ile kaynaktan kur; ayrıntılar [kurulum kılavuzunda](docs/INSTALL.tr.md#otomatik-kurulum).

## GitHub’dan kurulum

BStoeq için **Apple Silicon işlemcili bir Mac ve macOS 27.0 veya üstü** gerekir. İkisini de **Apple menüsü → Bu Mac Hakkında** bölümünde görürsün: çipin adı “Apple” ile başlamalı, örneğin Apple M1.

1. [BStoeq’i indir](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.dmg). Güncelleme yapıyorsan önce menü çubuğundan BStoeq’ten çık.
2. İndirdiğin dosyayı aç ve **BStoeq**’i yanındaki **Applications** (Uygulamalar) klasörüne sürükle.
3. BStoeq’i **Uygulamalar** klasöründen aç.

> **Not:** Bu paket yerel (*ad hoc*) imzalıdır ve Apple noter onayı taşımaz. Bu yüzden macOS ilk açılışta onu durdurur ve Apple’ın, BStoeq’in kötü amaçlı yazılım içermediğini doğrulayamadığını söyler. Kaynağa güveniyor ve [indirdiğin dosyayı denetlediysen](docs/INSTALL.tr.md#hazır-uygulama) **Bitti**’ye bas, sonra **Sistem Ayarları → Gizlilik ve Güvenlik → Yine de Aç** seçeneğini kullan. [Apple’ın ilk açılış kılavuzu](https://support.apple.com/tr-tr/102445)

Bir kurucu paket ve ZIP dosyası da var. Video ve müzik indirmek için ayrıca uygulamayla gelmeyen iki araç gerekir: `yt-dlp` ve `ffmpeg`. [Kurulum kılavuzu](docs/INSTALL.tr.md) öteki paketleri, bu araçları ve kaynaktan derlemeyi anlatır.

## Gizlilik ve güvenlik

- **Dosyaların Mac’inde kalır.** BStoeq yalnızca senin istediğin işler için internete çıkar: video ve müzik indirmeleri, görüntüsünü aldığın sayfa, Avrupa Merkez Bankası’nın döviz kurları ve e-posta hesabınla gönderilen uyarılar.
- **Neyin gideceğine sen karar verirsin.** Temizlik, kopya dosyalar ve uygulama kaldırma önce bulduklarını gösterir; yalnızca onayladıkların Çöp Sepeti’ne gider.
- **İzinlerin hepsi isteğe bağlıdır.** Simgeleri gizlemek için hiçbiri gerekmez. [Hangi izin ne işe yarar](docs/guide/permissions.tr.md)
- **Fanlar macOS’a geri döner:** BStoeq kapanınca, takılınca ve Mac uyumadan önce.

## Proje

BStoeq, Swift ile SwiftUI ve AppKit kullanılarak yazıldı; kaynak kodunun tamamı bu depoda. [Katkı kılavuzu](CONTRIBUTING.md) derleme ve test adımlarını, [üçüncü taraf bildirimleri](THIRD_PARTY_NOTICES.md) uygulamayla gelen bileşenleri ve lisanslarını anlatır.

BStoeq bağımsız bir projedir. Apple, YouTube ya da burada adı geçen diğer yazılımların yapımcılarıyla bağlantılı değildir ve onlar tarafından onaylanmamıştır; adlar sahiplerinin markalarıdır.
