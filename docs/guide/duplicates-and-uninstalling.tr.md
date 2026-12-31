# Kopya dosyalar ve uygulama kaldırma

[← Kullanım kılavuzu](../GUIDE.tr.md) · [English](duplicates-and-uninstalling.md) / **Türkçe**

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-duplicates-tr-dark.webp">
    <img src="../images/guide-duplicates-tr-light.webp" alt="Kopya dosyalar sayfası: içeriği aynı olan üç dosya grubu; her grubun en eski dosyası kalıyor, kopyalar işaretli." width="100%">
  </picture>
</p>

**Ayarlar → Kopya dosyalar** altında ev klasörünü, İndirilenler’i veya seçtiğin bir klasörü tara. BStoeq önce aynı boyuttaki dosyaları bulur, ardından içeriklerini SHA-256 özetiyle karşılaştırır. Yalnızca içeriği birebir aynı olan dosyalar aynı grupta gösterilir. Adı veya tarihi farklı olan kopyalar da bulunur. Karşılaştırılacak en küçük dosya boyutunu taramadan önce seçebilirsin. Varsayılan değer **1 MB**’tır. Daha küçük dosyaların sayısı sonuçla birlikte gösterilir.

- Gizli öğeler, `~/Library` klasörü ve uygulama ya da fotoğraf arşivi gibi paketler taranmaz. Yalnızca bulutta duran dosyalar indirilmez ve karşılaştırılmaz; sayıları sonuçla birlikte gösterilir. macOS’a ait klasörler taranmaz. `~/Library` klasörünü, içindeki bir klasörü ya da macOS’a ait bir klasörü seçersen BStoeq onu taramaz ve bunu söyler. iCloud Drive ile Dropbox ya da Google Drive gibi bulut hizmetlerinin klasörleri bunun dışındadır: macOS onları `~/Library` içinde tutar, ama içlerindeki dosyalar senindir. Ev klasörünü taramak onlara ulaşmaz; taramak için birini seç.
- Sembolik bağlantılar izlenmez. Aynı dosyanın sabit bağlantıları (*hard link*) kopya sayılmaz. Açılabilecek alan hesabına, yerinde kalan bir dosyayla aynı alanı paylaşan kopyalar katılmaz. Finder’daki **Çoğalt** komutu böyle kopyalar oluşturur.
- Her grupta en az bir dosya işaretsiz kalır. **Her grupta en eskisini tut, diğerlerini seç** bağlantısı her gruptaki en eski dosya dışındakileri işaretler.
- Taşımadan önce hem seçilen dosya hem de yerinde kalacak kopya yeniden denetlenir. Taramadan sonra değişen dosyalar atlanır.

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-uninstall-tr-dark.webp">
    <img src="../images/guide-uninstall-tr-light.webp" alt="Örnek bir uygulama için Uygulama kaldır sayfası: uygulama ve kimliğiyle bulunan veriler işaretli, yalnızca adıyla eşleşen klasör işaretsiz." width="100%">
  </picture>
</p>

**Ayarlar → Uygulama kaldır** bölümü `/Applications` ve `~/Applications` içindeki üçüncü taraf uygulamaları listeler. **İncele** düğmesi uygulamanın boyutunu ölçer ve `~/Library` altında uygulamanın paket kimliğiyle birebir eşleşen verileri arar. Bunlar uygulama verileri, önbellek, tercihler, kayıtlı pencere durumu, web verileri, günlükler, korumalı alan verileri, uygulama betikleri ve başlangıç öğesidir. Kimlikle eşleşenler işaretli gelir. Uygulamanın uzantılarına ve kimliğini taşıyan uygulama gruplarına ait klasörler **Uzantı ya da grup**, yalnızca uygulamanın adıyla eşleşen klasörler **Ada göre** etiketiyle ve işaretsiz gösterilir.

Apple uygulamaları ve BStoeq listelenmez. Açık bir uygulama kaldırılmaz. Aynı kimliği kullanan başka bir kopya kuruluysa ortak verileri yerinde kalır. **Kaldır…** onayından sonra uygulama ve seçtiğin veriler **Çöp Sepeti’ne** taşınır. App Store’dan veya bir yükleyiciyle kurulan uygulamalarda taşıma işini Finder üstlenir ve macOS yönetici onayı isteyebilir. Uygulama taşınamazsa verilerine dokunulmaz. Taşınamayan veya **Durdur** düğmesine bastığın için sıra gelmeyen veriler listede kalır; yeniden deneyebilirsin.

Sonraki sayfa: [Video ve müzik indirme](downloads.tr.md)
