# Arşivler

[← Kullanım kılavuzu](../GUIDE.tr.md) · [English](archives.md) / **Türkçe**

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-archives-tr-dark.webp">
    <img src="../images/guide-archives-tr-light.webp" alt="BStoeq arşiv yöneticisinde örnek bir ZIP dosyası açık. Araç çubuğu, klasörler ve dosyaların sıkıştırılmış boyutları görünüyor." width="100%">
  </picture>
</p>

Arşiv yöneticisini **Ayarlar → Arşivler** ile ya da BStoeq simgesine sağ tıklayınca açılan menüdeki **Arşiv yöneticisini aç…** ile açarsın. Penceresinde bir arşiv aç veya arşivi pencereye sürükle. Dosyaları ada göre ara, önizle, bütünlüğünü test et veya seçtiklerini yeni bir klasöre çıkart. Yeni arşiv oluştururken dosyaları ya da klasörleri seçip biçim ve sıkıştırma düzeyini ayarlayabilirsin.

- Birlikte gelen **7-Zip** motoruyla ZIP, 7z, TAR, TAR.GZ, TAR.BZ2 ve TAR.XZ oluşturulabilir. RAR4 ve RAR5 dosyaları açılabilir ve çıkartılabilir.
- ZIP ve 7z arşivlerinde AES-256 şifreleme ve çok parçalı çıktı desteklenir. Çok parçalı bir arşivi okumak için parçaları aynı klasöre koyup `.001` dosyasını aç.
- Şifresiz, tek parçalı ZIP, 7z ve TAR arşivlerine dosya ekleyebilir, arşiv içindeki dosyaları silebilir veya yeniden adlandırabilirsin. Düzenleme tamamlanınca özgün arşiv `.backup` olarak saklanır. Başka bir arşivin içinden açılan arşiv, Finder’da kilitli arşiv ve sabit bağlantı ya da macOS öznitelikleri içeren TAR açılabilir, ama düzenlenemez.
- RAR oluşturmak veya onarmak istiyorsan RARLAB’ın ayrı lisanslanan `rar` aracını edin ve arşiv ayarlarında seç. Artık açılmayan hasarlı bir RAR’ı onarmak için arşiv penceresindeki dosya listesinde ona sağ tıklayıp **RAR arşivini onar…** seçeneğini kullan. [RARLAB lisans koşulları](https://www.rarlab.com/license.htm)

Çıkartma yeni bir klasörde tamamlanır. İndirdiğin bir arşivden çıkan dosyalar indirilmiş olarak işaretli kalır; böylece macOS, arşivden çıkan bir uygulamayı ilk açılıştan önce yine denetler. Yeni klasörün dışına yazabilecek yollar, çakışan dosya adları, sabit bağlantılar ve arşivin dışına çıkan bağlantılar hata olarak bildirilir. Aynı arşivdeki bir öğeyi gösteren bağlantı, bağlantı olarak kalır; oluşturduğun ZIP, 7z ve TAR arşivleri de bu bağlantıları korur. Arşiv penceresinde **⌘O** açar, **⌘N** yeni arşiv oluşturur, **⌘E** çıkartır ve **⌘T** bütünlüğü test eder. Finder’da bir arşive sağ tıklayarak **Servisler** menüsünden açma, çıkartma ve test işlemlerine ulaşabilirsin.

Sonraki sayfa: [Disk alanı ve temizlik](disk-space-and-cleanup.tr.md)
