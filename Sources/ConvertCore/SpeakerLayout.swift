import AudioToolbox
import Foundation

/// Which speaker each channel of a track belongs to. Every codec hands its channels out in an order of its
/// own (AAC starts with the centre, AC-3 puts it second), while WAV, AIFF and FLAC are played in the WAVE
/// order, and Apple Lossless takes only the layouts its format defines.
enum SpeakerLayout {
    /// The WAVE order: front pair, centre, LFE, rear pair, inner front pair, rear centre, sides.
    private static let waveOrder: [AudioChannelLabel] = [
        kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_Center, kAudioChannelLabel_LFEScreen,
        kAudioChannelLabel_RearSurroundLeft, kAudioChannelLabel_RearSurroundRight, kAudioChannelLabel_LeftCenter, kAudioChannelLabel_RightCenter,
        kAudioChannelLabel_CenterSurround, kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround,
        kAudioChannelLabel_LeftSurroundDirect, kAudioChannelLabel_RightSurroundDirect]
    /// The layouts Apple Lossless and AAC take for 3 to 8 channels. Their eight have inner front speakers and only
    /// one pair behind the listener: the usual 7.1, with a rear and a side pair, has no place. (AAC is offered one
    /// for it, but the writer makes it this one and leaves the rear pair silent.)
    private static let losslessTags = [kAudioChannelLayoutTag_MPEG_3_0_B, kAudioChannelLayoutTag_MPEG_4_0_B, kAudioChannelLayoutTag_MPEG_5_0_D,
                                       kAudioChannelLayoutTag_MPEG_5_1_D, kAudioChannelLayoutTag_AAC_6_1, kAudioChannelLayoutTag_MPEG_7_1_B]

    /// The speaker of each channel, in the layout's order. Empty when a channel has none (discrete channels)
    /// or one that is not in the WAVE order (the ceiling, which AVAssetReader hands out as silence when asked
    /// for it by name).
    static func speakers(of layout: UnsafePointer<AudioChannelLayout>) -> [AudioChannelLabel] {
        let labels: [AudioChannelLabel] = switch layout.pointee.mChannelLayoutTag {
        case kAudioChannelLayoutTag_UseChannelDescriptions: described(layout)
        case kAudioChannelLayoutTag_UseChannelBitmap: expanded(kAudioFormatProperty_ChannelLayoutForBitmap, layout.pointee.mChannelBitmap.rawValue)
        case let tag: expanded(kAudioFormatProperty_ChannelLayoutForTag, tag)
        }
        return labels.allSatisfy(waveOrder.contains) && Set(labels).count == labels.count ? labels : []
    }

    static func speakers(of tag: AudioChannelLayoutTag) -> [AudioChannelLabel] {
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = tag
        return speakers(of: &layout)
    }

    static func inWaveOrder(_ speakers: [AudioChannelLabel]) -> [AudioChannelLabel] { waveOrder.filter(speakers.contains) }

    /// The same places with a rear pair called the surround pair, for formats that know only one pair behind
    /// the listener. Unchanged when there are both.
    static func rearAsSurround(_ speakers: [AudioChannelLabel]) -> [AudioChannelLabel] {
        guard !speakers.contains(kAudioChannelLabel_LeftSurround), !speakers.contains(kAudioChannelLabel_RightSurround) else { return speakers }
        return speakers.map {
            $0 == kAudioChannelLabel_RearSurroundLeft ? kAudioChannelLabel_LeftSurround
                : $0 == kAudioChannelLabel_RearSurroundRight ? kAudioChannelLabel_RightSurround : $0
        }
    }

    /// The smallest Apple Lossless or AAC layout with a place for every speaker, and the speakers to read for
    /// it; nil when there is none. A rear pair is read by its own name: a reader asked for the surround pair
    /// leaves it out, while the writer puts it into the surround places (up to 5.1; not in 6.1 or 7.1).
    static func lossless(for speakers: [AudioChannelLabel]) -> (tag: AudioChannelLayoutTag, reading: [AudioChannelLabel])? {
        for tag in losslessTags {
            let places = self.speakers(of: tag)
            let wanted = tag == kAudioChannelLayoutTag_AAC_6_1 || places.count == 8 ? speakers : rearAsSurround(speakers)
            guard Set(wanted).isSubset(of: places) else { continue }
            return (tag, places.map { place in wanted.firstIndex(of: place).map { speakers[$0] } ?? place })
        }
        return nil
    }

    /// A value for `AVChannelLayoutKey` that names every channel.
    static func data(_ speakers: [AudioChannelLabel]) -> Data {
        let start = MemoryLayout<AudioChannelLayout>.offset(of: \.mChannelDescriptions)!, stride = MemoryLayout<AudioChannelDescription>.stride
        var data = Data(count: start + speakers.count * stride)
        data.withUnsafeMutableBytes { raw in
            raw.storeBytes(of: kAudioChannelLayoutTag_UseChannelDescriptions, as: AudioChannelLayoutTag.self)
            raw.storeBytes(of: UInt32(speakers.count), toByteOffset: MemoryLayout<AudioChannelLayout>.offset(of: \.mNumberChannelDescriptions)!, as: UInt32.self)
            for (index, label) in speakers.enumerated() { raw.storeBytes(of: label, toByteOffset: start + index * stride, as: AudioChannelLabel.self) }
        }
        return data
    }

    static func data(_ tag: AudioChannelLayoutTag) -> Data {
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = tag
        return Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
    }

    /// All of it: a layout that names its channels is longer than the struct.
    static func data(_ layout: UnsafePointer<AudioChannelLayout>) -> Data {
        let named = MemoryLayout<AudioChannelLayout>.offset(of: \.mChannelDescriptions)!
            + Int(layout.pointee.mNumberChannelDescriptions) * MemoryLayout<AudioChannelDescription>.stride
        return Data(bytes: layout, count: max(named, MemoryLayout<AudioChannelLayout>.size))
    }

    /// The descriptions follow the struct in memory; Swift sees only the first of them.
    private static func described(_ layout: UnsafePointer<AudioChannelLayout>) -> [AudioChannelLabel] {
        let first = (UnsafeRawPointer(layout) + MemoryLayout<AudioChannelLayout>.offset(of: \.mChannelDescriptions)!)
            .assumingMemoryBound(to: AudioChannelDescription.self)
        return (0..<Int(layout.pointee.mNumberChannelDescriptions)).map { first[$0].mChannelLabel }
    }

    private static func expanded(_ property: AudioFormatPropertyID, _ specifier: UInt32) -> [AudioChannelLabel] {
        var specifier = specifier, size: UInt32 = 0
        guard AudioFormatGetPropertyInfo(property, 4, &specifier, &size) == noErr, size >= MemoryLayout<AudioChannelLayout>.size else { return [] }
        let memory = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioChannelLayout>.alignment)
        defer { memory.deallocate() }
        guard AudioFormatGetProperty(property, 4, &specifier, &size, memory) == noErr else { return [] }
        return described(UnsafePointer(memory.assumingMemoryBound(to: AudioChannelLayout.self)))
    }
}
