import AudioToolbox
import XCTest
@testable import ConvertCore

final class SpeakerLayoutTests: XCTestCase {
    private let left = kAudioChannelLabel_Left, right = kAudioChannelLabel_Right, centre = kAudioChannelLabel_Center, low = kAudioChannelLabel_LFEScreen
    private let sideLeft = kAudioChannelLabel_LeftSurround, sideRight = kAudioChannelLabel_RightSurround
    private let rearLeft = kAudioChannelLabel_RearSurroundLeft, rearRight = kAudioChannelLabel_RearSurroundRight

    func testTheLayoutsOfAACAndAC3AreBroughtIntoWAVEOrder() {
        let aac = SpeakerLayout.speakers(of: kAudioChannelLayoutTag_MPEG_5_1_D), ac3 = SpeakerLayout.speakers(of: kAudioChannelLayoutTag_MPEG_5_1_C)
        XCTAssertEqual(aac, [centre, left, right, sideLeft, sideRight, low])
        XCTAssertEqual(ac3, [left, centre, right, sideLeft, sideRight, low])
        for layout in [aac, ac3] { XCTAssertEqual(SpeakerLayout.inWaveOrder(layout), [left, right, centre, low, sideLeft, sideRight]) }
        XCTAssertEqual(SpeakerLayout.inWaveOrder([centre, left, right, sideLeft, sideRight, rearLeft, rearRight, low]),
                       [left, right, centre, low, rearLeft, rearRight, sideLeft, sideRight])
    }

    func testANamedLayoutIsReadBackAndUnnamedChannelsHaveNoSpeakers() {
        let named = [left, right, centre, low, rearLeft, rearRight]
        SpeakerLayout.data(named).withUnsafeBytes {
            XCTAssertEqual(SpeakerLayout.speakers(of: $0.baseAddress!.assumingMemoryBound(to: AudioChannelLayout.self)), named)
        }
        XCTAssertEqual(SpeakerLayout.speakers(of: kAudioChannelLayoutTag_DiscreteInOrder | 6), [])
        SpeakerLayout.data([left, right, kAudioChannelLabel_VerticalHeightLeft]).withUnsafeBytes {
            XCTAssertEqual(SpeakerLayout.speakers(of: $0.baseAddress!.assumingMemoryBound(to: AudioChannelLayout.self)), [], "ceiling speakers")
        }
    }

    func testAppleLosslessGetsALayoutWithAPlaceForEverySpeaker() throws {
        let rear = try XCTUnwrap(SpeakerLayout.lossless(for: [left, right, centre, low, rearLeft, rearRight]))
        XCTAssertEqual(rear.tag, kAudioChannelLayoutTag_MPEG_5_1_D)
        XCTAssertEqual(rear.reading, [centre, left, right, rearLeft, rearRight, low], "the rear pair is read by its own name")
        let side = try XCTUnwrap(SpeakerLayout.lossless(for: [left, centre, right, sideLeft, sideRight, low]))
        XCTAssertEqual(side.reading, [centre, left, right, sideLeft, sideRight, low])
        let quad = try XCTUnwrap(SpeakerLayout.lossless(for: [left, right, rearLeft, rearRight]))
        XCTAssertEqual(quad.tag, kAudioChannelLayoutTag_MPEG_5_0_D, "four speakers without a centre need five places")
        XCTAssertNil(SpeakerLayout.lossless(for: [left, right, centre, low, rearLeft, rearRight, sideLeft, sideRight]))
    }
}
