# BStoeq geliştirme kılavuzu

## Çalışma ortamı

Güncel kaynak kodu ve medya araçlarını kurmak için proje klasöründe `./scripts/install.sh` çalıştır. `./scripts/install.sh --release` ise GitHub’daki hazır sürümü indirir, beklenen SHA-256 değerini denetler ve tam Xcode kurulumu olmadan yükler. Geliştirme ve test için Apple Silicon üzerinde macOS 27 veya üstü ve Swift 6 ile macOS 27 SDK’sını içeren tam Xcode kurulumu gerekir. SwiftUI görünümleri Xcode ile gelen makro eklentilerini kullanır. Proje kökünden SwiftPM komutlarını çalıştırabilirsin. [Kurulum kılavuzu](docs/INSTALL.tr.md)

```sh
swift build
swift test
```

Menü çubuğundaki davranışı denemek için aşağıdaki paketleme komutunu çalıştır. `dist/BStoeq-macOS.zip` içindeki uygulamayı **Uygulamalar** klasörüne kur ve oradan aç. Paketleme betiği derlenmiş arşiv motorunu, çalışma zamanında kullanılan kaynak paketlerini, çevirileri ve lisansları uygulamaya ekler. [Kurulum ve ilk açılış](docs/INSTALL.tr.md#hazır-uygulama)

## Kaynak düzeni

- `Sources/BStoeq` menü çubuğu uygulamasını, ayarları ve kullanıcı işlemlerini yönetir. `Toolbox` klasörü araç kutusunun araçlarını ve sayfalarını, `Climate` klasörü sıcaklık ve fan sayfasını, menü çubuğundaki sıcaklık simgesini ve uyarıları içerir.
- `Sources/BStoeqCore` disk, temizlik ve kopya dosya taramalarını, uygulama kaldırmayı, indirme seçeneklerini ve ortak modelleri içerir. `Toolbox` klasöründe araçların arayüzden bağımsız mantığı durur: araç listesi, zaman hesapları, metin ve birim dönüştürme, pencere yerleşimi, pano geçmişi ve sistem ölçümleri. Yeni bir araç `ToolKind` listesine eklenir.
- `Sources/FanCore` algılayıcı ve fan okumayı, fan kurallarını, sınırları, uyarıları ve kayıt dosyasını içerir. `Sources/FanHelper` fan hızını yönetici yetkisiyle değiştiren küçük yardımcı programdır; `Sources/DriveSMART` disk sıcaklığını Apple’ın IOKit arayüzüyle okur. Testler gerçek fanlara yazmaz, sahte bir denetleyici kullanır.
- `Sources/BStoeqRuntime` ve `Sources/MenuBarBridge` menü çubuğuyla sistem düzeyindeki etkileşimi sağlar.
- `Sources/ConvertCore` dosya dönüştürücünün motorunu, biçim ve hedef listelerini, dönüştürücüleri (görüntü, PDF, belge, altyazı, tablo, ses ve video) ve sürükleme halkasının saf mantığını içerir. Dönüştürücüler yalnızca Apple çatılarını ve kullanıcının kurduğu `ffmpeg` ile `cwebp` araçlarını kullanır. Yeni bir dönüştürücü `Converter` protokolünü uygular ve `ConversionEngine.standardConverters()` listesine eklenir; `StandardConvertersTests` aynı dönüştürmeyi iki dönüştürücünün üstlenmediğini denetler.
- `Sources/ArchiveCore` arşiv biçimlerini, 7-Zip süreçlerini ve dosya işlemlerini yönetir. `Sources/ArchiveWorkspace` arşiv penceresini ve dosya gezginini içerir.
- `Tests` birim ve regresyon testlerini barındırır. `Resources` paket bilgilerini, araçları ve lisans metinlerini içerir.
- `BStoeq Kur.command`, Finder’dan hazır sürüm kurulumunu başlatır. `scripts/install.sh` kurulum türüne göre gereken bağımlılıkları sağlar. `scripts/install-app.sh` uygulama kimliğini ve imzasını denetleyip paketi Uygulamalar klasörüne taşır.
- `scripts/package-dmg.sh` uygulamayı, Uygulamalar klasörüne giden bir kısayolla birlikte sürükle-bırak kurulum için bir disk görüntüsüne (`.dmg`) yerleştirir; `package-installer.sh` gibi hazır bir `BStoeq.app` veya `BStoeq-macOS.zip` da alabilir.
- `scripts/package-installer.sh` uygulamayı bir macOS kurucu paketine (`.pkg`) yerleştirir. `scripts/installer` klasöründeki `preinstall` ve `postinstall` betikleri kurulum sırasında yönetici yetkisiyle çalışır.
- `docs/guide` uygulamanın her bölümü için biri İngilizce, biri Türkçe (`.tr.md`) iki kılavuz sayfası içerir; `docs/GUIDE.md` ve `docs/GUIDE.tr.md` bu sayfaların listesidir. İki dil birlikte güncellenir. `docs/images` görselleri her dil için açık ve koyu görünümde tutar.
- `scripts/pictures` bu görselleri çizer. `stage` klasöründeki kod uygulamanın sayfalarını örnek verilerle doldurur, `pages` klasöründeki sayfalar da çıkan ham resimleri README ve kılavuz görsellerine dönüştürür. [Sayfa görselleri](#sayfa-görselleri)
- `scripts/build.sh` dağıtım paketini oluşturur ve `scripts/icon.swift` simgelerini üretir. Elle test için `scripts/TestFixture.swift` geçici bir menü çubuğu simgesi oluşturur. `scripts/engine-probe.m` menü çubuğu sistem arayüzünün etkinleştirilip serbest bırakılabildiğini denetler.

## Değişiklikleri doğrulama

SwiftPM filtresiyle yalnızca değiştirdiğin alanın testlerini çalıştırabilirsin. Aşağıdaki iki komut temizlikte uygulama seçimini ve arşiv işlemlerini sınar.

```sh
swift test --filter UnusedAppsTests
swift test --filter ArchiveCoreTests
```

Dosya taşıma, çıkartma veya temizleme davranışlarını test ederken geçici bir klasörde deneme verileri oluştur. Mevcut testler temizleme işlemlerinde geçici bir Çöp Sepeti kullanır. Yeni bir arayüz metni eklersen ilgili dil kaynağına Türkçe, İngilizce ve Almanca karşılıklarını ekle. Bir değişikliği paylaşırken hangi kullanım senaryosunu etkilediğini, nasıl tekrarlanabildiğini ve hangi kontrolleri çalıştırdığını belirt.

## Sayfa görselleri

README ve kılavuz görselleri ekran görüntüsü alınarak değil, uygulamanın kendi sayfaları örnek verilerle çizilerek hazırlanır. Bir sayfanın görünümü değiştiğinde aşağıdaki komut bütün görselleri yeniden çizer. `docs/images` klasöründe yalnızca görünümü değişenleri yeniler ve adlarını yazar; gözle ayırt edilemeyecek kadar küçük farkları atlar.

```sh
./scripts/pictures/make.sh
```

- Tam Xcode kurulumu, Google Chrome ve `cwebp` aracı (`brew install webp`) gerekir. Diskte en az 25 GB boş alan olmalıdır: örnek dosyalar kısa bir süre yer ayırır, içlerine veri yazılmaz.
- Uygulamanın kodu yalnızca `.build/pictures` içindeki bir kopyada değiştirilir. Git bu klasörü yok sayar, istediğinde silebilirsin. Görsellere gerçek menü çubuğundan, dosyalardan, uygulamalardan veya algılayıcılardan bir şey girmez.
- macOS menüleri yalnızca açıkken çizdiği için sıcaklık menüsü birkaç kez kısa süreliğine ekranda açılır. Bu sırada ekran açık ve kilitsiz olmalıdır.
- Yalnızca `scripts/pictures/pages` klasöründeki bir metin, renk ya da yerleşim değiştiyse `./scripts/pictures/make.sh --pages` son çizilen sayfaları kullanır ve daha kısa sürer. Tek bir görsel için `./scripts/pictures/draw.sh card-toolbox-tr-light` yeterlidir. Kartların cümleleri `README.md` ve `README.tr.md` içinde görsel açıklaması (`alt`) olarak da durur; bir cümleyi değiştirirsen orada da değiştir.
- Kılavuza yeni bir sayfanın görselini eklemek için sayfayı `stage/StagePictures.swift` içindeki bir testle çiz, adını ve görselde biteceği yeri `draw.sh` başındaki `ends` listesine yaz, sonra görseli iki dildeki kılavuz sayfasına yerleştir.
- Uygulama kodunda `scripts/pictures/prepare.py` betiğinin aradığı bir metin değiştiyse komut durur, dosyanın adını ve aradığı metni yazar. O metni betikte de güncelle.
- Görsellere başka ürünlerin logosunu, simgesini veya ekran görüntüsünü ekleme. Örnek uygulamalar ve simgeleri `scripts/pictures/stage/SampleApps.swift` içinde çizilir.

Paylaşılan bağlantılarda görünen `docs/images/social-preview.png` GitHub’a kendiliğinden yüklenmez. Değiştiğinde deponun **Settings → General → Social preview** bölümünden elle yükle.

## Paketleme ve imzalama

Aşağıdaki komut bir Release derlemesi alır, paketi yerel (*ad hoc*) imzayla imzalar ve ZIP dosyasını `dist/` klasörüne yazar. Ayrı bir çıktı klasörü seçmek için `BSTOEQ_OUTPUT_DIR` ayarlanabilir.

```sh
BSTOEQ_SIGNING_IDENTITY=- ./scripts/build.sh
```

Kendi sertifikanı kullanmak için `BSTOEQ_SIGNING_IDENTITY` değerini imza kimliğin olarak ayarla. Varsayılan ayarlarda betik, Anahtar Zinciri’nde tek bir uygun Apple Development kimliği bulursa o kimliği kullanır. Geliştirici sertifikasıyla imzalanan uygulamanın imza bilgilerinde sertifika sahibi görünür. Apple’ın noter onayı ayrı bir dağıtım adımıdır.

Kurucu paketi için `./scripts/package-installer.sh` çalıştır. Betik önce `scripts/build.sh` ile uygulamayı derler ve `dist/BStoeq-macOS.pkg` dosyasını yazar. Hazır bir `BStoeq.app` veya `BStoeq-macOS.zip` verirsen derleme yapmadan o kopyayı paketler. Kurucu, çalışan bir BStoeq varken durur, Uygulamalar klasöründeki önceki kopyayı bütün olarak değiştirir, kurulan paketin kod imzasını doğrular ve uygulamayı kurulumu yapan kullanıcıya devreder. Böylece `scripts/install-app.sh` sonraki güncellemeyi yönetici yetkisi olmadan yapabilir. Paketi imzalamak için `BSTOEQ_INSTALLER_IDENTITY` değerini bir *Developer ID Installer* kimliği olarak ayarla. `preinstall` betiğini değiştirirsen hedef yolunu ikinci argümandan aldığını unutma: betiği geçici bir klasörü hedef göstererek deneyebilirsin.

Üçüncü taraf motoru değiştirirken çalıştırılabilir dosyayı, karşılık gelen kaynak arşivini, lisans metinlerini ve doğrulama özetlerini birlikte güncelle. Bileşenlerin konumları üçüncü taraf bildirimlerinde bulunur. [Üçüncü taraf bildirimleri](THIRD_PARTY_NOTICES.md)
