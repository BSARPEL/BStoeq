# Dosya dönüştürme

[← Kullanım kılavuzu](../GUIDE.tr.md) · [English](converting-files.md) / **Türkçe**

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-ring-tr-dark.webp">
    <img src="../images/guide-ring-tr-light.webp" alt="Üç HEIC fotoğraf sürüklenirken imleçte açılan dönüştürme halkası: JPG seçili, çevresinde PNG, PDF, Birleştir, Yarı boyut, Sıkıştır ve Diğerleri dilimleri var." width="100%">
  </picture>
</p>

Finder’da dosyaları sürüklemeye başladıktan sonra **Option** tuşuna bas: imlecin yanında biçimlerden oluşan bir halka açılır. Dosyaları bir dilime bırak, dönüştürülen kopyalar özgün dosyaların yanına ya da **Dönüştürücü** sayfasının çıktı ayarlarında **Kayıt klasörü** neresini gösteriyorsa oraya kaydedilir. Halkanın diğer yüzüne geçmek için kaydır ya da **Diğerleri**’nin üzerinde bekle; orada başka biçimler ve araçlar var: fotoğraflar için arka planı silme, metin tanıma (OCR), WebP, AVIF ve TIFF. Vazgeçmek için ortaya bırak. Halkayı kapatabilir, Option yerine Shift seçebilir ya da her uygulamadan sürüklemeye izin verebilirsin: **Ayarlar → Dönüştürücü**. BStoeq simgesine sağ tıklayınca açılan menüde de **Sürüklerken dönüştür** seçeneği var.

**Dönüştürücü** sayfasına dosyaları sürükleyip bırakabilir ya da **Dosya seç…** ile ekleyebilirsin. Sayfa, dosyalara uyan bütün hedefleri listeler; süren ve biten dönüştürmeleri gösterir. Bir dönüştürme geri alınabilir: sonuçlar, onları değiştirmediğin sürece Çöp Sepeti’ne taşınır. Finder’da dosyalara sağ tıklayıp **Servisler → BStoeq ile Dönüştür…** seçeneğiyle onları bu sayfada açabilirsin. **İzlenen klasörler**, bir klasöre gelen her yeni dosyayı dönüştürür; sonuçlar klasörün içindeki “Dönüştürülenler” klasörüne kaydedilir.

- **Görüntüler:** JPG, PNG, HEIC, AVIF, TIFF, GIF, BMP, JPEG 2000, ICO ve ICNS, ayrıca PDF. WebP için `cwebp` gerekir (`brew install webp`).
- **PDF:** sayfaları görüntüye veya metne çevirme, bölme, birleştirme (yer imleri, iç bağlantılar ve doldurulmuş formlar korunur), sıkıştırma ve taranmış belgeler için OCR. PDF metne veya Word’e çevrilirken metin katmanı olmayan sayfalar da OCR ile okunur.
- **Belgeler:** Word, RTF, ODT, HTML, Markdown ve metin dosyalarından PDF, DOCX, RTF, ODT, HTML veya TXT. Word belgelerinde yalnızca biçimli metin taşınır; resimler, tablolar, dipnotlar, üst ve alt bilgiler aktarılmaz. HTML sayfalarındaki ve RTFD belgelerindeki resimler yalnızca PDF sonuçlarına geçer.
- **Tablolar ve veri:** CSV, TSV, XLSX, JSON ve özellik listeleri. Excel dosyalarındaki tarihler tarih olarak çıkar.
- **Video ve ses:** ek yazılım olmadan MP4, MOV, GIF, M4A, ALAC, WAV, AIFF, FLAC ve iPhone zil sesi. MP3, Opus, WebM ve MKV için `ffmpeg` gerekir. iPhone’un HDR videoları H.264’e standart aralıkta, HEVC’ye HDR olarak dönüştürülür.
- **Altyazılar:** SRT ve WebVTT.

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-converter-tr-dark.webp">
    <img src="../images/guide-converter-tr-light.webp" alt="BStoeq ayarlarındaki Dönüştürücü sayfası: bırakma alanı, tek PDF’te birleştirilmek üzere bekleyen iki dosya ve gösterme ve geri alma düğmeleriyle son dönüştürmeler." width="100%">
  </picture>
</p>

Dosyaların hiçbir yere gönderilmez ve var olan bir dosyanın üzerine asla yazılmaz: aynı adda bir dosya varsa sonucun adına bir numara eklenir. **Biçim dönüştürmelerinden sonra özgün dosyayı Çöp Sepeti’ne taşı** seçeneğini açmadıkça özgün dosyalar yerinde kalır. Bu seçenek açıkken de, örneğin resimler aktarılmadığı için sonucu eksik olan bir özgün dosya yerinde bırakılır.

Sonraki sayfa: [Arşivler](archives.tr.md)
