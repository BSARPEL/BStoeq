import AVFoundation
import CoreMedia
import ImageIO
import VideoToolbox
import XCTest
@testable import ConvertCore

/// MediaConverter against files the tests make: a WAV written sample by sample, clips written with
/// AVAssetWriter (noise, so that bitrates matter; one in HLG), and for the ffmpeg runs fixtures made by
/// the installed ffmpeg. Those runs are skipped when ffmpeg is missing.
final class MediaConverterTests: XCTestCase {
    private let converter = MediaConverter()
    private var fixture: ConversionFixture!

    private let unreadable = "Bu ses veya video dosyası okunamadı."
    private let silent = "Bu videoda ses yok."
    private let ringtoneNote = "Zil sesi ilk 30 saniyeden oluşturuldu."
    private let budgetNote = "Dosya boyutunu sınırlamak için GIF kısaltıldı."
    private let unheardNote = "Videonun sesi, kodeği okunamadığı için sonuca aktarılamadı."
    private let hdrNote = "HDR görüntüyü korumak için video HEVC olarak kodlandı."
    private let soundsNote = "Videonun bazı ses parçaları aktarılmadı."
    private let subtitlesNote = "Videonun altyazıları aktarılmadı."
    private let incompleteNote = "Dosya eksik veya bozuk; sonuç yalnızca okunabilen bölümünü içerir."

    override func setUpWithError() throws { fixture = try ConversionFixture(area: "media") }
    override func tearDownWithError() throws { fixture.remove() }

    // MARK: Availability

    func testNativeTargetsAreAvailableWithoutFFmpegAndTheRestNeedIt() throws {
        let none = ConversionEnvironment()
        for id in ["m4a", "alac", "wav", "aiff", "flac", "m4r"] {
            XCTAssertEqual(try availability(id, "mp3", none), .available, id)
        }
        XCTAssertEqual(try availability("m4a", "ogg", none), .available)
        for id in ["mp3", "mp3.128k", "ogg", "opus"] { XCTAssertEqual(try availability(id, "wav", none), .needs("ffmpeg"), id) }
        for id in ["mp4", "mp4.720p", "mp4.hevc", "gif", "m4a", "wav", "mute", "compress"] {
            XCTAssertEqual(try availability(id, "mov", none), .available, id)
        }
        for id in ["webm", "mkv", "mp3"] { XCTAssertEqual(try availability(id, "mov", none), .needs("ffmpeg"), id) }
        for id in ["mp4", "gif", "m4a", "mute"] { XCTAssertEqual(try availability(id, "mkv", none), .needs("ffmpeg"), id) }
        XCTAssertEqual(try availability("mp4.720p", "mp4", none), .available, "a variant of the own format is offered")
    }

    func testAnInstalledFFmpegWithoutTheEncoderIsUnsupported() throws {
        let bare = ConversionEnvironment(ffmpeg: URL(fileURLWithPath: "/opt/ffmpeg"), encoders: [])
        XCTAssertEqual(try availability("mp3", "wav", bare), .unsupported)
        XCTAssertEqual(try availability("webm", "mov", bare), .unsupported)
        XCTAssertEqual(try availability("mute", "mkv", bare), .available, "a stream copy needs no encoder")
        let homebrew = ConversionEnvironment(ffmpeg: URL(fileURLWithPath: "/opt/ffmpeg"),
                                             encoders: ["libmp3lame", "libopus", "vorbis", "libx264", "aac", "libvpx-vp9", "gif"])
        XCTAssertEqual(try availability("mp3", "wav", homebrew), .available)
        XCTAssertEqual(try availability("opus", "wav", homebrew), .available)
        XCTAssertEqual(try availability("ogg", "wav", homebrew), .unsupported, "ogg is written with libvorbis only")
        XCTAssertEqual(try availability("webm", "mov", homebrew), .available)
        XCTAssertEqual(try availability("mp4", "mkv", homebrew), .available)
        XCTAssertEqual(try availability("mp4.hevc", "mkv", homebrew), .unsupported, "no libx265")
        XCTAssertEqual(try availability("mp4.hevc", "mov", homebrew), .available, "AVFoundation writes HEVC itself")
        XCTAssertEqual(try availability("compress", "avi", homebrew), .unsupported, "no encoder is chosen for AVI")
    }

    func testSameFormatsForeignFamiliesAndOtherTargetsAreUnsupported() throws {
        let none = ConversionEnvironment()
        XCTAssertEqual(try availability("wav", "wav", none), .unsupported)
        XCTAssertEqual(try availability("mp4", "mp4", none), .unsupported)
        XCTAssertEqual(try availability("m4r", "m4r", none), .unsupported)
        for id in ["mp4", "gif", "mute", "compress", "webm"] { XCTAssertEqual(try availability(id, "wav", none), .unsupported, id) }
        for id in ["png", "pdf", "half", "ocr", "txt"] { XCTAssertEqual(try availability(id, "mov", none), .unsupported, id) }
        XCTAssertEqual(try availability("mp4", "png", none), .unsupported)
        XCTAssertEqual(try availability("m4a", "zip", none), .unsupported)
    }

    // MARK: Pure rules

    func testPictureSizeCapsTheShorterSideNeverEnlargesAndStaysEven() {
        XCTAssertTrue(MediaConverter.pictureSize(width: 1920, height: 1080, maxShortSide: 720) == (1280, 720))
        XCTAssertTrue(MediaConverter.pictureSize(width: 1080, height: 1920, maxShortSide: 720) == (720, 1280))
        XCTAssertTrue(MediaConverter.pictureSize(width: 960, height: 540, maxShortSide: 480) == (854, 480))
        XCTAssertTrue(MediaConverter.pictureSize(width: 640, height: 360, maxShortSide: 720) == (640, 360))
        XCTAssertTrue(MediaConverter.pictureSize(width: 641, height: 361, maxShortSide: 0) == (642, 362))
    }

    func testVideoBitratesFallWithTheQualityLevelAndTheSourceCaps() {
        func rate(_ quality: ConversionQuality, _ codec: ConversionVideoCodec = .h264, source: Double = 0) -> Int {
            MediaConverter.videoBitrate(width: 1920, height: 1080, frameRate: 30, codec: codec, quality: quality, sourceRate: source)
        }
        XCTAssertGreaterThan(rate(.high), rate(.balanced))
        XCTAssertGreaterThan(rate(.balanced), rate(.small))
        XCTAssertLessThan(rate(.balanced, .hevc), rate(.balanced))
        XCTAssertEqual(rate(.high, source: 2_000_000), 2_000_000, "never more than the source spends")
        XCTAssertEqual(rate(.small, source: 1_000_000), 450_000)
        XCTAssertEqual(MediaConverter.videoBitrate(width: 16, height: 16, frameRate: 1, codec: .h264, quality: .small, sourceRate: 0), 100_000)
    }

    func testGIFPlanLowersTheFrameRateFirstThenTheDuration() {
        let short = MediaConverter.gifPlan(duration: 3, width: 1920, height: 1080, longSide: 480)
        XCTAssertEqual(short, MediaConverter.GIFPlan(fps: 10, frames: 30, width: 480, height: 270, trimmedForBudget: false))
        let landscape = MediaConverter.gifPlan(duration: 120, width: 1920, height: 1080, longSide: 480)
        XCTAssertEqual(landscape.fps, 5)
        XCTAssertEqual(landscape.frames, 300, "60 s at 5 fps fits")
        XCTAssertFalse(landscape.trimmedForBudget)
        let portrait = MediaConverter.gifPlan(duration: 60, width: 1080, height: 1920, longSide: 640)
        XCTAssertEqual(portrait.width, 360); XCTAssertEqual(portrait.height, 640)
        XCTAssertEqual(portrait.fps, 5)
        XCTAssertTrue(portrait.trimmedForBudget)
        XCTAssertLessThanOrEqual(portrait.frames * portrait.width * portrait.height, 40_000_000)
        XCTAssertGreaterThan((portrait.frames + 1) * portrait.width * portrait.height, 40_000_000, "as long as the budget allows")
        let small = MediaConverter.gifPlan(duration: 30, width: 200, height: 100, longSide: 640)
        XCTAssertEqual(small, MediaConverter.GIFPlan(fps: 10, frames: 300, width: 200, height: 100, trimmedForBudget: false), "never enlarged")
    }

    func testTargetsMapToProducts() throws {
        let options = ConversionOptions(audioBitrate: 256)
        XCTAssertEqual(MediaConverter.product(try fixture.target("m4r"), output: "m4r", options: options), .audio(.ringtone(kbps: 256)))
        XCTAssertEqual(MediaConverter.product(try fixture.target("alac"), output: "m4a", options: options), .audio(.alac))
        XCTAssertEqual(MediaConverter.product(try fixture.target("ogg"), output: "ogg", options: options), .audio(.vorbis(kbps: 256)))
        var hevc = options.applying(try fixture.target("mp4.hevc").overrides); hevc.normalize()
        XCTAssertEqual(MediaConverter.product(try fixture.target("mp4.hevc"), output: "mp4", options: hevc),
                       .video(container: "mp4", codec: .hevc, quality: .balanced, maxHeight: 0, removeAudio: false))
        XCTAssertEqual(MediaConverter.product(try fixture.target("mute"), output: "mkv", options: options), .mute(container: "mkv"))
        XCTAssertNil(MediaConverter.product(try fixture.target("png"), output: "png", options: options))
    }

    // MARK: ffmpeg arguments

    private let head = ["-hide_banner", "-nostdin", "-nostats", "-loglevel", "error", "-progress", "pipe:1", "-stats_period", "0.25", "-n"]
    private let sdr = FFmpegArguments.Source(duration: 10, hasVideo: true, hasAudio: true, width: 1920, height: 1080, pixelFormat: "yuv420p")
    private let hlg = FFmpegArguments.Source(duration: 10, hasVideo: true, hasAudio: true, width: 1920, height: 1080, pixelFormat: "yuv420p10le",
                                             primaries: "bt2020", transfer: "arib-std-b67", matrix: "bt2020nc")
    private let all: Set<String> = ["libx264", "libx265", "aac", "libvpx-vp9", "libopus", "libmp3lame", "gif"]

    private func command(_ product: MediaConverter.Product, _ input: String, _ output: String, source: FFmpegArguments.Source? = nil,
                         encoders: Set<String>? = nil, keepMetadata: Bool = true) -> FFmpegArguments.Command? {
        FFmpegArguments.command(product, input: URL(fileURLWithPath: input), output: URL(fileURLWithPath: output), source: source ?? sdr,
                                encoders: encoders ?? all, keepMetadata: keepMetadata)
    }

    func testAudioArgumentsAreBuiltLiterally() {
        let cover = ["-map", "0:v?", "-map", "-0:V?", "-c:v", "copy", "-disposition:v", "attached_pic"]
        XCTAssertEqual(command(.audio(.mp3(kbps: 192)), "/in/a b.wav", "/w/a b.mp3")?.arguments,
                       head + ["-i", "file:/in/a b.wav", "-map", "0:a:0", "-c:a", "libmp3lame", "-b:a", "192k"] + cover + ["-f", "mp3", "file:/w/a b.mp3"])
        for name in ["a.ogg", "a.OGA", "a.opus"] {
            XCTAssertEqual(command(.audio(.mp3(kbps: 192)), "/in/\(name)", "/w/a.mp3")?.arguments,
                           head + ["-i", "file:/in/\(name)", "-map", "0:a:0", "-c:a", "libmp3lame", "-b:a", "192k", "-map_metadata", "0", "-map_metadata", "0:s:a:0"]
                               + cover + ["-f", "mp3", "file:/w/a.mp3"])
        }
        var bare = sdr
        bare.extras = false
        XCTAssertEqual(command(.audio(.mp3(kbps: 192)), "/in/a.m4a", "/w/a.mp3", source: bare)?.arguments,
                       head + ["-i", "file:/in/a.m4a", "-map", "0:a:0", "-c:a", "libmp3lame", "-b:a", "192k", "-f", "mp3", "file:/w/a.mp3"])
        let ringtone = command(.audio(.ringtone(kbps: 192)), "/in/-x.mkv", "/w/-x.m4r")
        XCTAssertEqual(ringtone?.arguments, head + ["-i", "file:/in/-x.mkv", "-map", "0:a:0", "-c:a", "aac", "-b:a", "192k", "-t", "30",
                                                    "-movflags", "+faststart", "-f", "ipod", "file:/w/-x.m4r"])
        XCTAssertEqual(ringtone?.limit, 30)
        XCTAssertEqual(command(.audio(.vorbis(kbps: 160)), "/in/a.wma", "/w/a.ogg")?.arguments,
                       head + ["-i", "file:/in/a.wma", "-map", "0:a:0", "-c:a", "libvorbis", "-b:a", "160k", "-f", "ogg", "file:/w/a.ogg"])
        XCTAssertEqual(command(.audio(.flac), "/in/a.webm", "/w/a.flac")?.arguments,
                       head + ["-i", "file:/in/a.webm", "-map", "0:a:0", "-c:a", "flac", "-sample_fmt", "s16", "-f", "flac", "file:/w/a.flac"])
        XCTAssertEqual(command(.audio(.aiff), "/in/a.mkv", "/w/a.aiff")?.arguments,
                       head + ["-i", "file:/in/a.mkv", "-map", "0:a:0", "-c:a", "pcm_s16be", "-f", "aiff", "file:/w/a.aiff"])
        XCTAssertEqual(command(.audio(.opus(kbps: 192)), "/in/a.wav", "/w/a.opus")?.arguments,
                       head + ["-i", "file:/in/a.wav", "-map", "0:a:0", "-c:a", "libopus", "-af", "aformat=channel_layouts=7.1|5.1|stereo|mono",
                               "-b:a", "192k", "-f", "opus", "file:/w/a.opus"])
    }

    func testTheOpusBitrateStaysWithinWhatEachChannelMayHave() {
        func rate(_ channels: Int?) -> String? {
            let source = FFmpegArguments.Source(hasAudio: true, channels: channels)
            guard let arguments = command(.audio(.opus(kbps: 320)), "/in/a.wav", "/w/a.opus", source: source)?.arguments,
                  let index = arguments.firstIndex(of: "-b:a") else { return nil }
            return arguments[index + 1]
        }
        XCTAssertEqual(rate(1), "256k"); XCTAssertEqual(rate(2), "320k"); XCTAssertEqual(rate(6), "320k"); XCTAssertEqual(rate(nil), "320k")
    }

    func testDeepLosslessSoundIsWrittenWith24Bits() {
        let deep = FFmpegArguments.Source(hasAudio: true, hasDeepSound: true)
        XCTAssertEqual(command(.audio(.wav), "/in/a.mkv", "/w/a.wav", source: deep)?.arguments,
                       head + ["-i", "file:/in/a.mkv", "-map", "0:a:0", "-c:a", "pcm_s24le", "-f", "wav", "file:/w/a.wav"])
        XCTAssertEqual(command(.audio(.aiff), "/in/a.mkv", "/w/a.aiff", source: deep)?.arguments,
                       head + ["-i", "file:/in/a.mkv", "-map", "0:a:0", "-c:a", "pcm_s24be", "-f", "aiff", "file:/w/a.aiff"])
        XCTAssertTrue(command(.audio(.wav), "/in/a.mkv", "/w/a.wav")?.arguments.contains("pcm_s16le") == true)
        for (sound, format) in [(MediaConverter.Sound.flac, "s16"), (.alac, "s16p")] {
            XCTAssertEqual(command(.audio(sound), "/in/a.mkv", "/w/a", source: deep)?.arguments.contains("-sample_fmt"), false)
            XCTAssertEqual(command(.audio(sound), "/in/a.mkv", "/w/a")?.arguments.contains(format), true)
        }
    }

    func testAnInterlacedPictureIsDeinterlacedBeforeItIsScaled() {
        var interlaced = sdr
        interlaced.interlaced = true
        func filter(_ product: MediaConverter.Product) -> String? {
            guard let arguments = command(product, "/in/a.mts", "/w/a", source: interlaced)?.arguments, let index = arguments.firstIndex(of: "-vf") else { return nil }
            return arguments[index + 1]
        }
        for container in ["mp4", "mkv", "webm"] {
            XCTAssertEqual(filter(.video(container: container, codec: .h264, quality: .balanced, maxHeight: 0, removeAudio: false)),
                           "bwdif=mode=send_frame:deint=interlaced,scale='2*trunc(iw/2)':'2*trunc(ih/2)'", container)
        }
        XCTAssertEqual(filter(.gif(.balanced))?.hasPrefix("bwdif=mode=send_frame:deint=interlaced,fps=12,scale="), true)
    }

    func testWithoutKeptMetadataFFmpegIsToldToDropIt() {
        for product in [MediaConverter.Product.audio(.aac(kbps: 192)), .mute(container: "mkv"),
                        .video(container: "mkv", codec: .h264, quality: .balanced, maxHeight: 0, removeAudio: false)] {
            let kept = command(product, "/in/a.mov", "/w/a")?.arguments ?? [], dropped = command(product, "/in/a.mov", "/w/a", keepMetadata: false)?.arguments ?? []
            XCTAssertFalse(kept.contains("-map_metadata"))
            XCTAssertEqual(dropped, Array(kept.dropLast(3)) + ["-map_metadata", "-1"] + kept.suffix(3))
        }
        XCTAssertEqual(command(.audio(.mp3(kbps: 192)), "/in/a.ogg", "/w/a.mp3", keepMetadata: false)?.arguments,
                       head + ["-i", "file:/in/a.ogg", "-map", "0:a:0", "-c:a", "libmp3lame", "-b:a", "192k", "-map_metadata", "-1", "-f", "mp3", "file:/w/a.mp3"])
    }

    func testEveryUsableSoundTrackIsMappedAndOneIsMarkedToBePlayed() {
        typealias Track = FFmpegArguments.SoundTrack
        func maps(_ tracks: [Track], removeAudio: Bool = false, extras: Bool = true) -> [String]? {
            var source = sdr
            source.soundTracks = tracks; source.extras = extras
            guard let arguments = command(.video(container: "mp4", codec: .h264, quality: .balanced, maxHeight: 0, removeAudio: removeAudio), "/in/a.mkv", "/w/a.mp4", source: source)?.arguments,
                  let start = arguments.firstIndex(of: "0:v:0"), let end = arguments.firstIndex(of: "-vf") else { return nil }
            return Array(arguments[(start + 1)..<end])
        }
        let first = ["-map", "0:a:0?"]
        XCTAssertEqual(maps([]), first); XCTAssertEqual(maps([Track(preferred: true)]), first)
        XCTAssertEqual(maps([Track(usable: false)]), first, "ffmpeg says itself why it cannot read the only one")
        XCTAssertEqual(maps([Track(preferred: true), Track(preferred: true)], removeAudio: true), [])
        XCTAssertEqual(maps([Track(preferred: true), Track(preferred: true)]), first + ["-map", "0:a:1?", "-disposition:a", "-default", "-disposition:a:0", "+default"])
        XCTAssertEqual(maps([Track(), Track(usable: false), Track(preferred: true)]), first + ["-map", "0:a:2?", "-disposition:a", "-default", "-disposition:a:1", "+default"])
        XCTAssertEqual(maps([Track(usable: false, preferred: true), Track()]), ["-map", "0:a:1?"])
        XCTAssertEqual(maps([Track(usable: false), Track(), Track(preferred: true)], extras: false), ["-map", "0:a:1?"])
    }

    func testVideoArgumentsAreBuiltLiterally() {
        XCTAssertEqual(command(.video(container: "mkv", codec: .h264, quality: .balanced, maxHeight: 0, removeAudio: false), "/in/a.mov", "/w/a.mkv")?.arguments,
                       head + ["-i", "file:/in/a.mov", "-map", "0:v:0", "-map", "0:a:0?", "-vf", "scale='2*trunc(iw/2)':'2*trunc(ih/2)'",
                               "-c:v", "libx264", "-preset", "medium", "-crf", "23", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k",
                               "-f", "matroska", "file:/w/a.mkv"])
        XCTAssertEqual(command(.video(container: "mp4", codec: .hevc, quality: .small, maxHeight: 720, removeAudio: false), "/in/a.mkv", "/w/a.mp4")?.arguments,
                       head + ["-i", "file:/in/a.mkv", "-map", "0:v:0", "-map", "0:a:0?",
                               "-vf", "scale='if(gte(iw,ih),-2,min(720,2*trunc(iw/2)))':'if(gte(iw,ih),min(720,2*trunc(ih/2)),-2)'",
                               "-c:v", "libx265", "-preset", "medium", "-crf", "30", "-pix_fmt", "yuv420p", "-x265-params", "log-level=error",
                               "-tag:v", "hvc1", "-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart", "-f", "mp4", "file:/w/a.mp4"])
        XCTAssertEqual(command(.video(container: "mov", codec: .h264, quality: .high, maxHeight: 0, removeAudio: true), "/in/a.avi", "/w/a.mov")?.arguments,
                       head + ["-i", "file:/in/a.avi", "-map", "0:v:0", "-vf", "scale='2*trunc(iw/2)':'2*trunc(ih/2)'",
                               "-c:v", "libx264", "-preset", "medium", "-crf", "18", "-pix_fmt", "yuv420p", "-an",
                               "-movflags", "+faststart", "-f", "mov", "file:/w/a.mov"])
        XCTAssertEqual(command(.video(container: "webm", codec: .h264, quality: .small, maxHeight: 480, removeAudio: false), "/in/a.mp4", "/w/a.webm")?.arguments,
                       head + ["-i", "file:/in/a.mp4", "-map", "0:v:0", "-map", "0:a:0?",
                               "-vf", "scale='if(gte(iw,ih),-2,min(480,2*trunc(iw/2)))':'if(gte(iw,ih),min(480,2*trunc(ih/2)),-2)'",
                               "-c:v", "libvpx-vp9", "-b:v", "0", "-crf", "40", "-deadline", "good", "-cpu-used", "4", "-row-mt", "1",
                               "-pix_fmt", "yuv420p", "-c:a", "libopus", "-af", "aformat=channel_layouts=7.1|5.1|stereo|mono", "-b:a", "96k", "-f", "webm", "file:/w/a.webm"])
    }

    func testAnHDRSourceIsEncodedAsTenBitHEVCWithItsTagsNeverAsEightBitH264() {
        let mp4 = command(.video(container: "mp4", codec: .h264, quality: .balanced, maxHeight: 0, removeAudio: false), "/in/a.mkv", "/w/a.mp4", source: hlg)
        XCTAssertEqual(mp4?.arguments,
                       head + ["-i", "file:/in/a.mkv", "-map", "0:v:0", "-map", "0:a:0?", "-vf", "scale='2*trunc(iw/2)':'2*trunc(ih/2)'",
                               "-c:v", "libx265", "-preset", "medium", "-crf", "26", "-pix_fmt", "yuv420p10le", "-x265-params", "log-level=error",
                               "-tag:v", "hvc1", "-color_primaries", "bt2020", "-color_trc", "arib-std-b67", "-colorspace", "bt2020nc",
                               "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", "-f", "mp4", "file:/w/a.mp4"])
        XCTAssertEqual(mp4?.keptHDRAsHEVC, true)
        XCTAssertEqual(command(.video(container: "mp4", codec: .hevc, quality: .balanced, maxHeight: 0, removeAudio: false), "/in/a.mkv", "/w/a.mp4",
                               source: hlg)?.keptHDRAsHEVC, false, "HEVC was asked for")
        XCTAssertNil(command(.video(container: "mkv", codec: .h264, quality: .balanced, maxHeight: 0, removeAudio: false), "/in/a.mkv", "/w/a.mkv",
                             source: hlg, encoders: ["libx264", "aac"]), "without libx265 an HDR picture is not converted")
        let webm = command(.video(container: "webm", codec: .h264, quality: .high, maxHeight: 0, removeAudio: true), "/in/a.mov", "/w/a.webm", source: hlg)
        XCTAssertEqual(webm?.arguments,
                       head + ["-i", "file:/in/a.mov", "-map", "0:v:0", "-vf", "scale='2*trunc(iw/2)':'2*trunc(ih/2)'",
                               "-c:v", "libvpx-vp9", "-b:v", "0", "-crf", "31", "-deadline", "good", "-cpu-used", "4", "-row-mt", "1",
                               "-pix_fmt", "yuv420p10le", "-profile:v", "2", "-color_primaries", "bt2020", "-color_trc", "arib-std-b67",
                               "-colorspace", "bt2020nc", "-an", "-f", "webm", "file:/w/a.webm"])
    }

    func testMuteAndGIFArgumentsAreBuiltLiterally() {
        XCTAssertEqual(command(.mute(container: "mkv"), "/in/a.mkv", "/w/a.mkv")?.arguments,
                       head + ["-i", "file:/in/a.mkv", "-map", "0:v", "-c", "copy", "-f", "matroska", "file:/w/a.mkv"])
        XCTAssertNil(command(.mute(container: "wav"), "/in/a.wav", "/w/a.wav"))
        let gif = command(.gif(.balanced), "/in/a.mkv", "/w/a.gif")
        XCTAssertEqual(gif?.arguments,
                       head + ["-i", "file:/in/a.mkv", "-map", "0:v:0", "-t", "60", "-vf",
                               "fps=12,scale='trunc(iw*sar)':ih,setsar=1,scale='if(gte(iw,ih),min(480,iw),-1)':'if(gte(iw,ih),-1,min(480,ih))':flags=lanczos,split[s0][s1];[s0]palettegen[p];[s1][p]paletteuse",
                               "-loop", "0", "-f", "gif", "file:/w/a.gif"])
        XCTAssertEqual(gif?.limit, 60)
        XCTAssertTrue(command(.gif(.high), "/i.mp4", "/o.gif")?.arguments.contains { $0.hasPrefix("fps=15,") && $0.contains("min(640,iw)") } == true)
        XCTAssertTrue(command(.gif(.small), "/i.mp4", "/o.gif")?.arguments.contains { $0.hasPrefix("fps=10,") && $0.contains("min(320,iw)") } == true)
    }

    func testEncoderRequirementsNameEveryCodec() {
        XCTAssertEqual(FFmpegArguments.encoders(for: .audio(.mp3(kbps: 128))), ["libmp3lame"])
        XCTAssertEqual(FFmpegArguments.encoders(for: .audio(.vorbis(kbps: 128))), ["libvorbis"])
        XCTAssertEqual(FFmpegArguments.encoders(for: .audio(.opus(kbps: 128))), ["libopus"])
        XCTAssertEqual(FFmpegArguments.encoders(for: .video(container: "webm", codec: .h264, quality: .balanced, maxHeight: 0, removeAudio: false)),
                       ["libvpx-vp9", "libopus"])
        XCTAssertEqual(FFmpegArguments.encoders(for: .video(container: "mkv", codec: .hevc, quality: .balanced, maxHeight: 0, removeAudio: false)),
                       ["libx264", "aac"])
        XCTAssertEqual(FFmpegArguments.encoders(for: .video(container: "mp4", codec: .hevc, quality: .balanced, maxHeight: 0, removeAudio: true)),
                       ["libx265"])
        XCTAssertNil(FFmpegArguments.encoders(for: .video(container: "flv", codec: .h264, quality: .small, maxHeight: 1080, removeAudio: false)))
        XCTAssertEqual(FFmpegArguments.encoders(for: .mute(container: "avi")), [])
        XCTAssertEqual(FFmpegArguments.encoders(for: .gif(.small)), ["gif"])
    }

    func testProgressProbeAndBannerAreRead() throws {
        XCTAssertEqual(FFmpegArguments.progressSeconds("out_time_us=2500000"), 2.5)
        XCTAssertNil(FFmpegArguments.progressSeconds("out_time_us=N/A"))
        XCTAssertNil(FFmpegArguments.progressSeconds("out_time=00:00:02.500000"))
        XCTAssertEqual(FFmpegArguments.complaint("x\nUnknown encoder 'libfoo'\n\n"), "Unknown encoder 'libfoo'")
        XCTAssertEqual(FFmpegArguments.complaint(""), "ffmpeg")
        let refused = """
        [libopus @ 0x7cecc34a80] Invalid channel layout 5.1(side) for specified mapping family -1.
        [aost#0:0/libopus @ 0x7ced0b8000] [enc:libopus @ 0x7ced009570] Error while opening encoder - maybe incorrect parameters such as bit_rate, rate, width or height.
        [af#0:0 @ 0x7ced0bc000] Error sending frames to consumers: Invalid argument
        [af#0:0 @ 0x7ced0bc000] Task finished with error code: -22 (Invalid argument)
        [af#0:0 @ 0x7ced0bc000] Terminating thread with return code -22 (Invalid argument)
        [aost#0:0/libopus @ 0x7ced0b8000] [enc:libopus @ 0x7ced009570] Could not open encoder before EOF
        [out#0/opus @ 0x7ced00c780] Nothing was written into output file, because at least one of its streams received no packets.
        """
        XCTAssertEqual(FFmpegArguments.complaint(refused), "Invalid channel layout 5.1(side) for specified mapping family -1.")
        XCTAssertEqual(FFmpegArguments.complaint("[out#0/mp3 @ 0x7ced00c780] Error closing file: No space left on device\n"), "Error closing file: No space left on device")
        XCTAssertEqual(FFmpegArguments.complaint("[aost#0:0/aac @ 0x7ced0b8000] [enc:aac @ 0x7ced009570] [x] is wrong"), "[x] is wrong")
        XCTAssertEqual(FFmpegArguments.complaint("Conversion failed!\n"), "Conversion failed!", "better than nothing")

        let json = """
        {"streams": [{"codec_type": "video", "width": 1280, "height": 720, "pix_fmt": "yuv420p10le", "color_primaries": "bt2020",
                      "color_transfer": "arib-std-b67", "color_space": "bt2020nc", "disposition": {"attached_pic": 0}},
                     {"codec_type": "audio", "sample_fmt": "fltp"}],
         "format": {"duration": "12.480000"}}
        """
        XCTAssertEqual(FFmpegArguments.source(probe: Data(json.utf8)),
                       FFmpegArguments.Source(duration: 12.48, hasVideo: true, hasAudio: true, width: 1280, height: 720, pixelFormat: "yuv420p10le",
                                              primaries: "bt2020", transfer: "arib-std-b67", matrix: "bt2020nc", soundTracks: [.init()]))
        let camcorder = """
        {"streams": [{"codec_type": "video", "codec_name": "h264", "field_order": "tt", "width": 1440, "height": 1080},
                     {"codec_type": "audio", "codec_name": "flac", "channels": 6, "sample_fmt": "s32", "bits_per_raw_sample": "24"},
                     {"codec_type": "audio", "codec_name": "aac", "channels": 2, "sample_fmt": "fltp", "disposition": {"default": 1}},
                     {"codec_type": "audio", "codec_name": "apple_apac", "channels": 4},
                     {"codec_type": "audio", "codec_name": "ac3", "channels": 0, "sample_fmt": "fltp"}, {"codec_type": "subtitle"}]}
        """
        let tracks = [FFmpegArguments.SoundTrack(), .init(preferred: true), .init(usable: false), .init(usable: false)]
        XCTAssertEqual(FFmpegArguments.source(probe: Data(camcorder.utf8)),
                       FFmpegArguments.Source(hasVideo: true, hasAudio: true, width: 1440, height: 1080, interlaced: true, channels: 6, hasDeepSound: true,
                                              soundTracks: tracks, hasSubtitles: true), "the first sound track counts")
        func isDeep(_ stream: String) -> Bool? {
            FFmpegArguments.source(probe: Data(#"{"streams": [{"codec_type": "audio", \#(stream)}]}"#.utf8))?.hasDeepSound
        }
        XCTAssertEqual(isDeep(#""codec_name": "pcm_s32le", "sample_fmt": "s32""#), true)
        XCTAssertEqual(isDeep(#""codec_name": "alac", "sample_fmt": "s16p", "bits_per_raw_sample": "16""#), false)
        XCTAssertEqual(isDeep(#""codec_name": "aac", "sample_fmt": "fltp""#), false, "a lossy decoder's floats are not depth")
        XCTAssertEqual(isDeep(#""codec_name": "dts", "sample_fmt": "s32p", "bits_per_raw_sample": "24""#), true, "DTS-HD Master Audio")
        XCTAssertEqual(isDeep(#""codec_name": "dts", "sample_fmt": "fltp""#), false)
        let cover = #"{"streams": [{"codec_type": "audio"}, {"codec_type": "video", "disposition": {"attached_pic": 1}}], "format": {"duration": "3.0"}}"#
        XCTAssertEqual(FFmpegArguments.source(probe: Data(cover.utf8))?.hasVideo, false, "cover art is no picture")
        XCTAssertNil(FFmpegArguments.source(probe: Data("not json".utf8)))

        let banner = """
        Input #0, matroska,webm, from 'file:/x/clip.mkv':
          Duration: 00:01:02.50, start: 0.000000, bitrate: 2915 kb/s
          Stream #0:0: Video: hevc (Main 10), yuv420p10le(tv, bt2020nc/bt2020/arib-std-b67), 640x360 [SAR 1:1 DAR 16:9], 30 fps, 30 tbr
          Stream #0:1(eng): Audio: aac (LC), 44100 Hz, stereo, fltp
        At least one output file must be specified
        """
        let parsed = FFmpegArguments.source(banner: banner)
        XCTAssertEqual(parsed, FFmpegArguments.Source(duration: 62.5, hasVideo: true, hasAudio: true, width: 640, height: 360, pixelFormat: "yuv420p10le",
                                                      primaries: "bt2020", transfer: "arib-std-b67", matrix: "bt2020nc", channels: 2, soundTracks: [.init()]))
        XCTAssertTrue(parsed.isHDR)
        let tape = FFmpegArguments.source(banner: """
          Stream #0:0[0x100]: Video: h264 (High) ([27][0][0][0] / 0x001B), yuv420p(tv, bt709, top first), 1440x1080 [SAR 4:3 DAR 16:9], 25 fps
          Stream #0:1: Audio: flac, 48000 Hz, 5.1(side), s32 (24 bit)
          Stream #0:2[0x3](eng): Audio: aac (LC) (mp4a / 0x6134706D), 44100 Hz, mono, fltp, 69 kb/s (default)
          Stream #0:3[0x4](und): Audio: apple_apac (apac / 0x63617061), 48000 Hz, 4 channels, 68 kb/s
          Stream #0:4[0x102]: Audio: ac3 (AC-3 / 0x332D4341), 0 channels, fltp, start 1.474200
          Stream #0:5(eng): Subtitle: subrip (srt)
        """)
        XCTAssertTrue(tape.interlaced); XCTAssertEqual(tape.channels, 6); XCTAssertTrue(tape.hasDeepSound)
        XCTAssertEqual(tape.soundTracks, tracks); XCTAssertTrue(tape.hasSubtitles); XCTAssertFalse(parsed.hasSubtitles)
        let sdrBanner = "  Stream #0:0: Video: h264 (High), yuv420p(tv, bt709, progressive), 1920x1080, 25 fps\n"
        XCTAssertEqual(FFmpegArguments.source(banner: sdrBanner).transfer, "bt709")
        XCTAssertEqual(FFmpegArguments.source(banner: sdrBanner).hasAudio, false)
        XCTAssertNil(FFmpegArguments.source(banner: "garbage").hasAudio, "nothing said is nothing known")
        XCTAssertEqual(FFmpegArguments.colourNames(primaries: "ITU_R_2020", transfer: "ITU_R_2100_HLG", matrix: "ITU_R_2020").transfer, "arib-std-b67")
    }

    /// Loud, then silent: without an index macOS guesses the length of a file from its first packets.
    func testSoundWithoutAnIndexIsConvertedToItsEnd() async throws {
        let url = fixture.url("yayın.aac"), rate = 44_100.0
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                                                               AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_Variable])
        let second = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(rate)))
        second.frameLength = second.frameCapacity
        for number in 0..<60 {
            for frame in 0..<Int(rate) { second.floatChannelData![0][frame] = number < 10 ? Float.random(in: -0.5...0.5) : 0 }
            try file.write(from: second)
        }
        file.close()
        for target in ["wav", "alac"] {
            let (frames, own) = try read(try await single(fixture.request([url], target: target)).path)
            XCTAssertEqual(frames / own, 60, accuracy: 0.5, target)
        }
        XCTAssertEqual(fixture.notes, [])
    }

    // MARK: Native audio

    func testAWAVBecomesAACALACAIFFAndWAV() async throws {
        let wav = try writeWAV("tone.wav", seconds: 3)
        for (id, codec) in [("m4a", "aac "), ("alac", "alac"), ("aiff", "lpcm")] {
            let url = try await single(try fixture.request([wav], target: id))
            let back = try await read(url)
            XCTAssertEqual(back.codecs[.audio], codec, id)
            XCTAssertEqual(back.duration, 3, accuracy: 0.2, id)
            XCTAssertNil(back.codecs[.video], id)
        }
        let aiff = try await single(try fixture.request([wav], target: "aiff"))
        XCTAssertEqual(try Data(contentsOf: aiff).prefix(4), Data("FORM".utf8))
        let m4a = try await single(try fixture.request([wav], target: "m4a"))
        let back = try await single(try fixture.request([m4a], target: "wav"))
        XCTAssertEqual(try Data(contentsOf: back).prefix(4), Data("RIFF".utf8))
        let wavBack = try await read(back)
        XCTAssertEqual(wavBack.duration, 3, accuracy: 0.2)
    }

    func testTheAACBitrateFollowsTheSetting() async throws {
        let wav = try writeWAV("tone.wav", seconds: 4)
        let low = try await single(try fixture.request([wav], target: "m4a", options: ConversionOptions(audioBitrate: 64)))
        let high = try await single(try fixture.request([wav], target: "m4a", options: ConversionOptions(audioBitrate: 320)))
        XCTAssertLessThan(try size(low) * 3, try size(high))
        let mono = try writeWAV("mono.wav", seconds: 2, rate: 22_050, channels: 1)
        let url = try await single(try fixture.request([mono], target: "m4a", options: ConversionOptions(audioBitrate: 320)))
        let monoBack = try await read(url)
        XCTAssertEqual(monoBack.codecs[.audio], "aac ", "a bitrate too high for mono falls back")
    }

    func testFLACRoundTripKeepsEverySample() async throws {
        let wav = try writeWAV("tone.wav", seconds: 3)
        let flac = try await single(try fixture.request([wav], target: "flac"))
        XCTAssertEqual(try Data(contentsOf: flac).prefix(4), Data("fLaC".utf8))
        let back = try await single(try fixture.request([flac], target: "wav"))
        let (original, copy) = (try samples(wav), try samples(back))
        XCTAssertEqual(original.count, copy.count)
        XCTAssertEqual(zip(original, copy).map { abs($0 - $1) }.max() ?? 1, 0, accuracy: 1e-6)
    }

    func testASoundShorterThanAFLACBlockIsKept() async throws {
        for frames in [100, 882, 4_607, 4_608] {
            let wav = try writeWAV("click\(frames).wav", seconds: (Double(frames) + 0.5) / 44_100, channels: 1)
            let (original, copy) = (try samples(wav), try samples(try await single(try fixture.request([wav], target: "flac"))))
            XCTAssertEqual(original.count, frames)
            XCTAssertEqual(copy, original + [Float](repeating: 0, count: 4_608 - frames), "\(frames) samples, then silence")
        }
    }

    /// A limit on the size of files stands in for the full disk: AVAudioFile reports neither.
    func testAFLACWhoseEndDoesNotFitOnTheDiskIsRefused() async throws {
        let wav = try writeWAV("tone.wav", seconds: 3), whole = try size(try await single(try fixture.request([wav], target: "flac")))
        var usual = rlimit()
        getrlimit(RLIMIT_FSIZE, &usual)
        let handler = signal(SIGXFSZ, SIG_IGN)
        defer { setrlimit(RLIMIT_FSIZE, &usual); signal(SIGXFSZ, handler) }
        for missing in [1, 1_000, 10_000] {
            let request = try fixture.request([wav], target: "flac")
            var limit = usual
            limit.rlim_cur = rlim_t(whole - missing)
            setrlimit(RLIMIT_FSIZE, &limit)
            do {
                _ = try await converter.convert(request, context: fixture.context())
                XCTFail("\(missing) bytes are missing")
            } catch { XCTAssertEqual((error as? CocoaError)?.code, .fileWriteOutOfSpace, "\(missing): \(error)") }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: request.workFolder.path), [])
        }
    }

    func testAFLACHasTheDepthOfItsSource() async throws {
        let wav = try writeWAV("tone.wav", seconds: 1), deep = fixture.url("deep.wav")
        do {
            let file = try AVAudioFile(forWriting: deep, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 24])
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 9_600))
            buffer.frameLength = 9_600
            for frame in 0..<9_600 { buffer.floatChannelData![0][frame] = sinf(Float(frame) * 0.05) * 0.3 }
            try file.write(from: buffer)
            file.close()
        }
        let lossy = try await single(try fixture.request([wav], target: "m4a")), lossless = try await single(try fixture.request([deep], target: "alac"))
        for (source, bits) in [(wav, 16), (lossy, 16), (deep, 24), (lossless, 24)] {
            let flac = try await single(try fixture.request([source], target: "flac"))
            XCTAssertEqual(try depth(flac), bits, source.lastPathComponent)
            if bits == 24 { XCTAssertEqual(try samples(flac), try samples(deep), source.lastPathComponent) }
        }
    }

    func testFLACFromAVideoTakesItsSound() async throws {
        let clip = try await writeClip("clip.mov", width: 320, height: 180, seconds: 2)
        let flac = try await single(try fixture.request([clip], target: "flac"))
        XCTAssertEqual(try read(flac.path).length, 88_200, accuracy: 2_000)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: flac.deletingLastPathComponent().path).count, 1, "the PCM staging file is gone")
    }

    /// Every speaker has a level of its own, so a channel on the wrong speaker shows.
    func testSurroundSoundStaysOnItsSpeakers() async throws {
        let back = kAudioChannelLayoutTag_WAVE_5_1_B, side = kAudioChannelLayoutTag_MPEG_5_1_A
        var sources = [try writeSurround("aac.m4a", kAudioFormatMPEG4AAC, kAudioChannelLayoutTag_MPEG_5_1_D), try writeSurround("side.wav", kAudioFormatLinearPCM, side),
                       try writeSurround("back.wav", kAudioFormatLinearPCM, back), try writeSurround("back.flac", kAudioFormatFLAC, back)]
        if let ffmpeg = try? installedFFmpeg().ffmpeg {
            let ac3 = fixture.url("film.ac3")
            let made = try await ToolProcess.run(ffmpeg, arguments: ["-hide_banner", "-loglevel", "error", "-i", sources[1].path, "-c:a", "ac3", "-b:a", "640k", ac3.path])
            XCTAssertEqual(made.status, 0, made.stderrTail)
            sources.append(ac3)
        }
        for source in sources {
            let original = try levels(source)
            XCTAssertEqual(original.count, 6)
            for (label, level) in Self.surroundLevels { XCTAssertEqual(original[label] ?? 0, level, accuracy: 0.02, "the fixture \(source.lastPathComponent), \(label)") }
            for target in ["wav", "aiff", "flac", "alac"] where target != source.pathExtension {
                let result = try levels(try await single(try fixture.request([source], target: target)))
                XCTAssertEqual(result.count, 6, target)
                for (label, level) in Self.surroundLevels {
                    XCTAssertEqual(result[label] ?? 0, level, accuracy: 0.02, "\(source.lastPathComponent) to \(target), speaker \(label)")
                }
            }
        }
    }

    /// Core Audio has no tag for these six speakers in WAVE order, so the layout names each of them.
    func testALayoutThatNamesEveryChannelBecomesFLAC() async throws {
        let speakers = [kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_Center, kAudioChannelLabel_CenterSurround,
                        kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround]
        let wav = fixture.url("six.wav")
        do {
            let file = try AVAudioFile(forWriting: wav, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 6,
                                                                   AVLinearPCMBitDepthKey: 16, AVChannelLayoutKey: SpeakerLayout.data(speakers)],
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000))
            buffer.frameLength = 48_000
            for channel in 0..<6 { for frame in 0..<48_000 { buffer.floatChannelData![channel][frame] = sinf(Float(frame) * 0.05) * 0.1 * Float(channel + 1) } }
            try file.write(from: buffer)
            file.close()
        }
        let (original, copy) = (try samples(wav), try samples(try await single(try fixture.request([wav], target: "flac"))))
        XCTAssertEqual(original.count, copy.count)
        XCTAssertEqual(zip(original, copy).map { abs($0 - $1) }.max() ?? 1, 0, accuracy: 1e-6)
    }

    func testARingtoneIsTheFirstThirtySecondsAndReadsBack() async throws {
        let wav = try writeWAV("long.wav", seconds: 40, rate: 22_050, channels: 1)
        let request = try fixture.request([wav], target: "m4r")
        let ringtone = try await single(request)
        XCTAssertEqual(ringtone.lastPathComponent, "long.m4r")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: request.workFolder.path), ["long.m4r"])
        let back = try await read(ringtone)
        XCTAssertEqual(back.codecs[.audio], "aac ")
        XCTAssertEqual(back.duration, 30, accuracy: 0.2)
        XCTAssertEqual(fixture.notes, [ringtoneNote])
        let wavAgain = try await single(try fixture.request([ringtone], target: "wav"))
        let wavAgainBack = try await read(wavAgain)
        XCTAssertEqual(wavAgainBack.duration, 30, accuracy: 0.2)
        let shortTone = try await single(try fixture.request([try writeWAV("short.wav", seconds: 3)], target: "m4r"))
        let shortBack = try await read(shortTone)
        XCTAssertEqual(shortBack.duration, 3, accuracy: 0.2)
        XCTAssertEqual(fixture.notes, [ringtoneNote], "a short source has no caveat")
    }

    // MARK: Native video

    func testAClipBecomesMP4WithH264AndAAC() async throws {
        let clip = try await writeClip("clip.mov", width: 640, height: 360, seconds: 2)
        let url = try await single(try fixture.request([clip], target: "mp4"))
        XCTAssertEqual(url.pathExtension, "mp4")
        let back = try await read(url)
        XCTAssertEqual(back.codecs[.video], "avc1")
        XCTAssertEqual(back.codecs[.audio], "aac ")
        XCTAssertEqual(back.duration, 2, accuracy: 0.2)
        XCTAssertEqual(back.size, CGSize(width: 640, height: 360))
        XCTAssertEqual(fixture.progress.last ?? 0, 1, accuracy: 0.02)
        XCTAssertEqual(fixture.progress, fixture.progress.sorted(), "progress only grows")
    }

    func testHEVCIsTaggedHVC1AndMOVIsWritten() async throws {
        let clip = try await writeClip("clip.mp4", width: 640, height: 360, seconds: 1)
        let hevc = try await read(try await single(try fixture.request([clip], target: "mp4.hevc")))
        XCTAssertEqual(hevc.codecs[.video], "hvc1")
        let mov = try await single(try fixture.request([clip], target: "mov", options: ConversionOptions(videoCodec: .hevc)))
        XCTAssertEqual(mov.pathExtension, "mov")
        let movBack = try await read(mov)
        XCTAssertEqual(movBack.codecs[.video], "hvc1")
    }

    func testTheHeightCapScalesDownAndNeverEnlarges() async throws {
        let wide = try await writeClip("wide.mov", width: 960, height: 540, seconds: 1, audio: false)
        let capped = try await read(try await single(try fixture.request([wide], target: "mp4", options: ConversionOptions(videoMaxHeight: 480))))
        XCTAssertEqual(capped.size, CGSize(width: 854, height: 480))
        XCTAssertNil(capped.codecs[.audio])
        let small = try await read(try await single(try fixture.request([wide], target: "mp4.720p")))
        XCTAssertEqual(small.size, CGSize(width: 960, height: 540))
    }

    func testMuteRemovesTheSoundAndKeepsThePicture() async throws {
        let clip = try await writeClip("clip.mov", width: 320, height: 180, seconds: 2)
        let url = try await single(try fixture.request([clip], target: "mute"))
        XCTAssertEqual(url.pathExtension, "mov")
        let back = try await read(url)
        XCTAssertNil(back.codecs[.audio])
        XCTAssertEqual(back.codecs[.video], "avc1")
        XCTAssertEqual(back.duration, 2, accuracy: 0.2)
    }

    func testTheSoundOfAVideoBecomesM4AAndWAV() async throws {
        let clip = try await writeClip("clip.m4v", width: 320, height: 180, seconds: 2)
        for (id, codec) in [("m4a", "aac "), ("wav", "lpcm")] {
            let back = try await read(try await single(try fixture.request([clip], target: id)))
            XCTAssertEqual(back.codecs[.audio], codec, id)
            XCTAssertNil(back.codecs[.video], id)
            XCTAssertEqual(back.duration, 2, accuracy: 0.2, id)
        }
        let quiet = try await writeClip("quiet.mov", width: 320, height: 180, seconds: 1, audio: false)
        try await assertFailure(silent) { try await self.single(try self.fixture.request([quiet], target: "m4a")) }
    }

    func testSoundInAnUnknownCodecIsNotLostSilently() async throws {
        let clip = try await writeClip("clip.mp4", width: 320, height: 180, seconds: 1)
        var data = try Data(contentsOf: clip)
        data.replaceSubrange(try XCTUnwrap(data.range(of: Data("mp4a".utf8))), with: Data("zzzz".utf8))
        let foreign = try fixture.write("foreign.mp4", data)
        let back = try await read(try await single(try fixture.request([foreign], target: "mp4.720p")))
        XCTAssertNil(back.codecs[.audio])
        XCTAssertEqual(fixture.notes, [unheardNote])
        do {
            _ = try await single(try fixture.request([foreign], target: "m4a"))
            XCTFail("there is no decoder for it")
        } catch let failure as ConversionFailure { XCTAssertEqual(failure, ConversionFailure("Bu dönüştürme için %@ gerekli.", detail: "ffmpeg")) }
        // Nothing is said where no sound was asked for, or where there is none.
        _ = try await single(try fixture.request([foreign], target: "mov", options: ConversionOptions(removeAudio: true)))
        _ = try await single(try fixture.request([foreign], target: "mute"))
        let quiet = try await writeClip("quiet.mp4", width: 320, height: 180, seconds: 1, audio: false)
        _ = try await single(try fixture.request([quiet], target: "mov"))
        XCTAssertEqual(fixture.notes, [unheardNote])
        // An ffmpeg that cannot decode it either does not cost the user the picture.
        var helpless = ConversionEnvironment(ffmpeg: try fixture.tool("ffmpeg", "echo 'Decoder not found' >&2; exit 1"), encoders: ["libx264", "aac"])
        let picture = try await read(try await single(try fixture.request([foreign], target: "mp4.720p", environment: helpless)))
        XCTAssertEqual(picture.codecs[.video], "avc1")
        XCTAssertEqual(fixture.notes, [unheardNote, unheardNote])
        helpless.encoders = []
        _ = try await single(try fixture.request([foreign], target: "mp4.720p", environment: helpless))
        XCTAssertEqual(fixture.notes.count, 3)
    }

    func testDatePlaceCameraAndTagsAreKeptOnlyWhenTheUserWantsThem() async throws {
        let clip = try await tagged(try await writeClip("plain.mov", width: 320, height: 180, seconds: 1), as: .mov, "recording.mov", [
            (.quickTimeMetadataCreationDate, "2020-01-02T06:04:05+0300"), (.quickTimeMetadataLocationISO6709, "+41.0082+028.9784+035.000/"),
            (.quickTimeMetadataMake, "Apple"), (.quickTimeMetadataModel, "iPhone 15"), (.quickTimeMetadataTitle, "Boğaz")])
        for target in ["mp4", "mp4.hevc", "compress", "mute"] {
            let url = try await single(try fixture.request([clip], target: target)), kept = try await remarks(url)
            XCTAssertEqual(kept.created?.timeIntervalSince1970, 1_577_934_245, target)
            XCTAssertEqual(try headerDate(url).timeIntervalSince1970, 1_577_934_245, "\(target): the movie header")
            XCTAssertEqual(kept.texts[.commonKeyLocation], "+41.0082+028.9784+035.000/", target)
            XCTAssertEqual(kept.texts[.commonKeyTitle], "Boğaz", target)
            XCTAssertEqual(kept.texts[.commonKeyCreationDate], "2020-01-02T06:04:05+0300", "\(target): with its time zone")
            XCTAssertTrue(kept.all.contains("iPhone 15") && kept.all.contains("Apple"), "\(target): \(kept.all)")
            let stripped = try await single(try fixture.request([clip], target: target, options: ConversionOptions(keepMetadata: false)))
            let rest = try await remarks(stripped)
            XCTAssertEqual(rest.texts, [:], target)
            XCTAssertEqual(rest.all, [], target)
            XCTAssertGreaterThan(try headerDate(stripped).timeIntervalSince1970, 1_700_000_000, target)
        }
    }

    func testTheTagsOfASongAreKeptOnlyWhenTheUserWantsThem() async throws {
        let song = try await tagged(try await single(try fixture.request([try writeWAV("song.wav", seconds: 2)], target: "m4a")), as: .m4a, "tagged.m4a", [
            (.iTunesMetadataSongName, "Şarkı"), (.iTunesMetadataArtist, "Kişi"), (.iTunesMetadataAlbum, "Albüm"), (.iTunesMetadataUserGenre, "Caz"),
            (.iTunesMetadataComposer, "Besteci")])
        for target in ["alac", "m4r"] {
            let kept = try await remarks(try await single(try fixture.request([song], target: target)))
            XCTAssertEqual(kept.texts[.commonKeyTitle], "Şarkı", target); XCTAssertEqual(kept.texts[.commonKeyArtist], "Kişi", target)
            XCTAssertEqual(kept.texts[.commonKeyAlbumName], "Albüm", target)
            XCTAssertTrue(kept.all.contains("Caz") && kept.all.contains("Besteci"), "\(target): \(kept.all)")
            let rest = try await remarks(try await single(try fixture.request([song], target: target, options: ConversionOptions(keepMetadata: false))))
            XCTAssertEqual(rest.texts, [:], target)
        }
        XCTAssertEqual(MediaTags.number("3/9", size: 8), Data([0, 0, 0, 3, 0, 9, 0, 0]))
        XCTAssertEqual(MediaTags.number("2", size: 6), Data([0, 0, 0, 2, 0, 0]))
        XCTAssertNil(MediaTags.number("A1", size: 8))
    }

    func testThreeQualityLevelsGiveClearlyDifferentSizes() async throws {
        let clip = try await writeClip("clip.mov", width: 640, height: 360, seconds: 2, audio: false, bitrate: 8_000_000)
        var sizes: [Int] = []
        for quality in [ConversionQuality.high, .balanced, .small] {
            sizes.append(try size(try await single(try fixture.request([clip], target: "mp4", options: ConversionOptions(videoQuality: quality)))))
        }
        XCTAssertGreaterThan(Double(sizes[0]), Double(sizes[1]) * 1.3, "\(sizes)")
        XCTAssertGreaterThan(Double(sizes[1]), Double(sizes[2]) * 1.3, "\(sizes)")
        let compressed = try await single(try fixture.request([clip], target: "compress"))
        XCTAssertEqual(compressed.pathExtension, "mov")
        XCTAssertLessThan(try size(compressed), try size(clip) / 2)
    }

    func testAnHLGClipBecomesRec709ForH264AndStaysHLGForHEVC() async throws {
        let clip = try await writeClip("hlg.mov", width: 640, height: 360, seconds: 1, audio: false, hlg: true)
        let source = try await read(clip)
        XCTAssertEqual(source.transfer, kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String, "the fixture is HLG")
        let h264 = try await read(try await single(try fixture.request([clip], target: "mp4")))
        XCTAssertEqual(h264.codecs[.video], "avc1")
        XCTAssertEqual(h264.transfer, kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String)
        XCTAssertEqual(h264.primaries, kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String)
        let hevc = try await read(try await single(try fixture.request([clip], target: "mp4.hevc")))
        XCTAssertEqual(hevc.codecs[.video], "hvc1")
        XCTAssertEqual(hevc.transfer, kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
        XCTAssertEqual(hevc.bits, 10)
    }

    func testAnUnreadableFileFails() async throws {
        let broken = try fixture.write("broken.mp4", Data(repeating: 7, count: 4096))
        try await assertFailure(unreadable) { try await self.single(try self.fixture.request([broken], target: "mov")) }
        let noise = try fixture.write("noise.wav", Data(repeating: 1, count: 4096))
        try await assertFailure(unreadable) { try await self.single(try self.fixture.request([noise], target: "flac")) }
    }

    func testASoundThatBreaksOffIsSaidToBeIncomplete() async throws {
        let whole = try Data(contentsOf: try await single(fixture.request([writeWAV("şarkı.wav", seconds: 20)], target: "flac")))
        _ = try await single(fixture.request([try fixture.write("tam.flac", whole)], target: "m4a"))
        XCTAssertEqual(fixture.notes, [])
        // At 8 kHz a single buffer lasts longer than the difference that is let pass.
        for number in 0..<20 { _ = try await single(fixture.request([writeWAV("telefon \(number).wav", seconds: number % 2 == 0 ? 2.048 : 3.072, rate: 8_000, channels: 1)], target: "aiff")) }
        XCTAssertEqual(fixture.notes, [])
        _ = try await single(fixture.request([try fixture.write("yarım.flac", whole.prefix(whole.count / 2))], target: "m4a"))
        XCTAssertEqual(fixture.notes, [incompleteNote])
    }

    // MARK: Native GIF

    func testAPortraitMinuteBecomesAGIFWithinThePixelBudgetWithoutFFmpeg() async throws {
        let clip = try await writeClip("portrait.mov", width: 360, height: 640, seconds: 60, fps: 2, audio: false, bitrate: 600_000)
        let request = try fixture.request([clip], target: "gif", options: ConversionOptions(videoQuality: .high))
        XCTAssertNil(request.environment.ffmpeg)
        let url = try await single(request)
        let (frames, width, height) = try gifShape(url)
        XCTAssertEqual(width, 360); XCTAssertEqual(height, 640)
        XCTAssertLessThanOrEqual(frames * width * height, 40_000_000)
        // 173 frames at 5 fps fill the budget; the 2 fps source repeats each picture, which lengthens it instead.
        XCTAssertEqual(try gifSeconds(url), 34.6, accuracy: 0.3)
        XCTAssertEqual(fixture.notes, [budgetNote])
    }

    func testAShortClipBecomesAGIFAtTenFramesASecond() async throws {
        let clip = try await writeClip("clip.mov", width: 640, height: 360, seconds: 2, audio: false)
        let url = try await single(try fixture.request([clip], target: "gif"))
        let (frames, width, height) = try gifShape(url)
        XCTAssertEqual(frames, 20)
        XCTAssertEqual(width, 480); XCTAssertEqual(height, 270)
        XCTAssertEqual(try gifSeconds(url), 2, accuracy: 0.05)
        XCTAssertEqual(fixture.notes, [])
    }

    func testAFullDiskGivesNoCutOffGIFAndKeepsTheVideo() async throws {
        let clip = try await writeClip("clip.mov", width: 640, height: 360, seconds: 1, audio: false)
        try await fixture.assertWholeOrRefused(on: try fixture.smallDisk(), fixture.engine([converter]), [clip], "gif")
    }

    // MARK: Cancellation

    func testCancellingANativeTranscodeLeavesTheWorkFolderEmpty() async throws {
        let clip = try await writeClip("clip.mov", width: 640, height: 360, seconds: 3)
        for id in ["mp4", "gif", "m4a"] {
            let request = try fixture.request([clip], target: id)
            let result = await cancelledOnFirstProgress(request)
            XCTAssertTrue(isCancellation(result), "\(id): \(result)")
            // macOS takes away its own ".sb-" file a moment later.
            for _ in 0..<500 where try !FileManager.default.contentsOfDirectory(atPath: request.workFolder.path).isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: request.workFolder.path), [], id)
        }
    }

    /// A reader that is stopped while somebody reads from it never lets go, and the row would wait forever. Many
    /// at a time, each cancelled at another moment: one alone gets away with it too often.
    func testACancelledConversionEndsWheneverItIsCancelled() async throws {
        let clip = try await writeClip("clip.mov", width: 640, height: 360, seconds: 3), converter = converter
        for batch in 0..<15 {
            var ends: [XCTestExpectation] = []
            for lane in 0..<8 {
                let request = try fixture.request([clip], target: ["mp4", "m4a", "mov"][(batch + lane) % 3]), ended = XCTestExpectation(description: "\(batch).\(lane)")
                let task = Task.detached {
                    defer { ended.fulfill() }
                    return try await converter.convert(request, context: ConversionContext(isCancelled: { false }, progress: { _ in }))
                }
                let moment = 2_000 + (batch * 8 + lane) * 7_919 % 88_000
                Task.detached { try? await Task.sleep(for: .microseconds(moment)); task.cancel() }
                ends.append(ended)
            }
            guard await XCTWaiter().fulfillment(of: ends, timeout: 15) == .completed else { return XCTFail("batch \(batch): a cancelled conversion never ended") }
        }
    }

    // MARK: ffmpeg runs

    func testFFmpegWritesMP3WebMAndMKV() async throws {
        let environment = try installedFFmpeg()
        let wav = try writeWAV("tone.wav", seconds: 3)
        let mp3 = try await single(try fixture.request([wav], target: "mp3", environment: environment))
        let back = try await read(mp3)
        XCTAssertEqual(back.codecs[.audio], ".mp3")
        XCTAssertEqual(back.duration, 3, accuracy: 0.2)
        let clip = try await writeClip("clip.mov", width: 320, height: 180, seconds: 1)
        let webm = try await single(try fixture.request([clip], target: "webm", environment: environment))
        let webmStreams = try await streams(webm, environment)
        XCTAssertEqual(webmStreams, ["vp9,video", "opus,audio"])
        let mkv = try await single(try fixture.request([clip], target: "mkv", environment: environment))
        let mkvStreams = try await streams(mkv, environment)
        XCTAssertEqual(mkvStreams, ["h264,video", "aac,audio"])
        let muted = try await single(try fixture.request([mkv], target: "mute", environment: environment))
        XCTAssertEqual(muted.pathExtension, "mkv")
        let mutedStreams = try await streams(muted, environment)
        XCTAssertEqual(mutedStreams, ["h264,video"])
        XCTAssertGreaterThan(fixture.progress.count, 0)
    }

    func testAnOggFLACSourceGoesToFFmpegAndIsNeverTruncated() async throws {
        let environment = try installedFFmpeg()
        let wav = try writeWAV("tone.wav", seconds: 5)
        let oga = fixture.url("tone.oga")
        let made = try await ToolProcess.run(try XCTUnwrap(environment.ffmpeg),
                                             arguments: ["-hide_banner", "-loglevel", "error", "-i", wav.path, "-c:a", "flac", "-f", "ogg", oga.path])
        XCTAssertEqual(made.status, 0, made.stderrTail)
        let m4a = try await single(try fixture.request([oga], target: "m4a", environment: environment))
        let m4aBack = try await read(m4a)
        XCTAssertEqual(m4aBack.duration, 5, accuracy: 0.2)
        try await assertFailure(unreadable) { try await self.single(try self.fixture.request([oga], target: "m4a")) }
        // Ogg Opus, by contrast, AVFoundation reads in full: no ffmpeg needed.
        let opus = fixture.url("tone.ogg")
        let opusMade = try await ToolProcess.run(try XCTUnwrap(environment.ffmpeg),
                                                 arguments: ["-hide_banner", "-loglevel", "error", "-i", wav.path, "-c:a", "libopus", "-f", "ogg", opus.path])
        XCTAssertEqual(opusMade.status, 0, opusMade.stderrTail)
        let native = try await single(try fixture.request([opus], target: "m4a"))
        let nativeBack = try await read(native)
        XCTAssertEqual(nativeBack.duration, 5, accuracy: 0.2)
    }

    func testAnFFmpegOnlyVideoBecomesMP4AndAGIF() async throws {
        let environment = try installedFFmpeg()
        let clip = try await writeClip("clip.mov", width: 640, height: 360, seconds: 2)
        let mkv = try await remux(clip, to: "clip.mkv", environment)
        let mp4 = try await read(try await single(try fixture.request([mkv], target: "mp4", environment: environment)))
        XCTAssertEqual(mp4.codecs[.video], "avc1")
        XCTAssertEqual(mp4.codecs[.audio], "aac ")
        XCTAssertEqual(mp4.duration, 2, accuracy: 0.2)
        XCTAssertEqual(mp4.size, CGSize(width: 640, height: 360))
        let small = try await read(try await single(try fixture.request([mkv], target: "mp4", options: ConversionOptions(videoMaxHeight: 480),
                                                                       environment: environment)))
        XCTAssertEqual(small.size, CGSize(width: 640, height: 360), "never enlarged")
        let gif = try await single(try fixture.request([mkv], target: "gif", environment: environment))
        let (frames, width, height) = try gifShape(gif)
        XCTAssertEqual(width, 480); XCTAssertEqual(height, 270)
        XCTAssertEqual(Double(frames), 24, accuracy: 2, "12 fps for balanced")
        let m4r = try await single(try fixture.request([mkv], target: "m4r", environment: environment))
        let m4rBack = try await read(m4r)
        XCTAssertEqual(m4rBack.codecs[.audio], "aac ")
    }

    func testAnHDRSourceOnlyFFmpegOpensStaysTenBitHEVC() async throws {
        let environment = try installedFFmpeg()
        try XCTSkipUnless(environment.encoders.contains("libx265"), "this ffmpeg has no libx265")
        let clip = try await writeClip("hlg.mov", width: 640, height: 360, seconds: 1, audio: false, hlg: true)
        let mkv = try await remux(clip, to: "hlg.mkv", environment)
        let url = try await single(try fixture.request([mkv], target: "mp4", environment: environment))
        let back = try await read(url)
        XCTAssertEqual(back.codecs[.video], "hvc1")
        XCTAssertEqual(back.transfer, kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
        XCTAssertEqual(fixture.notes, [hdrNote])
    }

    func testFFmpegSuppliesTheSoundAVFoundationCannotRead() async throws {
        let environment = try installedFFmpeg()
        var noProbe = environment
        noProbe.ffprobe = nil
        for name in ["film.mp4", "film.mov"] {
            let film = try await made(name, environment, ["-f", "lavfi", "-i", "testsrc=s=320x180:r=30:d=1", "-f", "lavfi", "-i", "sine=r=48000:d=1", "-ac", "2",
                                                          "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "dca", "-strict", "-2"])
            for environment in [environment, noProbe] {
                let small = try await read(try await single(try fixture.request([film], target: "mp4.720p", environment: environment)))
                XCTAssertEqual(small.codecs[.audio], "aac ", name)
                XCTAssertEqual(small.codecs[.video], "avc1", name)
                let sound = try await read(try await single(try fixture.request([film], target: "m4a", environment: environment)))
                XCTAssertEqual(sound.codecs[.audio], "aac ", name)
            }
        }
        XCTAssertEqual(fixture.notes, [])
    }

    func testFurtherSoundTracksComeAlongAndWhatIsLeftOutIsNoted() async throws {
        let environment = try installedFFmpeg()
        try XCTSkipUnless(environment.encoders.isSuperset(of: ["libopus", "libvpx-vp9"]), "this ffmpeg has no libopus or VP9")
        let mkv = try await film("film.mkv", environment, ["-disposition:a", "default"])
        let both = try await AVURLAsset(url: try await single(try fixture.request([mkv], target: "mp4", environment: environment))).loadTracks(withMediaType: .audio)
        var enabled: [Bool] = []
        for track in both { enabled.append(try await track.load(.isEnabled)) }
        XCTAssertEqual(enabled, [true, false], "QuickTime plays all enabled tracks at once")
        let webm = try await streams(try await single(try fixture.request([mkv], target: "webm", environment: environment)), environment)
        XCTAssertEqual(webm, ["vp9,video", "opus,audio", "opus,audio"])
        XCTAssertEqual(fixture.notes, [subtitlesNote, subtitlesNote])

        // The spatial sound of an iPhone: ffmpeg knows its name, but has no decoder for it.
        let mp4 = try await film("film.mp4", environment, ["-c:s", "mov_text"])
        var data = try Data(contentsOf: mp4)
        for (old, new) in [("mp4a", "apac"), ("esds", "none")] {
            data.replaceSubrange(try XCTUnwrap(data.range(of: Data(old.utf8), options: .backwards)), with: Data(new.utf8))
        }
        let spatial = try await streams(try await single(try fixture.request([try fixture.write("iphone.mp4", data)], target: "mkv", environment: environment)), environment)
        XCTAssertEqual(spatial, ["h264,video", "aac,audio"])
        XCTAssertEqual(fixture.notes.suffix(2), [soundsNote, subtitlesNote])

        var noProbe = environment
        noProbe.ffprobe = nil
        let dts = try await film("dts.mp4", environment, ["-c:s", "mov_text", "-strict", "-2", "-c:a", "dca"])
        let unprobed = try await streams(try await single(try fixture.request([dts], target: "mkv", environment: noProbe)), environment)
        XCTAssertEqual(unprobed, ["h264,video", "aac,audio", "aac,audio"])
        XCTAssertEqual(fixture.notes.suffix(2), [subtitlesNote, subtitlesNote])

        // The native way takes the first sound track only.
        let before = fixture.notes.count
        for target in ["mov", "mute", "m4a", "gif"] { _ = try await single(try fixture.request([mp4], target: target)) }
        _ = try await single(try fixture.request([mp4], target: "mov", options: ConversionOptions(removeAudio: true)))
        XCTAssertEqual(Array(fixture.notes.dropFirst(before)), [soundsNote, subtitlesNote, subtitlesNote, subtitlesNote])
    }

    func testAFurtherSoundTrackThatFailsIsLeftOutAndNoted() async throws {
        let environment = try installedFFmpeg()
        let whole = try await film("film.mkv", environment, [])
        let broken = try await made("broken.mkv", environment, ["-i", whole.path, "-map", "0", "-c", "copy", "-bsf:a:1", "noise=amount=1"])
        let wide = try await film("wide.mkv", environment, ["-c:a:1", "pcm_s16le", "-filter:a:1", "aformat=channel_layouts=7.1.4"])
        for source in [broken, wide] {
            let before = fixture.notes.count
            let mp4 = try await streams(try await single(try fixture.request([source], target: "mp4", environment: environment)), environment)
            XCTAssertEqual(mp4, ["h264,video", "aac,audio"], source.lastPathComponent)
            XCTAssertEqual(Array(fixture.notes.dropFirst(before)), [soundsNote, subtitlesNote], source.lastPathComponent)
        }
    }

    func testAC3SurroundAndLoudMonoBecomeOpus() async throws {
        let environment = try installedFFmpeg()
        try XCTSkipUnless(environment.encoders.isSuperset(of: ["libopus", "libvpx-vp9"]), "this ffmpeg has no libopus or VP9")
        let surround = try writeSurround("side.wav", kAudioFormatLinearPCM, kAudioChannelLayoutTag_MPEG_5_1_A)
        let film = try await made("film.mkv", environment, ["-f", "lavfi", "-i", "testsrc=s=320x180:r=30:d=1", "-i", surround.path, "-c:v", "libx264",
                                                            "-c:a", "ac3", "-b:a", "640k"])
        for target in ["webm", "opus"] {
            let url = try await single(try fixture.request([film], target: target, environment: environment))
            let wav = try await made("\(target).wav", environment, ["-i", url.path, "-map", "0:a:0", "-c:a", "pcm_s16le"])
            let result = try levels(wav)
            for (label, level) in Self.surroundLevels { XCTAssertEqual(result[label] ?? 0, level, accuracy: 0.03, "\(target), speaker \(label)") }
        }
        let mono = try writeWAV("mono.wav", seconds: 1, rate: 48_000, channels: 1)
        var noProbe = environment
        noProbe.ffprobe = nil
        for environment in [environment, noProbe] {
            _ = try await single(try fixture.request([mono], target: "opus", options: ConversionOptions(audioBitrate: 320), environment: environment))
        }
    }

    func testDeepSoundOnlyFFmpegOpensKeepsItsBits() async throws {
        let environment = try installedFFmpeg()
        for (name, format, codec, bits) in [("deep", "s32", "flac", 24), ("plain", "s16", "flac", 16), ("lossy", "fltp", "aac", 16)] {
            let source = try await made("\(name).mkv", environment, ["-f", "lavfi", "-i", "sine=r=48000:d=1", "-af", "aformat=\(format)", "-c:a", codec])
            for target in ["wav", "aiff", "flac", "alac"] {
                let url = try await single(try fixture.request([source], target: target, environment: environment))
                XCTAssertEqual(try depth(url), bits, "\(name) to \(target)")
            }
        }
        // AVFoundation tells that there is a sound in this film, but nothing about it.
        let disc = try await made("disc.mp4", environment, ["-f", "lavfi", "-i", "testsrc=s=320x180:d=1", "-f", "lavfi", "-i", "sine=r=48000:d=1", "-pix_fmt", "yuv420p",
                                                            "-af", "aformat=s32", "-strict", "-2", "-c:a", "truehd"])
        var noProbe = environment
        noProbe.ffprobe = nil
        for environment in [environment, noProbe] {
            let url = try await single(try fixture.request([disc], target: "flac", environment: environment))
            XCTAssertEqual(try depth(url), 24)
        }
    }

    func testAGIFOfAnAnamorphicVideoHasTheShapeItIsShownWith() async throws {
        let environment = try installedFFmpeg()
        let clip = try await made("pal.mp4", environment, ["-f", "lavfi", "-i", "testsrc=s=720x576:d=1", "-vf", "setsar=64/45", "-c:v", "libx264", "-pix_fmt", "yuv420p"])
        let (_, width, height) = try gifShape(try await single(try fixture.request([clip], target: "gif", environment: environment)))
        XCTAssertEqual(width, 480); XCTAssertEqual(height, 270)
    }

    func testAnInterlacedRecordingBecomesProgressive() async throws {
        let environment = try installedFFmpeg(), ffmpeg = try XCTUnwrap(environment.ffmpeg)
        let tape = try await made("tape.mts", environment, ["-f", "lavfi", "-i", "testsrc2=s=640x480:d=1:r=50", "-vf", "tinterlace=interleave_top,setfield=tff",
                                                            "-c:v", "libx264", "-flags", "+ilme+ildct", "-x264-params", "tff=1", "-pix_fmt", "yuv420p", "-f", "mpegts"])
        func interlaced(_ url: URL) async throws -> Int {
            let output = try await ToolProcess.run(ffmpeg, arguments: ["-hide_banner", "-nostdin", "-i", url.path, "-vf", "idet", "-f", "null", "-"])
            let counts = output.stderrTail.split(whereSeparator: \.isNewline).last { $0.contains("Multi frame detection") }?.split(separator: " ").compactMap { Int($0) }
            return try XCTUnwrap(counts).prefix(2).reduce(0, +)
        }
        let before = try await interlaced(tape)
        XCTAssertGreaterThan(before, 20, "the fixture is interlaced")
        let after = try await interlaced(try await single(try fixture.request([tape], target: "mp4", environment: environment)))
        XCTAssertLessThan(after, 10, "most of the 25 frames are progressive")
    }

    func testTheTagsOfAnMP3ReachAnM4AAndNotWhenTheyAreUnwanted() async throws {
        let environment = try installedFFmpeg()
        let mp3 = try await made("song.mp3", environment, ["-f", "lavfi", "-i", "sine=d=2", "-c:a", "libmp3lame", "-metadata", "title=Şarkı", "-metadata", "artist=Kişi",
                                                           "-metadata", "track=3/9", "-metadata", "genre=Caz"])
        let kept = try await remarks(try await single(try fixture.request([mp3], target: "m4a")))
        XCTAssertEqual(kept.texts[.commonKeyTitle], "Şarkı"); XCTAssertEqual(kept.texts[.commonKeyArtist], "Kişi")
        XCTAssertTrue(kept.all.contains("Caz"))
        let rest = try await remarks(try await single(try fixture.request([mp3], target: "m4a", options: ConversionOptions(keepMetadata: false))))
        XCTAssertEqual(rest.texts, [:])
        let song = try await tagged(try await single(try fixture.request([mp3], target: "m4a")), as: .m4a, "tagged.m4a", [(.iTunesMetadataSongName, "Şarkı")])
        for keep in [true, false] {
            let url = try await single(try fixture.request([song], target: "mp3", options: ConversionOptions(keepMetadata: keep), environment: environment))
            let back = try await remarks(url)
            XCTAssertEqual(back.texts[.commonKeyTitle], keep ? "Şarkı" : nil)
        }
    }

    func testTheTagsOfAnOggFileReachAnMP3AndNotWhenTheyAreUnwanted() async throws {
        let environment = try installedFFmpeg()
        try XCTSkipUnless(environment.encoders.contains("libopus"), "this ffmpeg has no libopus")
        for (name, codec) in [("song.opus", "libopus"), ("song.ogg", "libopus"), ("song.oga", "flac")] {
            let song = try await made(name, environment, ["-f", "lavfi", "-i", "sine=d=1", "-c:a", codec, "-f", "ogg", "-metadata", "title=Şarkı",
                                                          "-metadata", "artist=Kişi", "-metadata", "genre=Caz"])
            for keep in [true, false] {
                let url = try await single(try fixture.request([song], target: "mp3", options: ConversionOptions(keepMetadata: keep), environment: environment))
                let back = try await remarks(url)
                XCTAssertEqual(Set(back.texts.values), keep ? ["Şarkı", "Kişi", "Caz"] : [], name)
            }
        }
    }

    func testTheAlbumCoverComesAlongAndNotWhenTagsAreUnwanted() async throws {
        let environment = try installedFFmpeg()
        let cover = try await made("cover.png", environment, ["-f", "lavfi", "-i", "testsrc=s=64x64", "-frames:v", "1"])
        let song = ["-f", "lavfi", "-i", "sine=d=1", "-i", cover.path, "-map", "0", "-map", "1", "-c:v", "copy", "-disposition:v", "attached_pic"]
        let m4a = try await made("song.m4a", environment, song), flac = try await made("song.flac", environment, song)
        for (source, target) in [(m4a, "mp3"), (flac, "mp3"), (flac, "m4a"), (flac, "alac")] {
            for keep in [true, false] {
                let url = try await single(try fixture.request([source], target: target, options: ConversionOptions(keepMetadata: keep), environment: environment))
                let picture = try await AVURLAsset(url: url).load(.metadata).first { $0.commonKey == .commonKeyArtwork }?.load(.dataValue)
                XCTAssertEqual(picture, keep ? try Data(contentsOf: cover) : nil, "\(source.lastPathComponent) to \(target)")
            }
        }
        let film = try await made("film.mkv", environment, ["-f", "lavfi", "-i", "testsrc=s=320x180:d=1", "-f", "lavfi", "-i", "sine=d=1", "-c:v", "libx264"])
        let sound = try await streams(try await single(try fixture.request([film], target: "mp3", environment: environment)), environment)
        XCTAssertEqual(sound, ["mp3,audio"], "a film is no cover")
    }

    func testADamagedCoverDoesNotStopTheSong() async throws {
        let environment = try installedFFmpeg()
        let cover = try await made("cover.png", environment, ["-f", "lavfi", "-i", "testsrc=s=64x64", "-frames:v", "1"])
        let song = try await made("song.m4a", environment, ["-f", "lavfi", "-i", "sine=d=1", "-i", cover.path, "-map", "0", "-map", "1", "-c:v", "copy",
                                                            "-disposition:v", "attached_pic", "-metadata", "title=Şarkı"])
        var data = try Data(contentsOf: song)
        let picture = try XCTUnwrap(data.range(of: try Data(contentsOf: cover)))
        data.replaceSubrange(picture, with: Data(count: picture.count))
        let damaged = try fixture.write("damaged.m4a", data)
        var noProbe = environment
        noProbe.ffprobe = nil
        for tools in [environment, noProbe] {
            let mp3 = try await single(try fixture.request([damaged], target: "mp3", environment: tools))
            let back = try await remarks(mp3), sound = try await streams(mp3, environment)
            XCTAssertEqual(back.texts[.commonKeyTitle], "Şarkı")
            XCTAssertEqual(sound, ["mp3,audio"])
        }
    }

    func testAMissingTrackIsReportedBeforeFFmpegRuns() async throws {
        let environment = try installedFFmpeg()
        let quiet = try await writeClip("quiet.mov", width: 320, height: 180, seconds: 1, audio: false)
        let mkv = try await remux(quiet, to: "quiet.mkv", environment)
        try await assertFailure(silent) { try await self.single(try self.fixture.request([mkv], target: "mp3", environment: environment)) }
        var noProbe = environment
        noProbe.ffprobe = nil
        try await assertFailure(silent) { try await self.single(try self.fixture.request([mkv], target: "m4a", environment: noProbe)) }
        let text = try fixture.write("text.mkv", Data("metin".utf8))
        for target in ["mp4", "mp3"] { try await assertFailure(unreadable) { try await self.single(try self.fixture.request([text], target: target, environment: environment)) } }
    }

    func testCancellingFFmpegStopsItAndLeavesTheWorkFolderEmpty() async throws {
        let environment = try installedFFmpeg()
        let clip = try await writeClip("clip.mov", width: 640, height: 360, seconds: 4)
        let request = try fixture.request([clip], target: "webm", options: ConversionOptions(videoQuality: .high), environment: environment)
        let result = await cancelledOnFirstProgress(request)
        XCTAssertTrue(isCancellation(result), "\(result)")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: request.workFolder.path), [])
        XCTAssertEqual(ToolProcess.liveProcessIdentifiers, [])
    }

    // MARK: Helpers

    private func availability(_ target: String, _ source: String, _ environment: ConversionEnvironment) throws -> TargetAvailability {
        converter.availability(of: try fixture.target(target), for: try XCTUnwrap(FormatRegistry.format(id: source)), in: environment)
    }

    private func single(_ request: ConversionRequest) async throws -> URL {
        let urls = try await converter.convert(request, context: fixture.context())
        XCTAssertEqual(urls.count, 1)
        let url = try XCTUnwrap(urls.first)
        XCTAssertEqual(url.deletingLastPathComponent().path, request.workFolder.path)
        XCTAssertGreaterThan(try size(url), 0)
        return url
    }

    private func assertFailure(_ key: String, file: StaticString = #filePath, line: UInt = #line,
                               _ body: @escaping () async throws -> URL) async throws {
        do {
            _ = try await body()
            XCTFail("expected \(key)", file: file, line: line)
        } catch let failure as ConversionFailure {
            XCTAssertEqual(failure.key, key, file: file, line: line)
        }
    }

    private func size(_ url: URL) throws -> Int { try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) }

    private func installedFFmpeg() throws -> ConversionEnvironment {
        let environment = ConversionEnvironment.detect(in: ["/opt/homebrew/bin", "/usr/local/bin"])
        guard environment.ffmpeg != nil else { throw XCTSkip("ffmpeg is not installed") }
        return environment
    }

    private func remux(_ source: URL, to name: String, _ environment: ConversionEnvironment) async throws -> URL {
        let url = fixture.url(name)
        let made = try await ToolProcess.run(try XCTUnwrap(environment.ffmpeg),
                                             arguments: ["-hide_banner", "-loglevel", "error", "-i", source.path, "-map", "0", "-c", "copy", url.path])
        XCTAssertEqual(made.status, 0, made.stderrTail)
        return url
    }

    /// What the installed ffmpeg makes of these arguments.
    private func made(_ name: String, _ environment: ConversionEnvironment, _ arguments: [String]) async throws -> URL {
        let url = fixture.url(name)
        let made = try await ToolProcess.run(try XCTUnwrap(environment.ffmpeg), arguments: ["-hide_banner", "-nostdin", "-loglevel", "error"] + arguments + [url.path])
        XCTAssertEqual(made.status, 0, made.stderrTail)
        return url
    }

    /// A second of film with two sound tracks and subtitles.
    private func film(_ name: String, _ environment: ConversionEnvironment, _ arguments: [String]) async throws -> URL {
        let words = try fixture.write("words.srt", Data("1\n00:00:00,100 --> 00:00:00,900\nMerhaba\n".utf8))
        return try await made(name, environment, ["-f", "lavfi", "-i", "testsrc=s=320x180:r=10:d=1", "-f", "lavfi", "-i", "sine=440:d=1", "-f", "lavfi", "-i", "sine=880:d=1",
                                                  "-i", words.path, "-map", "0", "-map", "1", "-map", "2", "-map", "3", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac"] + arguments)
    }

    /// The tags AVFoundation reads: by common key, and every text except what the writer adds itself.
    private func remarks(_ url: URL) async throws -> (created: Date?, texts: [AVMetadataKey: String], all: [String]) {
        let asset = AVURLAsset(url: url)
        let created = try await asset.load(.creationDate)?.load(.dateValue)
        var texts: [AVMetadataKey: String] = [:], all: [String] = []
        for item in try await asset.load(.metadata) where item.commonKey != .commonKeySoftware && item.keySpace != AVMetadataKeySpace(rawValue: "itlk") {
            guard let text = try await item.load(.stringValue) else { continue }
            all.append(text)
            if let key = item.commonKey, texts[key] == nil { texts[key] = text }
        }
        return (created, texts, all)
    }

    /// The creation time in the movie header, which most programs other than Apple's go by.
    private func headerDate(_ url: URL) throws -> Date {
        let data = try Data(contentsOf: url), header = try XCTUnwrap(data.range(of: Data("mvhd".utf8)))
        XCTAssertEqual(data[header.upperBound], 0, "a version 0 header")
        let seconds = data[(header.upperBound + 4)..<(header.upperBound + 8)].reduce(0) { $0 << 8 | UInt64($1) }
        return Date(timeIntervalSince1970: Double(seconds) - 2_082_844_800)
    }

    /// The level of each speaker, a rear pair counted as the surround pair.
    private func levels(_ url: URL) throws -> [AudioChannelLabel: Double] {
        let file = try AVAudioFile(forReading: url)
        let speakers = SpeakerLayout.rearAsSurround(SpeakerLayout.speakers(of: try XCTUnwrap(file.processingFormat.channelLayout).layout))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let data = try XCTUnwrap(buffer.floatChannelData), middle = Int(buffer.frameLength) / 4..<Int(buffer.frameLength) * 3 / 4
        return Dictionary(uniqueKeysWithValues: speakers.enumerated().map { index, label in
            (label, (2 * middle.reduce(0) { $0 + Double(data[index][$1] * data[index][$1]) } / Double(middle.count)).squareRoot())
        })
    }

    /// "codec,kind" per stream, in file order.
    private func streams(_ url: URL, _ environment: ConversionEnvironment) async throws -> [String] {
        guard let ffprobe = environment.ffprobe else { throw XCTSkip("ffprobe is not installed") }
        let output = try await ToolProcess.run(ffprobe, arguments: ["-v", "error", "-show_entries", "stream=codec_name,codec_type", "-of", "csv=p=0", url.path],
                                               capture: .data(limit: 1 << 20))
        return String(decoding: output.stdout, as: UTF8.self).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Converts with a context that cancels, as the engine does, at the first progress it hears.
    private func cancelledOnFirstProgress(_ request: ConversionRequest) async -> Result<[URL], Error> {
        let canceller = Canceller()
        let context = ConversionContext(isCancelled: { canceller.flag.isSet }, progress: { _ in canceller.fire() })
        let converter = converter
        let task = Task { try await converter.convert(request, context: context) }
        canceller.attach(task)
        return await task.result
    }

    private func isCancellation(_ result: Result<[URL], Error>) -> Bool {
        if case .failure(let error) = result { return error is CancellationError }
        return false
    }

    private final class Canceller: @unchecked Sendable {
        let flag = ConversionFixture.Flag()
        private let lock = NSLock()
        private var task: Task<[URL], Error>?
        private var fired = false

        func attach(_ task: Task<[URL], Error>) { lock.withLock { self.task = task; if fired { task.cancel() } } }
        func fire() {
            flag.set()
            lock.withLock { fired = true; task?.cancel() }
        }
    }

    private struct Readback {
        var duration = 0.0
        var codecs: [AVMediaType: String] = [:]
        var size: CGSize?
        var transfer: String?, primaries: String?
        var bits: Int?
    }

    private func read(_ url: URL) async throws -> Readback {
        let asset = AVURLAsset(url: url)
        let (time, tracks) = try await asset.load(.duration, .tracks)
        var result = Readback(duration: time.seconds)
        for track in tracks {
            let (descriptions, size) = try await track.load(.formatDescriptions, .naturalSize)
            guard let description = descriptions.first else { continue }
            let code = CMFormatDescriptionGetMediaSubType(description)
            result.codecs[track.mediaType] = String(bytes: [24, 16, 8, 0].map { UInt8(code >> $0 & 0xFF) }, encoding: .macOSRoman)
            if track.mediaType == .video {
                result.size = size
                result.transfer = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
                result.primaries = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String
                result.bits = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int
            }
        }
        return result
    }

    private func read(_ path: String) throws -> (length: Double, rate: Double) {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        return (Double(file.length), file.fileFormat.sampleRate)
    }

    /// Every sample of every channel, as floats.
    private func samples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channels = Int(buffer.format.channelCount), frames = Int(buffer.frameLength)
        let data = try XCTUnwrap(buffer.floatChannelData)
        return (0..<channels).flatMap { channel in (0..<frames).map { data[channel][$0] } }
    }

    /// The bits of each sample; a lossless compressed file says them in its flags.
    private func depth(_ url: URL) throws -> Int? {
        let format = try AVAudioFile(forReading: url).fileFormat
        let basic = withExtendedLifetime(format) { format.streamDescription.pointee }
        return basic.mBitsPerChannel > 0 ? Int(basic.mBitsPerChannel) : [1: 16, 2: 20, 3: 24, 4: 32][basic.mFormatFlags]
    }

    private func gifShape(_ url: URL) throws -> (frames: Int, width: Int, height: Int) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        return (CGImageSourceGetCount(source), try XCTUnwrap(properties[kCGImagePropertyPixelWidth] as? Int),
                try XCTUnwrap(properties[kCGImagePropertyPixelHeight] as? Int))
    }

    private func gifSeconds(_ url: URL) throws -> Double {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return (0..<CGImageSourceGetCount(source)).reduce(0) { total, index in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            return total + (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0)
        }
    }

    // MARK: Fixtures

    /// 16-bit PCM written by hand: a chord, so every codec has something to encode.
    @discardableResult
    private func writeWAV(_ name: String, seconds: Double, rate: Int = 44_100, channels: Int = 2) throws -> URL {
        let frames = Int(seconds * Double(rate))
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = frames * channels * 2
        data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + bytes)); data.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(channels)); put(UInt32(rate)); put(UInt32(rate * channels * 2))
        put(UInt16(channels * 2)); put(UInt16(16)); data.append(contentsOf: Array("data".utf8)); put(UInt32(bytes))
        for frame in 0..<frames {
            let time = Double(frame) / Double(rate)
            for channel in 0..<channels {
                let value = 0.3 * sin(2 * .pi * 440 * time) + 0.2 * sin(2 * .pi * (660 + 110 * Double(channel)) * time)
                put(Int16(value * 32_000))
            }
        }
        return try fixture.write(name, data)
    }

    private static let surroundLevels: [AudioChannelLabel: Double] = [
        kAudioChannelLabel_Left: 0.05, kAudioChannelLabel_Right: 0.12, kAudioChannelLabel_Center: 0.19, kAudioChannelLabel_LFEScreen: 0.26,
        kAudioChannelLabel_LeftSurround: 0.33, kAudioChannelLabel_RightSurround: 0.4]

    /// One second of 5.1 in the channel order of `tag`, with a level per speaker and low enough for the LFE.
    private func writeSurround(_ name: String, _ codec: AudioFormatID, _ tag: AudioChannelLayoutTag) throws -> URL {
        let url = fixture.url(name), speakers = SpeakerLayout.rearAsSurround(SpeakerLayout.speakers(of: tag))
        var settings: [String: Any] = [AVFormatIDKey: codec, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 6, AVChannelLayoutKey: SpeakerLayout.data(tag)]
        if codec == kAudioFormatMPEG4AAC { settings[AVEncoderBitRateKey] = 320_000 } else { settings[AVLinearPCMBitDepthKey] = 16 }
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000))
        buffer.frameLength = 48_000
        for (channel, speaker) in speakers.enumerated() {
            let level = Float(try XCTUnwrap(Self.surroundLevels[speaker]))
            for frame in 0..<48_000 { buffer.floatChannelData![channel][frame] = level * sinf(Float(frame) * 2 * .pi * 60 / 48_000) }
        }
        try file.write(from: buffer)
        file.close()
        return url
    }

    /// The same file with these tags, not encoded again.
    private func tagged(_ source: URL, as type: AVFileType, _ name: String, _ tags: [(AVMetadataIdentifier, String)]) async throws -> URL {
        let url = fixture.url(name)
        let session = try XCTUnwrap(AVAssetExportSession(asset: AVURLAsset(url: source), presetName: AVAssetExportPresetPassthrough))
        session.metadata = tags.map { identifier, text in
            let item = AVMutableMetadataItem()
            item.identifier = identifier; item.value = text as NSString; item.extendedLanguageTag = "und"
            return item
        }
        try await session.export(to: url, as: type)
        return url
    }

    /// A clip of moving noise blocks (so bitrates matter), with a tone when `audio` is set. `hlg` writes
    /// 10-bit HEVC tagged BT.2020 / HLG.
    private func writeClip(_ name: String, width: Int, height: Int, seconds: Double, fps: Int = 30, audio: Bool = true,
                           hlg: Bool = false, bitrate: Int = 6_000_000) async throws -> URL {
        let url = fixture.url(name)
        let type: AVFileType = ["mp4": .mp4, "m4v": .m4v][url.pathExtension] ?? .mov
        let writer = try AVAssetWriter(outputURL: url, fileType: type)
        var compression: [String: Any] = [AVVideoAverageBitRateKey: bitrate]
        var settings: [String: Any] = [AVVideoCodecKey: hlg ? AVVideoCodecType.hevc : AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height]
        if hlg {
            compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
            settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                                                   AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                                                   AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
        }
        settings[AVVideoCompressionPropertiesKey] = compression
        let pictures = writer.inputPixelBufferReceiver(for: AVAssetWriterInput(mediaType: .video, outputSettings: settings), pixelBufferAttributes: nil)
        let sound = audio ? writer.inputReceiver(for: AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000])) : nil
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        let lanes = ClipLanes(pictures: pictures, sound: sound)
        let frames = Int(seconds * Double(fps)), samples = Int(seconds * 44_100)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for index in 0..<frames {
                    let frame = try Self.frame(index, width: width, height: height, hlg: hlg)
                    try await lanes.pictures.append(CVReadOnlyPixelBuffer(unsafeBuffer: frame), with: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps)))
                }
                lanes.pictures.finish()
            }
            if let sound = lanes.sound {
                group.addTask {
                    var start = 0
                    while start < samples {
                        let count = min(4_410, samples - start)
                        try await sound.append(try Self.tone(start: start, count: count))
                        start += count
                    }
                    sound.finish()
                }
            }
            try await group.waitForAll()
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? ConversionFixture.Missing(description: "the clip \(name)") }
        return url
    }

    private struct ClipLanes: @unchecked Sendable {
        let pictures: AVAssetWriterInput.PixelBufferReceiver
        let sound: AVAssetWriterInput.SampleBufferReceiver?
    }

    /// A gradient that moves, under fine grain that changes every frame: an encoder can spend few or many
    /// bits on it, so bitrates show. The same for every run.
    private static func frame(_ index: Int, width: Int, height: Int, hlg: Bool) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        let format = hlg ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA
        CVPixelBufferCreate(nil, width, height, format, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        guard let buffer = made else { throw ConversionFixture.Missing(description: "a pixel buffer") }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        func grey(_ x: Int, _ y: Int) -> UInt32 {
            var value = UInt32(truncatingIfNeeded: (x / 2) &* 73_856_093 ^ (y / 2) &* 19_349_663 ^ index &* 83_492_791)
            value ^= value >> 13; value = value &* 0x5BD1_E995; value ^= value >> 15
            return value & 0xFF
        }
        if hlg {
            let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!, lumaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            for y in 0..<height {
                let row = (luma + y * lumaStride).bindMemory(to: UInt16.self, capacity: width)
                for x in 0..<width { row[x] = UInt16(64 + grey(x, y) * 876 / 255) << 6 }
            }
            let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!, chromaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
            for y in 0..<(height / 2) {
                let row = (chroma + y * chromaStride).bindMemory(to: UInt16.self, capacity: width)
                for x in 0..<width { row[x] = UInt16(512) << 6 }
            }
            CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
            CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
            CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
        } else {
            let base = CVPixelBufferGetBaseAddress(buffer)!, stride = CVPixelBufferGetBytesPerRow(buffer)
            for y in 0..<height {
                let row = (base + y * stride).bindMemory(to: UInt32.self, capacity: width)
                for x in 0..<width {
                    let g = UInt32((x + index * 6) % width * 200 / width + 20) + grey(x, y) % 32
                    row[x] = 0xFF00_0000 | g << 16 | g << 8 | g
                }
            }
        }
        return buffer
    }

    /// Interleaved 16-bit stereo at 44.1 kHz, as a ready sample buffer.
    private static func tone(start: Int, count: Int) throws -> CMReadySampleBuffer<CMSampleBuffer.DynamicContent> {
        var basic = AudioStreamBasicDescription(mSampleRate: 44_100, mFormatID: kAudioFormatLinearPCM,
                                                mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                                                mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2,
                                                mBitsPerChannel: 16, mReserved: 0)
        var description: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &basic, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
                                       extensions: nil, formatDescriptionOut: &description)
        let values = (0..<count).flatMap { offset -> [Int16] in
            let value = Int16(10_000 * sin(2 * .pi * 440 * Double(start + offset) / 44_100))
            return [value, value]
        }
        let length = values.count * 2
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil, customBlockSource: nil,
                                           offsetToData: 0, dataLength: length, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let block, let description else { throw ConversionFixture.Missing(description: "an audio buffer") }
        values.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: length) }
        let buffer = try CMSampleBuffer(dataBuffer: block, formatDescription: description, numSamples: count,
                                        presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: 44_100), packetDescriptions: [])
        return CMReadySampleBuffer(unsafeBuffer: buffer)
    }
}
