import Foundation

public enum ToolCategory: String, CaseIterable, Sendable {
    case capture, productivity, everyday, privacy, media, system
    public var titleKey: String {
        switch self {
        case .productivity: "Üretkenlik"
        case .everyday: "Günlük işler"
        case .system: "Sistem"
        case .media: "Medya"
        case .privacy: "Gizlilik"
        case .capture: "Kayıt"
        }
    }
    /// The tools of this group by their names in the language of the interface.
    public func tools(using localizer: Localizer) -> [ToolKind] {
        ToolKind.allCases.filter { $0.category == self }
            .sorted { localizer.text($0.titleKey).localizedStandardCompare(localizer.text($1.titleKey)) == .orderedAscending }
    }
}

/// What a click on a tool's tile does.
public enum ToolBehavior: Equatable, Sendable {
    /// Turns something on and off.
    case toggle
    /// Does its work at once.
    case action
    /// Opens the tool's own page.
    case page
    /// BStoeq already has a page of its own for this; the value is that page's id.
    case link(String)
}

/// Every tool of the toolbox. The raw value is stored (favorites) and must not change.
public enum ToolKind: String, CaseIterable, Codable, Sendable {
    case airplane, alarm, archive, breaks, captureArea, captureScreen, captureWindow, checksum
    case cleanup, clipboard, convertAudio, convertVideo, createBarcode, daysUntil, dimOthers, doNotDisturb
    case downloadAudio, downloadVideo, duplicates, ejectDrives, encrypt, freeMemory, hiddenFiles, hideDesktop
    case lockScreen, makeGIF, menuBarIcons, muteMicrophone, networkActivity, openArchive, openTogether, presentation
    case readBarcode, recordArea, recordAudio, recordScreen, recordWindow, resizeImages, resolution, saveEnergy
    case showDesktop, sleepTimer, stayAwake, stopwatch, systemMonitor, takePhoto, takeVideo, temperature
    case textFromPictures, tidyText, timer, uninstall, units, webPagePicture, windowLayouts, worldClock

    public var category: ToolCategory {
        switch self {
        case .alarm, .breaks, .clipboard, .daysUntil, .dimOthers, .doNotDisturb, .menuBarIcons, .openTogether,
             .presentation, .showDesktop, .sleepTimer, .stopwatch, .textFromPictures, .tidyText, .timer,
             .worldClock: .productivity
        case .archive, .createBarcode, .duplicates, .hiddenFiles, .openArchive, .readBarcode, .stayAwake, .uninstall,
             .units, .windowLayouts: .everyday
        case .airplane, .cleanup, .freeMemory, .networkActivity, .resolution, .saveEnergy, .systemMonitor,
             .temperature: .system
        case .convertAudio, .convertVideo, .downloadAudio, .downloadVideo, .makeGIF, .resizeImages, .takePhoto,
             .takeVideo: .media
        case .checksum, .ejectDrives, .encrypt, .hideDesktop, .lockScreen, .muteMicrophone: .privacy
        case .captureArea, .captureScreen, .captureWindow, .recordArea, .recordAudio, .recordScreen, .recordWindow,
             .webPagePicture: .capture
        }
    }

    public var behavior: ToolBehavior {
        switch self {
        case .menuBarIcons: .link("menu")
        case .temperature: .link("climate")
        case .archive, .openArchive: .link("archives")
        case .uninstall: .link("uninstall")
        case .duplicates: .link("duplicates")
        case .cleanup: .link("cache")
        case .downloadVideo, .downloadAudio: .link("downloads")
        case .convertVideo, .convertAudio, .resizeImages: .link("converter")
        case .dimOthers, .showDesktop, .hiddenFiles, .stayAwake, .airplane, .hideDesktop, .muteMicrophone, .presentation, .doNotDisturb: .toggle
        case .lockScreen, .captureArea, .captureWindow, .captureScreen: .action
        default: .page
        }
    }

    /// Tools that also have something to set; their tile carries a small button for it.
    public var hasOptions: Bool {
        switch self {
        case .presentation, .doNotDisturb, .stayAwake, .airplane, .dimOthers, .captureArea, .captureWindow, .captureScreen: true
        default: false
        }
    }

    /// Localization key.
    public var titleKey: String {
        switch self {
        case .airplane: "Uçak modu"
        case .alarm: "Alarm"
        case .archive: "Arşivle"
        case .breaks: "Mola zamanı"
        case .captureArea: "Alan görüntüsü"
        case .captureScreen: "Ekran görüntüsü"
        case .captureWindow: "Pencere görüntüsü"
        case .checksum: "Sağlama toplamı"
        case .cleanup: "Temizlik"
        case .clipboard: "Pano geçmişi"
        case .convertAudio: "Ses dönüştür"
        case .convertVideo: "Video dönüştür"
        case .createBarcode: "Barkod oluştur"
        case .daysUntil: "Tarihe geri sayım"
        case .dimOthers: "Pencereye odaklan"
        case .doNotDisturb: "Rahatsız etme"
        case .downloadAudio: "Müzik indir"
        case .downloadVideo: "Video indir"
        case .duplicates: "Kopya dosyalar"
        case .ejectDrives: "Diskleri çıkar"
        case .encrypt: "Dosya şifrele"
        case .freeMemory: "Belleği boşalt"
        case .hiddenFiles: "Gizli dosyalar"
        case .hideDesktop: "Masaüstünü gizle"
        case .lockScreen: "Ekranı kilitle"
        case .makeGIF: "GIF yap"
        case .menuBarIcons: "Menü simgelerini gizle"
        case .muteMicrophone: "Mikrofonu kapat"
        case .networkActivity: "Ağ kullanımı"
        case .openArchive: "Arşiv aç"
        case .openTogether: "Toplu aç"
        case .presentation: "Sunum modu"
        case .readBarcode: "Barkod oku"
        case .recordArea: "Alan kaydı"
        case .recordAudio: "Ses kaydı"
        case .recordScreen: "Ekran kaydı"
        case .recordWindow: "Pencere kaydı"
        case .resizeImages: "Görsel boyutlandır"
        case .resolution: "Çözünürlük değiştir"
        case .saveEnergy: "Enerji tasarrufu"
        case .showDesktop: "Masaüstünü göster"
        case .sleepTimer: "Uyku zamanlayıcısı"
        case .stayAwake: "Uyumasın"
        case .stopwatch: "Kronometre"
        case .systemMonitor: "Sistem izleyici"
        case .takePhoto: "Fotoğraf çek"
        case .takeVideo: "Video çek"
        case .temperature: "İşlemci sıcaklığı"
        case .textFromPictures: "Metin tanı"
        case .tidyText: "Metin dönüştür"
        case .timer: "Zamanlayıcı"
        case .uninstall: "Uygulama kaldır"
        case .units: "Birim çevirici"
        case .webPagePicture: "Web sayfası görüntüsü"
        case .windowLayouts: "Pencere yöneticisi"
        case .worldClock: "Dünya saati"
        }
    }

    /// Localization key of the one-line description.
    public var detailKey: String {
        switch self {
        case .airplane: "Wi-Fi ve Bluetooth’u birlikte kapatır."
        case .alarm: "Seçtiğin gün ve saatte çalar."
        case .archive: "Dosyaları sıkıştırır, istersen şifreler."
        case .breaks: "Düzenli aralıklarla mola vermeni hatırlatır."
        case .captureArea: "Seçtiğin alanın görüntüsünü alır."
        case .captureScreen: "Tüm ekranların görüntüsünü alır."
        case .captureWindow: "Tek bir pencerenin görüntüsünü alır."
        case .checksum: "Dosyanın özetini hesaplar ve karşılaştırır."
        case .cleanup: "Önbellekleri ve eski dosyaları temizler."
        case .clipboard: "Kopyaladığın metin ve görselleri saklar."
        case .convertAudio: "Ses dosyalarını başka biçime çevirir."
        case .convertVideo: "Videoları başka biçime çevirir."
        case .createBarcode: "Metin veya bağlantıdan QR kod ve barkod üretir."
        case .daysUntil: "Önemli bir güne kaç gün kaldığını gösterir."
        case .dimOthers: "Kullandığın pencere dışındakileri karartır."
        case .doNotDisturb: "Bildirimleri bir Kestirmeler kısayoluyla susturur."
        case .downloadAudio: "Bağlantıdan MP3 veya M4A indirir."
        case .downloadVideo: "Bağlantıdan video indirir."
        case .duplicates: "İçeriği aynı olan dosyaları bulur."
        case .ejectDrives: "Harici diskleri ve disk görüntülerini çıkarır."
        case .encrypt: "Dosyaları AES-256 ile şifreler ve çözer."
        case .freeMemory: "Bellek durumunu gösterir, kullanılmayanı boşaltır."
        case .hiddenFiles: "Finder’da gizli dosyaları gösterir."
        case .hideDesktop: "Masaüstündeki dosya ve klasörleri gizler."
        case .lockScreen: "Ekranı hemen parolayla kilitler."
        case .makeGIF: "Videonun bir bölümünden yazılı GIF yapar."
        case .menuBarIcons: "Menü çubuğunda yalnızca gerekenler kalsın."
        case .muteMicrophone: "Mikrofonları susturur, susturulamayanı söyler."
        case .networkActivity: "Anlık hızı ve günlük toplamı gösterir."
        case .openArchive: "ZIP, RAR, 7z ve diğer arşivleri açar."
        case .openTogether: "Bir grup uygulama, dosya ve bağlantıyı birlikte açar."
        case .presentation: "Uykuyu engeller, masaüstünü gizler, bildirimleri susturur."
        case .readBarcode: "Görselden veya kameradan kod okur."
        case .recordArea: "Ekranın bir bölümünü videoya kaydeder."
        case .recordAudio: "Mikrofondan ses kaydeder."
        case .recordScreen: "Bir ekranı videoya kaydeder."
        case .recordWindow: "Tek bir pencereyi videoya kaydeder."
        case .resizeImages: "Görselleri küçültür ve biçimini değiştirir."
        case .resolution: "Ekran çözünürlüğünü hızla değiştirir."
        case .saveEnergy: "Pille çalışırken düşük güç modunu açar."
        case .showDesktop: "Açık uygulamaları gizler, yeniden geri getirir."
        case .sleepTimer: "Süre dolunca Mac’i uyutur, kilitler veya kapatır."
        case .stayAwake: "Ekranın kararmasını ve uykuyu engeller."
        case .stopwatch: "Geçen süreyi ve turları ölçer."
        case .systemMonitor: "İşlemci, bellek, disk, ağ ve pil tek yerde."
        case .takePhoto: "Mac’inin kamerasıyla fotoğraf çeker."
        case .takeVideo: "Mac’inin kamerasıyla video çeker."
        case .temperature: "Sıcaklıkları gösterir, fanları kurallarla yönetir."
        case .textFromPictures: "Görseldeki veya ekrandaki yazıyı metne çevirir."
        case .tidyText: "Büyük-küçük harf, satır ve boşluk düzenler."
        case .timer: "Belirlediğin süreden geriye sayar."
        case .uninstall: "Uygulamayı verileriyle birlikte kaldırır."
        case .units: "Ölçü ve para birimlerini çevirir."
        case .webPagePicture: "Sayfanın tamamını tek dosyaya kaydeder."
        case .windowLayouts: "Pencereleri ekranın yarısına, üçte birine, köşesine yerleştirir."
        case .worldClock: "Başka şehirlerde saatin kaç olduğunu gösterir."
        }
    }

    /// SF Symbol. Some may only stand for Apple's own products; a test looks after that.
    public var symbol: String {
        switch self {
        case .airplane: "airplane"
        case .alarm: "alarm"
        case .archive: "archivebox"
        case .breaks: "cup.and.saucer"
        case .captureArea: "rectangle.dashed"
        case .captureScreen: "camera.viewfinder"
        case .captureWindow: "macwindow"
        case .checksum: "number"
        case .cleanup: "sparkles"
        case .clipboard: "doc.on.clipboard"
        case .convertAudio: "waveform"
        case .convertVideo: "film"
        case .createBarcode: "qrcode"
        case .daysUntil: "calendar"
        case .dimOthers: "macwindow.on.rectangle"
        case .doNotDisturb: "moon"
        case .downloadAudio: "music.note"
        case .downloadVideo: "arrow.down.circle"
        case .duplicates: "doc.on.doc"
        case .ejectDrives: "eject"
        case .encrypt: "lock.doc"
        case .freeMemory: "memorychip"
        case .hiddenFiles: "eye.slash"
        case .hideDesktop: "menubar.dock.rectangle"
        case .lockScreen: "lock"
        case .makeGIF: "photo.stack"
        case .menuBarIcons: "menubar.rectangle"
        case .muteMicrophone: "mic.slash"
        case .networkActivity: "network"
        case .openArchive: "shippingbox"
        case .openTogether: "square.stack.3d.up"
        case .presentation: "play.rectangle.on.rectangle"
        case .readBarcode: "qrcode.viewfinder"
        case .recordArea: "rectangle.dashed.badge.record"
        case .recordAudio: "mic"
        case .recordScreen: "record.circle"
        case .recordWindow: "macwindow.badge.plus"
        case .resizeImages: "photo"
        case .resolution: "display"
        case .saveEnergy: "leaf"
        case .showDesktop: "desktopcomputer"
        case .sleepTimer: "moon.zzz"
        case .stayAwake: "bolt"
        case .stopwatch: "stopwatch"
        case .systemMonitor: "gauge.with.needle"
        case .takePhoto: "camera"
        case .takeVideo: "web.camera"
        case .temperature: "thermometer.medium"
        case .textFromPictures: "text.viewfinder"
        case .tidyText: "textformat"
        case .timer: "timer"
        case .uninstall: "xmark.app"
        case .units: "ruler"
        case .webPagePicture: "doc.richtext"
        case .windowLayouts: "rectangle.split.2x1"
        case .worldClock: "globe"
        }
    }

    public static func search(_ text: String, using localizer: Localizer) -> [ToolKind] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return allCases }
        return allCases.filter {
            localizer.text($0.titleKey).matchesSearch(text) || localizer.text($0.detailKey).matchesSearch(text)
        }
    }
}
