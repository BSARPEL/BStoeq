# Sıcaklık ve fan

[← Kullanım kılavuzu](../GUIDE.tr.md) · [English](temperature-and-fans.md) / **Türkçe**

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-climate-tr-dark.webp">
    <img src="../images/guide-climate-tr-light.webp" alt="Örnek değerlerle Sıcaklık ve fan sayfası: işlemci ortalaması, en sıcak çekirdek ve grafik, iki fanın hızı, Sistem, Elle ve Otomatik seçimi ve ilk kurallar." width="100%">
  </picture>
</p>

**Ayarlar → Sıcaklık ve fan** işlemci, grafik, disk, pil ve diğer algılayıcıları en yüksek değerleriyle, fanları da hızlarıyla gösterir. İzlemek için izin gerekmez.

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-fanmenu-tr-dark.webp">
    <img src="../images/guide-fanmenu-tr-light.webp" alt="Menü çubuğundaki simge ve açılan menüsü: üstte iki sıcaklık, altta fan hızı; menüde fan denetimi, iki fan ve gruplara ayrılmış sıcaklıklar." width="100%">
  </picture>
</p>

En önemli değerler menü çubuğunda ayrı bir simgede de durur: üstte en sıcak algılayıcı ve işlemci ortalaması, altta fan hızı. Tıklayınca fan denetimi, bütün fanlar ve gruplara ayrılmış bütün sıcaklıklar açılır. Simgede ne görüneceğini **Seçenekler** bölümünde seçer ya da simgeyi oradan kapatırsın.

Fan hızını değiştirmek için bir kez **Kur…** düğmesine bas. macOS fan hızını yalnızca yönetici yetkisiyle çalışan bir programa açtığı için BStoeq küçük bir yardımcı program kurar ve macOS parolanı sorar. O zamana kadar BStoeq yalnızca ölçer. Sonra fanları kimin yöneteceğini sayfada ya da menüde seçersin:

- **Sistem** fanları macOS’a bırakır.
- **Elle** bütün fanlar için bir hız ya da her fan için ayrı hız belirler.
- **Otomatik** senin kurallarını uygular ve başlangıçta seçilidir. İşlemci ortalaması 45&nbsp;°C olunca %25’ten başlayıp 80&nbsp;°C’de %100’e çıkan sekiz kuralı vardır. Bir kural tek bir algılayıcıyı ya da en sıcak çekirdeği de izleyebilir; dizüstünde güç bağlıyken ve pildeyken ayrı kurallar geçerlidir. Menü çubuğundaki ● işareti, fanları BStoeq’in yönettiğini gösterir.

**Seçenekler** bölümünde Elle yerine **Tam hız**, kademeli kurallar yerine de fanları doğrudan tam hıza çıkaran kurallar sunulabilir.

Yüzdeler fanın en düşük hızından en yüksek hızına doğru sayılır. Bu yüzden BStoeq yönetirken fanlar hep döner, macOS’un onları durduracağı anlarda bile. Daha sık durmalarını istersen **Sistem**’i seç ya da eşiği en düşük kuralları sil.

Fanları başka bir program tuttuğu sürece macOS ısınmaya tepki vermez. Bu yüzden yardımcı programın kendi kuralları vardır: yalnızca fanın kaldırabildiği hızları kabul eder, işlemci ya da grafik ortalaması 95&nbsp;°C’ye ulaşınca tam hıza çıkar; BStoeq kapanınca, takılınca ve Mac uyumadan önce fanları macOS’a geri verir. Yalnızca onu kuran BStoeq kopyasının sözünü dinler. İndirilen paketi güncelledikten sonra sayfa, yardımcı programı yeniden kurmanı ister. Aynı anda tek bir fan programı kullan; fanları başka bir program tutuyorsa BStoeq bunu söyler ve bekler. Bir program geride yalnızca macOS’u fanlardan uzak tutan ayarı bırakırsa yardımcı program bu ayarı bir dakika sonra geri alır, böylece macOS yeniden ısınmaya tepki verir. BStoeq bunu sıcaklıkları ölçerken fark eder; başlangıç ayarlarıyla açık olduğu sürece hep ölçer.

Aynı sayfa ekranda ve kendi e-posta hesabın üzerinden **uyarı** verir, **CSV kaydı** tutar ve **tanılama** gösterir: pil sağlığı, son kapanış, düzgün çalışmayan algılayıcı ve fanlar. BStoeq’i silmeden önce **Seçenekler → Kaldır…** ile yardımcı programı kaldır.

Sonraki sayfa: [İzinler](permissions.tr.md)
