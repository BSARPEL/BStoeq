# Disk alanı ve temizlik

[← Kullanım kılavuzu](../GUIDE.tr.md) · [English](disk-space-and-cleanup.md) / **Türkçe**

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-disk-tr-dark.webp">
    <img src="../images/guide-disk-tr-light.webp" alt="Sütun görünümünde Disk alanı sayfası: örnek bir klasör, içindeki projeler ve bir projenin dosyaları yan yana; 1 GB ve üzeri boyutlar turuncu, 10 GB ve üzeri kırmızı, bir dosya seçili." width="100%">
  </picture>
</p>

**Ayarlar → Disk alanı** altında bir diski, ev klasörünü veya seçtiğin bir klasörü tara. Sonuçlar diskte kapladıkları alana göre sıralanır. Klasörlere girerek alanı hangi dosyaların kullandığını görebilirsin. Sonuçların üstündeki düğmeler **liste** ve **sütunlar** arasında geçiş yapar. Sütunlarda yol üzerindeki her klasör ekranda kalır; geri dönmeden komşu bir klasörü açabilir veya bir klasörü işaretleyebilirsin. 1 GB ve üzeri boyutlar turuncu, 10 GB ve üzeri kırmızı görünür.

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-cleanup-tr-dark.webp">
    <img src="../images/guide-cleanup-tr-light.webp" alt="Örnek dosyaların taramasından sonra Temizlik sayfası: kullanıcı önbelleği, eski günlükler, disk görüntüleri ve yükleyiciler; sayıları ve boyutlarıyla." width="100%">
  </picture>
</p>

**Ayarlar → Temizlik** taramayı dosya türüne ve konuma göre yürütür.

- Kullanıcı ve uygulama kapsayıcılarındaki önbellekler, tanınan Chromium ve Electron önbellekleri.
- Arşivlenmiş günlükler, eski tanılama raporları, Xcode ara dosyaları ve npm, pip, Gradle önbelleklerinin desteklenen bölümleri.
- İndirilenler klasöründeki eski `.dmg`, `.pkg`, `.mpkg` ve `.xip` dosyaları.
- `/Applications` ve `~/Applications` içindeki, macOS’un kaydettiği son kullanım tarihi seçilen eşikten eski olan uygulamalar. Varsayılan eşik **180 gün** olup **30** ve **90 gün** de seçilebilir.

En az 30 gündür değişmeyen ve macOS’ta daha yeni bir erişim kaydı bulunmayan dosyalar listelenir. macOS her okumayı kaydetmediği için hâlâ okunan bir dosya da listede yer alabilir. Açık bir uygulamanın paket kimliğini veya adını taşıyan klasörler listelenmez. Uygulamalarda tarih kaydı eksikse paketi Finder’da inceleyebilirsin. Çalışan uygulamalar, Apple uygulamaları ve yakın zamanda güncellenen paketler taşıma adaylarından çıkarılır.

Tarama sonunda neyin taşınacağını sen seçersin. BStoeq seçilenleri yeniden denetler ve onayladıklarını **Çöp Sepeti’ne** taşır. Uygulama temizliği seçilen `.app` paketini kapsar. Öğeleri sepetten geri alabilirsin. Diskteki yer, Çöp Sepeti boşaltıldığında açılır. Disk taraması okunamayan klasörler bildirirse erişebildiğin bir klasörü seçebilirsin. Korumalı konumları da taramak istiyorsan **Sistem Ayarları → Gizlilik ve Güvenlik → Tam Disk Erişimi** bölümünde BStoeq’e izin verip taramayı tekrarla.

Sonraki sayfa: [Kopya dosyalar ve uygulama kaldırma](duplicates-and-uninstalling.tr.md)
