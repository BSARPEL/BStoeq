# Üçüncü taraf bildirimleri

## Stash

Menü çubuğunun sistem arayüzüne erişen Objective-C köprüsü (`Sources/MenuBarBridge`) ve imleç simgenin üzerindeyken açma (`Sources/BStoeq/HoverMonitor.swift`) Stash projesinden uyarlanmıştır. Copyright © 2026 Brent Ceulemans. MIT lisansı ve telif bildirimi kaynak ağaçta ve uygulama paketinde saklanır. [Stash kaynak kodu](https://github.com/brentc22/stash) · [Lisans metni](Resources/Stash-LICENSE.txt)

## 7-Zip 26.04

BStoeq, Igor Pavlov’un 7-Zip komut satırı motorunu ayrı bir süreç olarak çalıştırır. Copyright © 1999–2026 Igor Pavlov. Dağıtılan `7zz` için upstream bildirim, kodun çoğuna GNU LGPL 2.1 veya sonraki sürümün, bazı bölümlerine ek unRAR kısıtlamasının ve bazı bölümlere iki ya da üç koşullu BSD lisanslarının uygulandığını belirtir. Bölümlere özgü hükümler ve telif bildirimleri tam lisans metnindedir. [7-Zip dağıtım lisansı](Resources/Licenses/7-Zip.txt)

Motor `Resources/Tools/7zz` konumundadır. Şu dosyalar bu sürümün kaynak kodunu, dağıtım bilgilerini ve bütünlük özetlerini içerir. [Kaynak arşivi](Resources/Licenses/7z2604-src.tar.xz) · [Bileşen bilgileri](Resources/Licenses/README.txt) · [SHA-256 özetleri](Resources/Licenses/SHA256.json) · [Upstream sürüm](https://github.com/ip7z/7zip/releases/tag/26.04)

## Algılayıcı adları ve döviz kurları

Apple, sıcaklık algılayıcılarının anahtar adlarını yayımlamaz. `Sources/FanCore` içindeki gruplama, açık kaynak projelerin yayımladığı anahtar adlarına ve ölçümlere dayanır: M1 ve M2’nin verimlilik çekirdeklerinde Stats (Serhiy Mytrovtsiy, MIT lisansı), M1 Ultra’da ve ölçemediğimiz diğer çiplerde iSMC (Dinko Korunic, GPL-3.0 lisansı). Kendi ölçümümüz yalnızca bir M3 Max üzerindedir. Bu projelerden kod alınmamış, yalnızca anahtarların anlamı kullanılmıştır. [Stats](https://github.com/exelban/stats) · [iSMC](https://github.com/dkorunic/iSMC)

Birim çeviricinin döviz kurları, kullanıcı istediğinde Avrupa Merkez Bankası’nın günlük referans kurlarından okunur. [Avrupa Merkez Bankası kurları](https://www.ecb.europa.eu/stats/policy_and_exchange_rates/euro_reference_exchange_rates/html/index.en.html)

## libarchive test dosyaları

Arşiv testlerindeki RAR örnekleri libarchive projesinin test koleksiyonundan gelir. Eşlik eden lisans ve kaynak bilgisi test dosyalarıyla birlikte tutulur. [Test dosyalarının kökeni](Tests/ArchiveCoreTests/Fixtures/README.txt) · [libarchive lisansı](Tests/ArchiveCoreTests/Fixtures/LICENSE-libarchive.txt)

## Kullanıcının ayrıca kurabileceği araçlar

YouTube indirmeleri kullanıcının kurduğu yt-dlp’yi, yt-dlp de YouTube için Deno’yu, akış birleştirme ve ses dönüştürme FFmpeg’i kullanır; kurulum betiği eksik olanları Homebrew ile kurar. Kaynaktan kurulumda uygun Xcode yoksa betik App Store aracı `mas`’ı da kurar. Dosya dönüştürücü MP3, Opus, WebM ve MKV için kurulu FFmpeg’i, WebP için kurulu `cwebp`’yi (libwebp) çalıştırır; ikisi de uygulamayla birlikte dağıtılmaz. RAR oluşturma ve onarma için RARLAB’ın ayrıca edinilen `rar` çalıştırılabilir dosyası seçilebilir. Bu araçların dağıtım ve kullanım koşullarını kendi projeleri yayımlar. [yt-dlp](https://github.com/yt-dlp/yt-dlp) (Unlicense) · [Deno](https://github.com/denoland/deno) (MIT) · [FFmpeg](https://ffmpeg.org/legal.html) (LGPL 2.1 veya üstü; betiğin kurduğu Homebrew derlemesi GPL 3 veya üstü) · [libwebp](https://chromium.googlesource.com/webm/libwebp) (BSD) · [mas](https://github.com/mas-cli/mas) (MIT) · [RARLAB lisansı](https://www.rarlab.com/license.htm)

## Adlar ve markalar

BStoeq bağımsız bir projedir; Apple, YouTube, RARLAB ya da burada adı geçen diğer yazılımların yapımcılarıyla bağlantılı değildir. Adlar sahiplerinin markalarıdır ve yalnızca ilgili ürünü belirtmek için kullanılır. Uygulama, fanları aynı anda yöneten başka bir programı kullanıcıya bildirebilmek için bilinen birkaç fan programının adını tanır; bu programlardan kod, simge, görsel ya da metin içermez.
