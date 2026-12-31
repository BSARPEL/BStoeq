# BStoeq kurulum kılavuzu

[← README](../README.tr.md) · [Kullanım kılavuzu](GUIDE.tr.md) · [English](INSTALL.md) / **Türkçe**

Bu kılavuz hazır uygulamanın kurulumunu, indirme araçlarıyla otomatik kurulumu, kaynaktan derlemeyi ve kurucu paketi oluşturmayı anlatır.

## Hazır uygulama

Her sürümde aynı uygulama üç biçimde sunulur. Birini seç; hiçbiri için Xcode veya Homebrew gerekmez.

| Dosya | Nasıl kurulur |
|---|---|
| [**BStoeq-macOS.dmg**](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.dmg) | Aç ve **BStoeq**’i yanındaki **Applications** (Uygulamalar) klasörüne sürükle. |
| [**BStoeq-macOS.pkg**](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.pkg) | Çift tıkla ve yükleyicideki adımları izle. Yönetici parolası ister. |
| [**BStoeq-macOS.zip**](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.zip) | Finder’da aç ve **BStoeq.app** dosyasını **Uygulamalar** klasörüne taşı. |

1. Güncelleme yapıyorsan önce menü çubuğundan BStoeq’ten çık.
2. İndirdiğin dosyayı açmadan önce Terminal’de denetleyebilirsin, örneğin `shasum -a 256 ~/Downloads/BStoeq-macOS.dmg`; çıkan değeri [sürüm sayfasındaki](https://github.com/BSARPEL/BStoeq/releases/latest) SHA-256 ile karşılaştır.
3. BStoeq’i **Uygulamalar** klasöründen aç. Güncellemeden sonra [izinleri](guide/permissions.tr.md#güncellemeden-sonra) yeniden vermen gerekebilir.

> **Not:** Bu paket yerel (*ad hoc*) imzalıdır ve Apple noter onayı taşımaz. Bu yüzden macOS ilk açılışta onu durdurur ve Apple’ın, BStoeq’in kötü amaçlı yazılım içermediğini doğrulayamadığını söyler. Kaynağa güveniyor ve SHA-256 özetini doğruladıysan **Bitti**’ye bas, sonra **Sistem Ayarları → Gizlilik ve Güvenlik → Yine de Aç** seçeneğini kullan. macOS bunun yerine uygulamanın hasar gördüğünü söylerse açma, yeniden indir. [Apple’ın ilk açılış kılavuzu](https://support.apple.com/tr-tr/102445)

## Otomatik kurulum

**Hazır uygulamayı ve indirme araçlarını birlikte kurmak için** bu deponun **Code → Download ZIP** seçeneğiyle kaynak arşivini indir. Finder’da arşivi aç, çıkan `BStoeq-main` klasöründeki **BStoeq Kur.command** dosyasına çift tıkla. macOS, Apple doğrulayamadığı için dosyayı açmazsa **Bitti**’ye bas, **Sistem Ayarları → Gizlilik ve Güvenlik → Yine de Aç** seçeneğini kullanıp onayla ya da kurulumu aşağıda anlatıldığı gibi Terminal’den başlat. Kurulum Terminal’de çalışır. Yayımlanmış `v2.3.2` ZIP’ini indirir, SHA-256 özetini denetler, eksik medya araçlarını kurar ve uygulamayı **Uygulamalar** klasörüne yerleştirir. Tam Xcode gerekmez. [Kurucu dosyalarını indir (ana dal ZIP)](https://github.com/BSARPEL/BStoeq/archive/refs/heads/main.zip)

Aynı işlemi Terminal’den başlatmak için `cd` yazıp bir boşluk bırak, proje klasörünü Terminal’e sürükle, Return’e bas ve aşağıdaki komutu çalıştır.

```sh
./scripts/install.sh --release
```

**Ana daldaki en yeni düzeltmelerle kurmak için** proje klasöründe `./scripts/install.sh` çalıştır. Bu seçenek uygun Xcode sürümünü bulur veya kurar, uygulamayı bu klasördeki kaynak koddan derler ve yerel imzayla yükler. Git kullanıyorsan baştan sona şu komutları çalıştırabilirsin.

```sh
git clone https://github.com/BSARPEL/BStoeq.git
cd BStoeq
./scripts/install.sh
```

Betiği kendi kullanıcı hesabından çalıştır ve kurulum sırasında Terminal’i açık tut. Mevcut bir BStoeq kopyasını güncelliyorsan önce menü çubuğundaki simgeden uygulamadan çık.

- **Homebrew** yalnızca eksik bir paketi kurmak için gerekir. Mac’inde yoksa betik resmî Homebrew kurucusunu indirir. Bu kurucu, gerekli Apple Komut Satırı Araçları’nı da yükler. Terminal’de onay veya yönetici parolası istenebilir. [Homebrew’un kurulum belgeleri](https://docs.brew.sh/Installation)
- **Kaynaktan kurulumda uygun Xcode bulunamazsa** betik Homebrew üzerinden `mas` aracını yükler ve Mac App Store’dan Xcode’u edinmeyi veya güncellemeyi dener. App Store açılırsa Apple hesabınla orada oturum aç, Xcode’un indirilmesini tamamla ve proje klasöründe `./scripts/install.sh` komutunu tekrarla. Xcode ilk kullanım bileşenleri veya lisans onayı istiyorsa açılan Xcode penceresindeki adımları tamamla. [mas ile App Store kurulumu](https://github.com/mas-cli/mas#commands)
- **Medya indirmeleri için** kurucu, uygulamanın erişebildiği mevcut araçları kullanır. Eksikse YouTube bağlantıları için `yt-dlp` ve JavaScript çalışma ortamı `deno`, ses ve video işlemleri için `ffmpeg` ile `ffprobe` kurulur. [Homebrew yt-dlp paketi](https://formulae.brew.sh/formula/yt-dlp)

Kurulum tamamlandığında **Uygulamalar → BStoeq**’i aç veya Terminal’de şu komutu çalıştır.

```sh
open /Applications/BStoeq.app
```

İlk açılışta ayarlar penceresi ve menü çubuğu simgesi görünür. Pencereyi kapattıktan sonra simgeye sağ tıklayıp **BStoeq ayarları…** veya **Arşiv yöneticisini aç…** seçeneğini kullanabilirsin.

## Elle paketleme ve kurulum

GitHub’ın **Code → Download ZIP** ve **Source code (zip)** seçenekleri derleme için kaynak kodu içerir.

Paketi kendin oluşturmak için Swift 6 araç zincirini ve macOS 27 SDK’sını içeren tam Xcode uygulamasını kur. Xcode’u açıp ilk kullanım adımlarını tamamla. Proje klasöründe aşağıdaki komutu çalıştır. Derleme başarıyla tamamlanınca Finder’da seçilen ZIP’i aç ve **BStoeq.app** dosyasını **Uygulamalar** klasörüne taşı.

```sh
BSTOEQ_SIGNING_IDENTITY=- ./scripts/build.sh && open -R dist/BStoeq-macOS.zip
```

Yerel imza için geliştirici sertifikası gerekmez. macOS, internetten indirdiğin hazır bir uygulamayı doğrulayamazsa paketin kaynağını kontrol et. Kendi kopyanı bu depodan derleyebilirsin. [Apple’ın uygulama güvenliği kılavuzu](https://support.apple.com/tr-tr/102445)

## Kurucu paketi oluşturma

BStoeq’i çift tıklanarak kurulan bir kurucu olarak vermek için **BStoeq-macOS.pkg** dosyasını oluştur. Aşağıdaki komut uygulamayı yukarıda anlatıldığı gibi derler ve standart bir macOS kurucu paketine yerleştirir.

```sh
BSTOEQ_SIGNING_IDENTITY=- ./scripts/package-installer.sh && open -R dist/BStoeq-macOS.pkg
```

Pakete çift tıklayınca Yükleyici açılır. Yönetici parolasını ister ve **BStoeq.app** dosyasını **Uygulamalar** klasörüne yerleştirir. Böylece uygulama beklediği konumdan açılır. Paket, macOS 27.0 veya üstünü çalıştıran Apple Silicon işlemcili bir Mac’in başlangıç diskine kurulur.

- **Elindeki bir kopyayı paketlemek için** onu betiğe ver. Örneğin yayımlanmış ZIP’in SHA-256 özetini denetledikten sonra `./scripts/package-installer.sh ~/Downloads/BStoeq-macOS.zip` çalıştır. Bir `BStoeq.app` paketi de verilebilir.
- **Güncelleme yaparken** önce menü çubuğundaki simgeden BStoeq’ten çık. Uygulama hâlâ çalışıyorsa kurucu durur. Uygulamalar klasöründeki önceki kopya bütün olarak değiştirilir, ayarların korunur.
- **Paket yalnızca uygulamayı içerir.** Video ve müzik indirmek için `yt-dlp` ile `ffmpeg` araçlarını sonradan ekle. [Video ve müzik indirme](guide/downloads.tr.md)
- **Paket imzasızdır.** İmzalamak için `BSTOEQ_INSTALLER_IDENTITY` değerini Anahtar Zinciri’ndeki bir *Developer ID Installer* sertifikası olarak ayarla. macOS, internetten indirilen imzasız bir paket için uyarı gösterir. Kaynağına güveniyorsan **Sistem Ayarları → Gizlilik ve Güvenlik → Yine de Aç** seçeneğini kullanabilirsin.

## Kurulumu denetleme

- **Uygulama, Uygulamalar klasörünü açmanı istiyorsa** çıkarttığın kopyayı `/Applications/BStoeq.app` konumuna taşı ve oradan başlat.
- **Derleme sırasında SDK veya `SwiftUIMacros` hatası alırsan** macOS 27 SDK’sını içeren tam Xcode uygulamasını aç. **Xcode → Settings → Locations → Command Line Tools** bölümünde bu Xcode sürümünü seç. Terminal’de `xcrun --sdk macosx --show-sdk-version` ile SDK sürümünü kontrol edip kurulum komutunu yeniden çalıştır. [Apple’ın Xcode indirme sayfası](https://developer.apple.com/xcode/resources/)
- **Kurulu sürümü denetlemek için** aşağıdaki komutu çalıştır. Çıktıda sürüm, uygulama konumu ve Erişilebilirlik izninin durumu görünür. `MenuBarClientCore: unavailable` görünüyorsa menü simgelerini gizlemek için gereken sistem bileşeni bu macOS sürümünde kullanılamıyordur.

```sh
/Applications/BStoeq.app/Contents/MacOS/BStoeq --diagnostics
```

## BStoeq’i kaldırma

Fan yardımcı programını kurduysan önce onu kaldır: **Ayarlar → Sıcaklık ve fan → Seçenekler → Kaldır…**. macOS yönetici parolanı ister. Yardımcı program uygulamanın dışında durduğu için yalnızca uygulamayı silmek onu geride bırakır. Ardından menü çubuğundaki simgeden BStoeq’ten çık ve uygulamayı Çöp Sepeti’ne taşı.
