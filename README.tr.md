<p align="center">
  <img src="docs/images/bstoeq-hero.png" alt="macOS için BStoeq: menü çubuğu, arşiv, disk ve fanlar; yanında 56 küçük araç" width="100%">
</p>

<p align="center">
  <a href="https://github.com/BSARPEL/BStoeq/releases/latest"><img src="https://img.shields.io/github/v/release/BSARPEL/BStoeq?style=flat-square&color=6d55cc&label=s%C3%BCr%C3%BCm" alt="Son sürüm"></a>
  <img src="https://img.shields.io/badge/macOS-27%2B-2b1d4a?style=flat-square" alt="macOS 27+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-2b1d4a?style=flat-square" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/Swift-6-f05138?style=flat-square" alt="Swift 6">
  <img src="https://img.shields.io/badge/diller-TR%20%C2%B7%20EN%20%C2%B7%20DE-6d55cc?style=flat-square" alt="Arayüz Türkçe, İngilizce ve Almanca">
</p>

<p align="center">
  <a href="https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.dmg"><b>Mac için indir</b></a> &nbsp;·&nbsp;
  <a href="https://github.com/BSARPEL/BStoeq/releases/latest">Sürüm notları</a> &nbsp;·&nbsp;
  <a href="docs/INSTALL.tr.md">Kurulum kılavuzu</a> &nbsp;·&nbsp;
  <a href="README.md">English</a> / <b>Türkçe</b>
</p>

**Birçok uygulama yerine tek menü çubuğu uygulaması.** BStoeq menü simgelerini düzenler, arşiv açar ve oluşturur, dosyaları olduğu yerde dönüştürür, diskini neyin doldurduğunu gösterir, kopya dosyaları bulur, uygulamaları verileriyle birlikte kaldırır, YouTube indirmelerini ve fanları yönetir, 56 küçük araçlık bir araç kutusu sunar. Arşiv, dönüştürme ve tarama işlemleri Mac’inde yapılır; hiçbir şey yüklenmez.

| Araç | Ne yapar |
|---|---|
| [**Menü çubuğu**](#menü-çubuğu) | Hangi simgelerin görünür, gizli veya sürekli gizli kalacağını seç. Gizlileri çubukta, panelde veya aramalı listede aç. |
| [**Arşivler**](#arşivler) | Arşivleri aç, önizle, test et ve çıkart. ZIP, 7z ve TAR oluştur; ZIP ve 7z’yi AES-256 ile şifrele. |
| [**Dönüştürücü**](#dosya-dönüştürme) | Dosyaları sürüklerken Option’a bas ve bir biçimin üzerine bırak. Görüntü, PDF, belge, tablo, video, ses ve altyazı. |
| [**Disk alanı**](#disk-alanı-ve-temizlik) | Bir diski veya klasörü tara, sonuçlarda liste ya da sütunlarla gezin; eski önbellek, günlük ve kurulum dosyalarını temizle. |
| [**Kopyalar ve kaldırma**](#kopya-dosyalar-ve-uygulama-kaldırma) | İçeriği birebir aynı dosyaları bul. Bir uygulamayı Kitaplık’ta bıraktığı verilerle birlikte kaldır. |
| [**İndirmeler**](#video-ve-müzik-indirme) | Bir YouTube videosunu veya bütün bir oynatma listesini video, MP3 ya da M4A olarak kaydet. |
| [**Araç kutusu**](#araç-kutusu) | 56 küçük araç: zamanlayıcılar, pano geçmişi, pencere düzeni, ekran kaydı, metin tanıma, sağlama toplamı, sunum modu ve daha fazlası. |
| [**Sıcaklık ve fan**](#sıcaklık-ve-fan) | Sıcaklıklar ve fan hızı menü çubuğunda. Fanları elle ya da kurallarla yönet; uyarı, kayıt dosyası ve donanım tanılaması. |

## GitHub’dan kurulum

BStoeq için **Apple Silicon işlemcili bir Mac ve macOS 27.0 veya üstü** gerekir. İşlemcini ve macOS sürümünü **Apple menüsü → Bu Mac Hakkında** bölümünde görebilirsin.

Her sürümde aynı uygulama üç biçimde sunulur. Birini seç; hiçbiri için Xcode veya Homebrew gerekmez.

| Dosya | Nasıl kurulur |
|---|---|
| [**BStoeq-macOS.dmg**](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.dmg) | Aç ve **BStoeq**’i yanındaki **Applications** (Uygulamalar) klasörüne sürükle. |
| [**BStoeq-macOS.pkg**](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.pkg) | Çift tıkla ve yükleyicideki adımları izle. Yönetici parolası ister. |
| [**BStoeq-macOS.zip**](https://github.com/BSARPEL/BStoeq/releases/latest/download/BStoeq-macOS.zip) | Finder’da aç ve **BStoeq.app** dosyasını **Uygulamalar** klasörüne taşı. |

1. Güncelleme yapıyorsan önce menü çubuğundan BStoeq’ten çık.
2. İndirdiğin dosyayı açmadan önce Terminal’de denetleyebilirsin, örneğin `shasum -a 256 ~/Downloads/BStoeq-macOS.dmg`; çıkan değeri sürüm sayfasındaki SHA-256 ile karşılaştır. [Sürüm ve doğrulama özeti](https://github.com/BSARPEL/BStoeq/releases/latest)
3. BStoeq’i **Uygulamalar** klasöründen aç.

> [!NOTE]
> Bu paket yerel (*ad hoc*) imzalıdır ve Apple noter onayı taşımaz. İlk açılışta yalnızca geliştiricinin doğrulanamadığı uyarısı çıkarsa, kaynağa güveniyor ve SHA-256 özetini doğruladıysan **Sistem Ayarları → Gizlilik ve Güvenlik → Yine de Aç** seçeneğini kullanabilirsin. [Apple’ın ilk açılış kılavuzu](https://support.apple.com/tr-tr/102445)

**İndirme araçlarını da birlikte kurmak, BStoeq’i kaynaktan derlemek veya kurucu paketi oluşturmak için** [kurulum kılavuzuna](docs/INSTALL.tr.md) bak.

> [!NOTE]
> [Araç kutusu](#araç-kutusu) ve [sıcaklık sayfası](#sıcaklık-ve-fan) 2.3.1 sürümünden daha yenidir. Sonraki sürümü beklemeden kullanmak için `./scripts/install.sh` ile kaynaktan kur; ayrıntılar [kurulum kılavuzunda](docs/INSTALL.tr.md#otomatik-kurulum).

## Menü çubuğu

**Ayarlar → Menü çubuğu** bölümünde hangi uygulama simgelerinin görünür, gizli veya sürekli gizli kalacağını seç. Gizli öğeleri menü çubuğunda, alt panelde veya aramalı listede açabilirsin. Başka uygulamaların simgelerini sürükleyerek sıralamak veya panelden menülerini açmak istiyorsan **Sistem Ayarları → Gizlilik ve Güvenlik → Erişilebilirlik** bölümünde **BStoeq**’i etkinleştir.

### Klavye kısayolları

`⌥⌘B` gizli simgeleri gösterir veya gizler. `⌥⌘K` ayarları açıp uygulama aramasına geçer. Bu iki tuş birleşimini **Ayarlar → Kısayollar** bölümünden değiştirebilirsin. Menü çubuğunda bir simgeyi bulamadığında `⌥⌘0` tüm simgeleri geri getirir.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/shortcut-settings-tr-dark.png">
  <img src="docs/images/shortcut-settings-tr-light.png" alt="BStoeq ayarlarındaki Kısayollar sayfası: varsayılan kısayollar ve tüm simgeleri geri getiren kısayol." width="100%">
</picture>

## Arşivler

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/archive-workspace-tr-dark.png">
  <img src="docs/images/archive-workspace-tr-light.png" alt="BStoeq arşiv yöneticisinde örnek bir ZIP dosyası açık. Araç çubuğu, klasörler ve dosyaların sıkıştırılmış boyutları görünüyor." width="100%">
</picture>

**Arşivler** penceresinde bir arşivi aç veya pencereye sürükle. Dosyaları ada göre ara, önizle, bütünlüğünü test et veya seçtiklerini yeni bir klasöre çıkart. Yeni arşiv oluştururken dosyaları ya da klasörleri seçip biçim ve sıkıştırma düzeyini ayarlayabilirsin.

- Birlikte gelen **7-Zip** motoruyla ZIP, 7z, TAR, TAR.GZ, TAR.BZ2 ve TAR.XZ oluşturulabilir. RAR4 ve RAR5 dosyaları açılabilir ve çıkartılabilir.
- ZIP ve 7z arşivlerinde AES-256 şifreleme ve çok parçalı çıktı desteklenir. Çok parçalı bir arşivi okumak için parçaları aynı klasöre koyup `.001` dosyasını aç.
- Şifresiz, tek parçalı ZIP, 7z ve TAR arşivlerine dosya ekleyebilir, arşiv içindeki dosyaları silebilir veya yeniden adlandırabilirsin. Düzenleme tamamlanınca özgün arşiv `.backup` olarak saklanır. Başka bir arşivin içinden açılan arşiv, Finder’da kilitli arşiv ve sabit bağlantı ya da macOS öznitelikleri içeren TAR açılabilir, ama düzenlenemez.
- RAR oluşturmak veya onarmak istiyorsan RARLAB’ın ayrı lisanslanan `rar` aracını edin ve arşiv ayarlarında seç. Artık açılmayan hasarlı bir RAR’ı onarmak için arşiv penceresindeki dosya listesinde ona sağ tıklayıp **RAR arşivini onar…** seçeneğini kullan. [RARLAB lisans koşulları](https://www.rarlab.com/license.htm)

Çıkartma yeni bir klasörde tamamlanır. İndirdiğin bir arşivden çıkan dosyalar indirilmiş olarak işaretli kalır; böylece macOS içindeki bir uygulamayı ilk açılıştan önce yine denetler. Dışarıya yazabilecek yollar, çakışan dosya adları, sabit bağlantılar ve arşivin dışına çıkan bağlantılar hata olarak bildirilir. Aynı arşivdeki bir öğeyi gösteren bağlantı, bağlantı olarak kalır; oluşturduğun ZIP, 7z ve TAR arşivleri de bu bağlantıları korur. Arşiv penceresinde **⌘O** açar, **⌘N** yeni arşiv oluşturur, **⌘E** çıkartır ve **⌘T** bütünlüğü test eder. Finder’da bir arşive sağ tıklayarak **Servisler** menüsünden açma, çıkartma ve test işlemlerine ulaşabilirsin.

## Dosya dönüştürme

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/converter-ring-tr-dark.png">
  <img src="docs/images/converter-ring-tr-light.png" alt="Üç HEIC fotoğraf sürüklenirken imleçte açılan dönüştürme halkası: JPG seçili, çevresinde PNG, PDF, Birleştir, Yarı boyut, Sıkıştır ve Diğerleri dilimleri var." width="520">
</picture>

Finder’da dosyaları sürüklemeye başladıktan sonra **Option** tuşuna bas: imlecin yanında biçimlerden oluşan bir halka açılır. Dosyaları bir dilime bırak, dönüştürülen kopyalar özgün dosyaların yanına kaydedilir. Halkanın diğer yüzüne geçmek için kaydır ya da **Diğerleri**’nin üzerinde bekle; orada başka biçimler ve araçlar var: fotoğraflar için arka planı silme, metin tanıma (OCR), WebP, AVIF ve TIFF. Vazgeçmek için ortaya bırak. Halkayı kapatabilir, Option yerine Shift seçebilir ya da her uygulamadan sürüklemeye izin verebilirsin: **Ayarlar → Dönüştürücü**. Durum simgesinin menüsünde de **Sürüklerken dönüştür** seçeneği var.

**Dönüştürücü** sayfası dosyaları sürükleyip bırakarak ya da **Dosya seç…** ile alır, onlara uyan bütün hedefleri listeler ve süren ve son dönüştürmeleri gösterir. Bir dönüştürme geri alınabilir: sonuçları değiştirmediğin sürece Çöp Sepeti’ne taşınır. Finder’da dosyalara sağ tıklayıp **Servisler → BStoeq ile Dönüştür…** seçeneğiyle onları bu sayfada açabilirsin. **İzlenen klasörler**, bir klasöre gelen her yeni dosyayı dönüştürür; sonuçlar klasörün içindeki “Dönüştürülenler” klasörüne kaydedilir.

- **Görüntüler:** JPG, PNG, HEIC, AVIF, TIFF, GIF, BMP, JPEG 2000, ICO ve ICNS, ayrıca PDF. WebP için `cwebp` gerekir (`brew install webp`).
- **PDF:** sayfaları görüntüye veya metne çevirme, bölme, birleştirme (yer imleri, iç bağlantılar ve doldurulmuş formlar korunur), sıkıştırma ve taranmış belgeler için OCR. PDF metne veya Word’e çevrilirken metin katmanı olmayan sayfalar da OCR ile okunur.
- **Belgeler:** Word, RTF, ODT, HTML, Markdown ve metin dosyalarından PDF, DOCX, RTF, ODT, HTML veya TXT. Word belgelerinde yalnızca biçimli metin taşınır; resimler, tablolar, dipnotlar, üst ve alt bilgiler aktarılmaz. HTML sayfalarındaki ve RTFD belgelerindeki resimler yalnızca PDF sonuçlarına geçer.
- **Tablolar ve veri:** CSV, TSV, XLSX, JSON ve özellik listeleri. Excel dosyalarındaki tarihler tarih olarak çıkar.
- **Video ve ses:** ek yazılım olmadan MP4, MOV, GIF, M4A, ALAC, WAV, AIFF, FLAC ve iPhone zil sesi. MP3, Opus, WebM ve MKV için `ffmpeg` gerekir. iPhone’un HDR videoları H.264’e standart aralıkta, HEVC’ye HDR olarak dönüştürülür.
- **Altyazılar:** SRT ve WebVTT.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/converter-page-tr-dark.png">
  <img src="docs/images/converter-page-tr-light.png" alt="BStoeq ayarlarındaki Dönüştürücü sayfası: bırakma alanı, tek PDF’te birleştirilmek üzere bekleyen iki dosya ve gösterme ve geri alma düğmeleriyle son dönüştürmeler." width="100%">
</picture>

Hiçbir şey yüklenmez ve var olan bir dosyanın üzerine asla yazılmaz: adı alınmış bir sonuç numara alır. **Biçim dönüştürmelerinden sonra özgün dosyayı Çöp Sepeti’ne taşı** seçeneğini açmadıkça özgün dosyalar yerinde kalır. Bu seçenek açıkken de, örneğin resimler aktarılmadığı için sonucu eksik olan bir özgün dosya yerinde bırakılır.

## Disk alanı ve temizlik

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/disk-columns-tr-dark.png">
  <img src="docs/images/disk-columns-tr-light.png" alt="Sütun görünümünde Disk alanı sayfası: örnek bir klasör, içindeki projeler ve bir projenin dosyaları yan yana; 1 GB ve üzeri boyutlar turuncu, bir dosya seçili." width="100%">
</picture>

**Ayarlar → Disk alanı** altında bir disk, ev klasörü veya seçtiğin bir klasörü tara. Sonuçlar diskte kapladıkları alana göre sıralanır. Klasörlere girerek alanı hangi dosyaların kullandığını görebilirsin. Sonuçların üstündeki düğmeler **liste** ve **sütunlar** arasında geçiş yapar. Sütunlarda yol üzerindeki her klasör ekranda kalır; geri dönmeden komşu bir klasörü açabilir veya bir klasörü işaretleyebilirsin. 1 GB ve üzeri boyutlar turuncu, 10 GB ve üzeri kırmızı görünür.

**Ayarlar → Temizlik** taramayı dosya türüne ve konuma göre yürütür.

- Kullanıcı ve uygulama kapsayıcılarındaki önbellekler, tanınan Chromium ve Electron önbellekleri.
- Arşivlenmiş günlükler, eski tanılama raporları, Xcode ara dosyaları ve npm, pip, Gradle önbelleklerinin desteklenen bölümleri.
- İndirilenler klasöründeki eski `.dmg`, `.pkg`, `.mpkg` ve `.xip` dosyaları.
- `/Applications` ve `~/Applications` içindeki, macOS’un kaydettiği son kullanım tarihi seçilen eşikten eski olan uygulamalar. Varsayılan eşik **180 gün** olup **30** ve **90 gün** de seçilebilir.

En az 30 gündür değişmeyen ve macOS’ta daha yeni bir erişim kaydı bulunmayan dosyalar listelenir. macOS her okumayı kaydetmediği için hâlâ okunan bir dosya da listede yer alabilir. Açık bir uygulamanın paket kimliğini veya adını taşıyan klasörler listelenmez. Uygulamalarda tarih kaydı eksikse paketi Finder’da inceleyebilirsin. Çalışan uygulamalar, Apple uygulamaları ve yakın zamanda güncellenen paketler taşıma adaylarından çıkarılır.

Tarama sonunda neyin taşınacağını sen seçersin. BStoeq seçilenleri yeniden denetler ve onayladıklarını **Çöp Sepeti’ne** taşır. Uygulama temizliği seçilen `.app` paketini kapsar. Öğeleri sepetten geri alabilirsin. Alan sepet boşaltıldığında açılır. Disk taraması okunamayan klasörler bildirirse erişebildiğin bir klasörü seçebilirsin. Korumalı konumları da taramak istiyorsan **Sistem Ayarları → Gizlilik ve Güvenlik → Tam Disk Erişimi** bölümünde BStoeq’e izin verip taramayı tekrarla.

## Kopya dosyalar ve uygulama kaldırma

**Ayarlar → Kopya dosyalar** altında ev klasörünü, İndirilenler’i veya seçtiğin bir klasörü tara. BStoeq önce aynı boyuttaki dosyaları bulur, ardından içeriklerini SHA-256 özetiyle karşılaştırır. Yalnızca içeriği birebir aynı olan dosyalar aynı grupta gösterilir. Adı veya tarihi farklı olan kopyalar da bulunur. Karşılaştırılacak en küçük dosya boyutunu taramadan önce seçebilirsin. Varsayılan değer **1 MB**’tır. Daha küçük dosyaların sayısı sonuçla birlikte gösterilir.

- Gizli öğeler, `~/Library` klasörü ve uygulama ya da fotoğraf arşivi gibi paketler taranmaz. Yalnızca bulutta duran dosyalar indirilmez ve karşılaştırılmaz; sayıları sonuçla birlikte gösterilir. macOS’a ait klasörler taranmaz.
- Sembolik bağlantılar izlenmez. Aynı dosyanın sabit bağlantıları (*hard link*) kopya sayılmaz. Açılabilecek alan hesabına, yerinde kalan bir dosyayla aynı alanı paylaşan kopyalar katılmaz. Finder’daki **Çoğalt** komutu böyle kopyalar oluşturur.
- Her grupta en az bir dosya işaretsiz kalır. **Her grupta en eskisini tut, diğerlerini seç** bağlantısı her gruptaki en eski dosya dışındakileri işaretler.
- Taşımadan önce hem seçilen dosya hem de yerinde kalacak kopya yeniden denetlenir. Taramadan sonra değişen dosyalar atlanır.

**Ayarlar → Uygulama kaldır** bölümü `/Applications` ve `~/Applications` içindeki üçüncü taraf uygulamaları listeler. **İncele** düğmesi uygulamanın boyutunu ölçer ve `~/Library` altında uygulamanın paket kimliğiyle birebir eşleşen verileri arar. Bunlar uygulama verileri, önbellek, tercihler, kayıtlı pencere durumu, web verileri, günlükler, korumalı alan kapsayıcısı ve başlangıç öğesidir. Kimlikle eşleşenler işaretli gelir. Uygulamanın uzantılarına ve kimliğini taşıyan uygulama gruplarına ait klasörler **Uzantı ya da grup**, yalnızca uygulamanın adıyla eşleşen klasörler **Ada göre** etiketiyle ve işaretsiz gösterilir.

Apple uygulamaları ve BStoeq listelenmez. Açık bir uygulama kaldırılmaz. Aynı kimliği kullanan başka bir kopya kuruluysa ortak verileri yerinde kalır. **Kaldır…** onayından sonra uygulama ve seçtiğin veriler **Çöp Sepeti’ne** taşınır. App Store’dan veya bir yükleyiciyle kurulan uygulamalarda taşıma işini Finder üstlenir ve macOS yönetici onayı isteyebilir. Uygulama taşınamazsa verilerine dokunulmaz. Taşınamayan veya **Durdur** düğmesine bastığın için sıra gelmeyen veriler listede kalır; yeniden deneyebilirsin.

## Video ve müzik indirme

**Ayarlar → İndirmeler** bölümüne bir YouTube videosu veya oynatma listesi bağlantısı yapıştır. Video için çözünürlüğü, ses için MP3 veya M4A biçimini ve kayıt klasörünü seçebilirsin. İndirmeler yerel `yt-dlp` aracını, ses dönüştürme ve akış birleştirme işlemleri `ffmpeg` aracını kullanır. Otomatik kurulum her ikisini de yükler. Elle kurulum yaptıysan ve Homebrew kullanıyorsan araçları şu komutla ekleyebilirsin.

```sh
brew install yt-dlp ffmpeg
```

Yalnızca kaydetmeye hakkın olanı indir: kendi videoların, serbest lisanslı olanlar ya da izin aldıkların. İndirdiğin sitenin koşulları geçerlidir.

Kurulumdan sonra **Ayarlar → İndirmeler → Yeniden denetle** düğmesine bas. Yalnızca `yt-dlp` kuruluysa uygulama, ses ve görüntüsü birleştirilmiş videoları veya hazır ses dosyalarını indirebilir. MP3 dönüşümü ve ayrı ses ile görüntü akışlarını birleştirmek için `ffmpeg` gerekir.

## Araç kutusu

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/toolbox-tr-dark.png">
  <img src="docs/images/toolbox-tr-light.png" alt="Araç kutusu sayfası: arama alanı, sık kullanılan dört araç, ekran görüntüsü ve kaydı, ses kaydı ve web sayfası görüntüsü kartları; altında ilk üretkenlik araçları." width="100%">
</picture>

**Ayarlar → Araç kutusu** 56 küçük aracı bir sayfada toplar; hepsi, BStoeq simgesine sağ tıklayınca açılan menüde de vardır. Karta tıklamak aracı açar, çalıştırır veya sayfasına götürür. Yıldız, sık kullandıklarını en üstte tutar. BStoeq simgesinin yanında süren zamanlayıcı, işlemci yükü, bellek, ağ hızı veya bir dünya saati gösterilebilir.

- **Kayıt:** alan, pencere veya ekran görüntüsü; alan, pencere, ekran veya ses kaydı; bir web sayfasının tamamını resim ya da PDF olarak alma.
- **Üretkenlik:** alarm, dünya saati, kronometre, masaüstünü göster, metin dönüştür, metin tanı, mola zamanı, pano geçmişi, pencereye odaklan, rahatsız etme, sunum modu, tarihe geri sayım, toplu aç, uyku zamanlayıcısı, zamanlayıcı.
- **Günlük işler:** kısayollu ve kenara yapışan pencere yöneticisi, birim ve döviz çevirici, barkod oluşturma ve okuma, uyumasın, gizli dosyalar; arşiv, kopya dosya ve uygulama kaldırma sayfalarına geçiş.
- **Gizlilik:** diskleri çıkar, dosya şifrele, ekranı kilitle, masaüstünü gizle, mikrofonu kapat, sağlama toplamı.
- **Medya:** videodan GIF, kamerayla fotoğraf ve video; indirme ve dönüştürme sayfalarına geçiş.
- **Sistem:** sistem izleyici, ağ kullanımı, belleği boşalt, enerji tasarrufu, uçak modu, ekran çözünürlüğü; sıcaklık ve temizlik sayfalarına geçiş.

Bazı sınırlar macOS’tan gelir. **Rahatsız etme**, Kestirmeler uygulamasında biri Odak’ı açan, diğeri kapatan iki kestirme ister. **Gizli dosyalar** Finder’ı yeniden başlatır. **Belleği boşalt** ve **Enerji tasarrufu** yönetici parolası sorar. Pano geçmişi sen açana kadar kapalıdır, Mac’inde kalır ve parola yöneticilerinin gizli olarak işaretlediği metinleri almaz.

## Sıcaklık ve fan

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/climate-tr-dark.png">
  <img src="docs/images/climate-tr-light.png" alt="Örnek değerlerle Sıcaklık ve fan sayfası: işlemci ortalaması, en sıcak çekirdek ve grafik, iki fanın hızı, Sistem, Elle ve Otomatik seçimi ve ilk kurallar." width="100%">
</picture>

**Ayarlar → Sıcaklık ve fan** işlemci, grafik, disk, pil ve diğer algılayıcıları en yüksek değerleriyle, fanları da hızlarıyla gösterir. İzlemek için izin gerekmez.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/climate-menu-tr-dark.png">
  <img src="docs/images/climate-menu-tr-light.png" alt="Menü çubuğundaki simge ve açılan menüsü: üstte iki sıcaklık, altta fan hızı; menüde fan denetimi, iki fan ve gruplara ayrılmış sıcaklıklar." width="300" align="right">
</picture>

En önemli değerler menü çubuğunda ayrı bir simgede de durur: üstte en sıcak algılayıcı ve işlemci ortalaması, altta fan hızı. Tıklayınca fan denetimi, bütün fanlar ve gruplara ayrılmış bütün sıcaklıklar açılır. Simgede ne görüneceğini **Seçenekler** bölümünde seçer ya da simgeyi oradan kapatırsın.

Fan hızını değiştirmek için bir kez **Kur…** düğmesine bas. macOS buna yalnızca yönetici yetkisiyle çalışan bir programda izin verdiği için BStoeq küçük bir yardımcı program kurar ve macOS parolanı sorar. O zamana kadar BStoeq yalnızca ölçer. Sonra fanları kimin yöneteceğini sayfada ya da menüde seçersin:

- **Sistem** fanları macOS’a bırakır.
- **Elle** bütün fanlar için bir hız ya da her fan için ayrı hız belirler.
- **Otomatik** kurallarını uygular ve hazır gelir. İşlemci ortalaması 45 °C olunca %25’ten başlayıp 80 °C’de %100’e çıkan sekiz kuralı vardır. Bir kural tek bir algılayıcıyı ya da en sıcak çekirdeği de izleyebilir; dizüstünde güç bağlıyken ve pildeyken ayrı kurallar geçerlidir. Menü çubuğundaki ● işareti, fanları BStoeq’in yönettiğini gösterir.

**Seçenekler** bölümünde Elle yerine **Tam hız**, kademeli kurallar yerine de fanları doğrudan tam hıza çıkaran kurallar sunulabilir.

Yüzdeler fanın en düşük hızından en yüksek hızına doğru sayılır. Bu yüzden fanlar BStoeq’teyken, macOS onları durduracak olsa bile hep döner. Daha sık dursunlar istersen **Sistem**’i seç ya da eşiği en düşük kuralları sil.

Bu Mac’lerde fanları başka bir program tuttuğu sürece macOS ısınmaya tepki vermez. Bu yüzden yardımcı programın kendi kuralları vardır: yalnızca fanın kaldırabildiği hızları kabul eder, işlemci ya da grafik ortalaması 95 °C’ye ulaşınca tam hıza çıkar; BStoeq kapanınca, takılınca ve Mac uyumadan önce fanları macOS’a geri verir. Yalnızca onu kuran BStoeq kopyasının sözünü dinler. İndirilen paketi güncelledikten sonra sayfa, yardımcı programı yeniden kurmanı ister. Aynı anda tek bir fan programı kullan; fanları başka biri tutuyorsa BStoeq bunu söyler ve bekler.

Aynı sayfa ekranda ve kendi e-posta hesabın üzerinden **uyarı** verir, **CSV kaydı** tutar ve **tanılama** gösterir: pil sağlığı, son kapanış, düzgün çalışmayan algılayıcı ve fanlar. BStoeq’i silmeden önce **Seçenekler → Kaldır…** ile yardımcı programı kaldır.

## İzinler

**Ayarlar → İzinler** sayfası BStoeq’in kullandığı macOS izinlerini ve her birinin durumunu gösterir. İzinlerin hepsi isteğe bağlıdır. Simgeleri gizlemek için hiçbiri gerekmez.

- **Oturum açıldığında başlat:** BStoeq, Uygulamalar klasöründen ilk açıldığında kendini oturum açma öğelerine ekler; böylece her yeniden başlatmadan sonra menü çubuğunda olur. Sayfa bunun açık olup olmadığını gösterir ve açıp kapatmanı sağlar; ayrıca **Sistem Ayarları → Genel → Oturum Açma Öğeleri ve Genişletmeler**’de de görünür. Kapatırsan BStoeq onu kendiliğinden yeniden açmaz.
- **Erişilebilirlik** ve **Tam Disk Erişimi** durumu kendiliğinden okunur. Sistem Ayarları’ndan döndüğünde sayfa yenilenir.
- **Masaüstü**, **Belgeler** ve **İndirilenler** klasörleri için **Denetle** düğmesine bas. macOS o klasörü daha önce sormadıysa izin penceresini gösterir. Tam Disk Erişimi verildiğinde bu klasörler de verilmiş sayılır.
- **Uygulama Yönetimi** izninin durumunu macOS bildirmez. Sayfadaki düğme ilgili Sistem Ayarları bölümünü açar.
- **Ekran kaydı**, **kamera** ve **mikrofon** yalnızca bunları kullanan araçlar için gerekir. macOS ilk kullanımda sorar. Aynı şekilde uçak modu **Bluetooth**, uyku zamanlayıcısı Mac’i kapatacaksa **Otomasyon**, pano geçmişi de **Diğer Uygulamalardan Yapıştır** izni isteyebilir. Pencere yöneticisi **Erişilebilirlik** iznini kullanır.

BStoeq yalnızca senin istediğin işler için internete çıkar: indirmeler ve araçları, görüntüsünü aldığın sayfa, Avrupa Merkez Bankası’nın döviz kurları ve e-posta hesabınla gönderilen uyarılar.

## Proje ve bileşenler

SwiftUI ve AppKit arayüzü, SwiftPM hedefleri ve gömülü arşiv motorunun dağıtım dosyaları bu projede bulunur. Geliştirme ve test adımları ile paketlenen üçüncü taraf bileşenlerin kaynakları ayrı belgelerde açıklanır. [Katkı kılavuzu](CONTRIBUTING.md) · [Üçüncü taraf bildirimleri](THIRD_PARTY_NOTICES.md)

BStoeq bağımsız bir projedir. Apple, YouTube ya da burada adı geçen diğer yazılımların yapımcılarıyla bağlantılı değildir ve onlar tarafından onaylanmamıştır; adlar sahiplerinin markalarıdır.
