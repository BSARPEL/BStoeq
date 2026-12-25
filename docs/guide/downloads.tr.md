# Video ve müzik indirme

[← Kullanım kılavuzu](../GUIDE.tr.md) · [English](downloads.md) / **Türkçe**

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-downloads-tr-dark.webp">
    <img src="../images/guide-downloads-tr-light.webp" alt="İndirmeler sayfası: bağlantı, kalitesiyle birlikte video ya da müzik seçimi, kayıt klasörü ve dört örnek indirme; biri iniyor, biri dönüştürülüyor, ikisi tamamlandı." width="100%">
  </picture>
</p>

**Ayarlar → İndirmeler** bölümüne bir YouTube videosu veya oynatma listesi bağlantısı yapıştır. Video için çözünürlüğü, ses için MP3 veya M4A biçimini ve kayıt klasörünü seçebilirsin. İndirmeler yerel `yt-dlp` aracını, ses dönüştürme ve akış birleştirme işlemleri `ffmpeg` aracını kullanır. [Otomatik kurulum](../INSTALL.tr.md#otomatik-kurulum) her ikisini de yükler. Elle kurulum yaptıysan ve Homebrew kullanıyorsan araçları şu komutla ekleyebilirsin.

```sh
brew install yt-dlp ffmpeg
```

Kurulumdan sonra **Ayarlar → İndirmeler → Yeniden denetle** düğmesine bas. Yalnızca `yt-dlp` kuruluysa BStoeq, sesi ve görüntüsü zaten birleşik olan videoları veya hazır ses dosyalarını indirebilir. MP3’e dönüştürmek ve ayrı ses ve görüntü akışlarını birleştirmek için `ffmpeg` gerekir.

Yalnızca kaydetmeye hakkın olanı indir: kendi videoların, serbest lisanslı olanlar ya da izin aldıkların. İndirdiğin sitenin koşulları geçerlidir.

Sonraki sayfa: [Araç kutusu](toolbox.tr.md)
