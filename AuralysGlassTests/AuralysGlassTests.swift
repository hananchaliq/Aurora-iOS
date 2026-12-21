import AVFoundation
import XCTest
@testable import Aurora

final class AuroraTests: XCTestCase {

    func testSAPISIDHashMatchesDeterministicSHA1() {
        let header = SAPISIDHasher.authorizationHeader(
            sapisid: "TEST_SAPISID_VALUE",
            origin: "https://music.youtube.com",
            timestamp: 1_700_000_000
        )
        XCTAssertTrue(header.hasPrefix("SAPISIDHASH 1700000000_"))
        let hexPart = header.replacingOccurrences(of: "SAPISIDHASH 1700000000_", with: "")
        XCTAssertEqual(hexPart.count, 40)
    }

    func testLRCParserParsesSyncedTimestampsAndMultiTags() {
        let sample = """
        [00:12.50]I didn't want to be the one to forget
        [00:16.250]I thought of everything I'd never regret
        [00:20.00][01:05.50]And we will never be alone again
        """

        let lines = LRCParser.parse(sample)
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(lines[0].timeSeconds ?? -1, 12.5, accuracy: 0.01)
        XCTAssertEqual(lines[1].timeSeconds ?? -1, 16.25, accuracy: 0.01)
        XCTAssertEqual(lines[2].timeSeconds ?? -1, 20.0, accuracy: 0.01)
        XCTAssertEqual(lines[3].timeSeconds ?? -1, 65.5, accuracy: 0.01)
        XCTAssertEqual(lines[3].text, "And we will never be alone again")
    }

    func testSponsorBlockParserExtractsNonMusicSegments() {
        let json = """
        [
          {
            "videoID": "khnokW3Mw24",
            "segments": [
              { "category": "music_offtopic", "segment": [0.0, 14.5] },
              { "category": "sponsor", "segment": [120.0, 145.0] }
            ]
          }
        ]
        """.data(using: .utf8)!

        let segs = SponsorBlockService.parseSegments(from: json, videoId: "khnokW3Mw24")
        XCTAssertEqual(segs.count, 2)
        XCTAssertEqual(segs[0].startSeconds, 0.0, accuracy: 0.01)
        XCTAssertEqual(segs[0].endSeconds, 14.5, accuracy: 0.01)
        XCTAssertEqual(segs[1].category, "sponsor")
    }

    func testListeningStreakComputation() {
        let cal = Calendar(identifier: .gregorian)
        let today = Date()
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        let twoDaysAgo = cal.date(byAdding: .day, value: -2, to: today)!

        let days: Set<String> = [
            ListeningStatsManager.dayKey(for: today),
            ListeningStatsManager.dayKey(for: yesterday),
            ListeningStatsManager.dayKey(for: twoDaysAgo)
        ]

        let result = ListeningStatsManager.computeStreak(activeDays: days, today: today)
        XCTAssertEqual(result.days, 3)
        XCTAssertTrue(result.listenedToday)
    }

    func testAudioStreamSelectorPrefersAVPlayerNativeMP4() {
        let candidates = [
            AudioStreamSelector.AdaptiveFormatCandidate(
                itag: 251,
                url: URL(string: "https://example.com/opus")!,
                mimeType: "audio/webm; codecs=\"opus\"",
                bitrate: 165_000
            ),
            AudioStreamSelector.AdaptiveFormatCandidate(
                itag: 139,
                url: URL(string: "https://example.com/heaac")!,
                mimeType: "audio/mp4; codecs=\"mp4a.40.5\"",
                bitrate: 50_600
            ),
            AudioStreamSelector.AdaptiveFormatCandidate(
                itag: 140,
                url: URL(string: "https://example.com/aac128")!,
                mimeType: "audio/mp4; codecs=\"mp4a.40.2\"",
                bitrate: 131_300
            )
        ]

        let high = AudioStreamSelector.selectBestCandidate(from: candidates, quality: .high)
        XCTAssertEqual(high?.itag, 140)

        let saver = AudioStreamSelector.selectBestCandidate(from: candidates, quality: .dataSaver)
        XCTAssertEqual(saver?.itag, 139)
    }

    func testAudioOnlyHLSExtractorPrefersHighBitrateAudioPlaylist() {
        let manifest = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="233",NAME="Default",DEFAULT=YES,URI="https://manifest.googlevideo.com/api/manifest/hls_playlist/itag/233/file/index.m3u8"
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES,URI="https://manifest.googlevideo.com/api/manifest/hls_playlist/itag/234/file/index.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=600000,AUDIO="234"
        https://manifest.googlevideo.com/api/manifest/hls_playlist/itag/269/file/index.m3u8
        """
        let extractedHigh = AudioStreamSelector.extractAudioOnlyHLSURL(fromManifest: manifest, quality: .high)
        XCTAssertEqual(
            extractedHigh?.absoluteString,
            "https://manifest.googlevideo.com/api/manifest/hls_playlist/itag/234/file/index.m3u8"
        )
        let extractedSaver = AudioStreamSelector.extractAudioOnlyHLSURL(fromManifest: manifest, quality: .dataSaver)
        XCTAssertEqual(
            extractedSaver?.absoluteString,
            "https://manifest.googlevideo.com/api/manifest/hls_playlist/itag/233/file/index.m3u8"
        )
    }

    func testMP4DurationNormalizerZeroesFragmentedMoovDurationsOnly() {
        func makeBox(_ type: String, payload: [UInt8]) -> [UInt8] {
            let size = UInt32(8 + payload.count)
            var out: [UInt8] = [
                UInt8((size >> 24) & 0xFF), UInt8((size >> 16) & 0xFF),
                UInt8((size >> 8) & 0xFF), UInt8(size & 0xFF)
            ]
            out.append(contentsOf: type.utf8)
            out.append(contentsOf: payload)
            return out
        }

        // Build synthetic YouTube fMP4 moov: mvhd(v0, dur=0x008F4004) + mvex + trak(tkhd + mdia(mdhd))
        var mvhdPayload = [UInt8](repeating: 0, count: 24)
        mvhdPayload[16] = 0x00; mvhdPayload[17] = 0x8F; mvhdPayload[18] = 0x40; mvhdPayload[19] = 0x04
        var tkhdPayload = [UInt8](repeating: 0, count: 28)
        tkhdPayload[20] = 0x00; tkhdPayload[21] = 0x8F; tkhdPayload[22] = 0x40; tkhdPayload[23] = 0x04
        var mdhdPayload = [UInt8](repeating: 0, count: 24)
        mdhdPayload[16] = 0x00; mdhdPayload[17] = 0x8F; mdhdPayload[18] = 0x40; mdhdPayload[19] = 0x04

        let mdia = makeBox("mdia", payload: makeBox("mdhd", payload: mdhdPayload))
        let trak = makeBox("trak", payload: makeBox("tkhd", payload: tkhdPayload) + mdia)
        let mvex = makeBox("mvex", payload: [0, 0, 0, 0])
        let moovFrag = makeBox("moov", payload: makeBox("mvhd", payload: mvhdPayload) + mvex + trak)
        let ftyp = makeBox("ftyp", payload: Array("dash".utf8))

        let (patched, didPatch) = MP4DurationNormalizer.normalizeFragmentedMP4Data(Data(ftyp + moovFrag))
        XCTAssertTrue(didPatch)

        // Running again must be idempotent (already zeroed)
        let (_, didPatchTwice) = MP4DurationNormalizer.normalizeFragmentedMP4Data(patched)
        XCTAssertFalse(didPatchTwice)

        // Non-fragmented MP4 (without mvex) must NEVER be touched
        let moovStandard = makeBox("moov", payload: makeBox("mvhd", payload: mvhdPayload) + trak)
        let (_, patchedStandard) = MP4DurationNormalizer.normalizeFragmentedMP4Data(Data(ftyp + moovStandard))
        XCTAssertFalse(patchedStandard)

        // Verify v1 64-bit mvhd/mdhd zeroes duration at offset 24 WITHOUT clobbering mvhd.rate (offset 32 = 0x00010000)!
        var mvhdV1 = [UInt8](repeating: 0, count: 40)
        mvhdV1[0] = 1 // version 1
        mvhdV1[24] = 0x00; mvhdV1[25] = 0x00; mvhdV1[26] = 0x00; mvhdV1[27] = 0x01
        mvhdV1[28] = 0x00; mvhdV1[29] = 0x8F; mvhdV1[30] = 0x40; mvhdV1[31] = 0x04
        mvhdV1[32] = 0x00; mvhdV1[33] = 0x01; mvhdV1[34] = 0x00; mvhdV1[35] = 0x00 // playback rate 1.0
        let moovV1 = makeBox("moov", payload: makeBox("mvhd", payload: mvhdV1) + mvex)
        let (patchedV1, didPatchV1) = MP4DurationNormalizer.normalizeFragmentedMP4Data(Data(ftyp + moovV1))
        XCTAssertTrue(didPatchV1)
        let v1Bytes = [UInt8](patchedV1)
        // ftyp (12B) + moov header (8B) + mvhd header (8B) = 28 -> mvhd content starts at 28
        XCTAssertEqual(Array(v1Bytes[(28 + 24)..<(28 + 32)]), [UInt8](repeating: 0, count: 8))
        XCTAssertEqual(Array(v1Bytes[(28 + 32)..<(28 + 36)]), [0x00, 0x01, 0x00, 0x00], "mvhd v1 rate must stay 1.0")
    }

    func testGuitarChordTranspositionAndFretboardDiagrams() {
        XCTAssertEqual(GuitarChordService.transpose(chord: "G/B", semitones: 2), "A/C#")
        XCTAssertEqual(GuitarChordService.transpose(chord: "F#m7", semitones: -2), "Em7")
        XCTAssertEqual(GuitarChordService.transpose(chord: "Bb", semitones: 2), "C")
        XCTAssertEqual(GuitarChordService.recommendedEasyCCapo(forKey: "D", isMinor: false), 2)
        XCTAssertEqual(GuitarChordService.diagram(for: "Am").frets, [-1, 0, 2, 2, 1, 0])
    }

    func testSpotifyImportURLAndEmbedParser() {
        let target = SpotifyImportService.parseSpotifyTarget(
            from: "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=abc123"
        )
        XCTAssertEqual(target?.kind, "playlist")
        XCTAssertEqual(target?.id, "37i9dQZF1DXcBWIGoYBM5M")

        let sampleHTML = """
        <html><body><script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"state":{"data":{"entity":{"name":"Vibes Malam","trackList":[{"title":"Teh Hijau","subtitle":"Tulus"},{"title":"Instant Crush","subtitle":"Daft Punk"}]}}}}}}</script></body></html>
        """
        let preview = SpotifyImportService.parseEmbedHTML(sampleHTML)
        XCTAssertEqual(preview.title, "Vibes Malam")
        XCTAssertEqual(preview.seeds.count, 2)
        XCTAssertEqual(preview.seeds[0].title, "Teh Hijau")
        XCTAssertEqual(preview.seeds[0].artist, "Tulus")
    }

    func testVisitorDataExtractorParsesSWJSAndWatchConfig() {
        let swPayload = ")]}'\n[[\"CgtCSmVlclNFSXlzWSiE59nYBjIKCgJJRBIEGgAg\", 123]]"
        XCTAssertEqual(
            VisitorDataStore.extractVisitorData(from: swPayload),
            "CgtCSmVlclNFSXlzWSiE59nYBjIKCgJJRBIEGgAg"
        )

        let htmlPayload = #"{"VISITOR_DATA":"CgthczMzZzBuNm9jMCi95tnYBjIKCgJJRBIEGgAg"}"#
        XCTAssertEqual(
            VisitorDataStore.extractVisitorData(from: htmlPayload),
            "CgthczMzZzBuNm9jMCi95tnYBjIKCgJJRBIEGgAg"
        )
    }

    @MainActor
    func testLiquidGlassConfigMatchesExactReferenceDefaults() {
        let config = LiquidGlassConfig()
        config.resetDefaults()
        XCTAssertEqual(config.refraction, 13, accuracy: 0.001)
        XCTAssertEqual(config.chromatic, 6, accuracy: 0.001)
        XCTAssertEqual(config.bezelWidth, 20, accuracy: 0.001)
        XCTAssertEqual(config.barBlur, 7, accuracy: 0.001)
        XCTAssertEqual(config.tintOpacity, 38, accuracy: 0.001)
        XCTAssertEqual(config.saturation, 220, accuracy: 0.001)
        XCTAssertEqual(config.loupePop, 1.08, accuracy: 0.001)
        XCTAssertEqual(config.jelly, 0.82, accuracy: 0.001)
        XCTAssertFalse(config.alwaysShowLens)
        XCTAssertFalse(config.overLight)
        XCTAssertEqual(config.labels, ["Beranda", "Cari", "Pustaka", "Kamu"])
    }

    func testInnerTubeSearchParserExtractsTrack() {
        let sampleJSON: [String: Any] = [
            "contents": [
                "tabbedSearchResultsRenderer": [
                    "tabs": [[
                        "tabRenderer": [
                            "content": [
                                "sectionListRenderer": [
                                    "contents": [[
                                        "musicShelfRenderer": [
                                            "contents": [[
                                                "musicResponsiveListItemRenderer": [
                                                    "playlistItemData": ["videoId": "khnokW3Mw24"],
                                                    "flexColumns": [
                                                        ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": "Instant Crush"]]]]],
                                                        ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": "Daft Punk"], ["text": " • "], ["text": "5:37"]]]]]
                                                    ]
                                                ]
                                            ]]
                                        ]
                                    ]]
                                ]
                            ]
                        ]
                    ]]
                ]
            ]
        ]

        let result = InnerTubeParser.parseSearchResults(from: sampleJSON)
        XCTAssertEqual(result.tracks.count, 1)
        XCTAssertEqual(result.tracks[0].id, "khnokW3Mw24")
        XCTAssertEqual(result.tracks[0].title, "Instant Crush")
        XCTAssertEqual(result.tracks[0].artist, "Daft Punk")
        XCTAssertEqual(result.tracks[0].durationSeconds, 337)
    }

    func testPlayCountParserHandlesIndonesianAndEnglishMetrics() {
        XCTAssertEqual(InnerTubeParser.parsePlayCountEstimate("267 jt pemutaran"), 267_000_000)
        XCTAssertEqual(InnerTubeParser.parsePlayCountEstimate("1,4 M pemutaran"), 1_400_000_000)
        XCTAssertEqual(InnerTubeParser.parsePlayCountEstimate("850 rb pemutaran"), 850_000)
        XCTAssertEqual(InnerTubeParser.parsePlayCountEstimate("15.400 pemutaran"), 15_400)
        XCTAssertEqual(InnerTubeParser.parsePlayCountEstimate("1.2B plays"), 1_200_000_000)
        XCTAssertEqual(InnerTubeParser.parsePlayCountEstimate("45M views"), 45_000_000)
        XCTAssertEqual(InnerTubeParser.parsePlayCountEstimate("920K plays"), 920_000)
        XCTAssertEqual(InnerTubeParser.parsePlayCountEstimate("850,000 views"), 850_000)
        XCTAssertEqual(InnerTubeParser.parsePlayCountEstimate("1,234,567 plays"), 1_234_567)
        // Must NEVER false-positive on artist names containing "play" or "view"
        XCTAssertNil(InnerTubeParser.parsePlayCountEstimate("Tulus"))
        XCTAssertNil(InnerTubeParser.parsePlayCountEstimate("Coldplay • 2002"))
        XCTAssertNil(InnerTubeParser.parsePlayCountEstimate("Playboi Carti 2"))
        XCTAssertNil(InnerTubeParser.parsePlayCountEstimate("Overview 2024"))
    }

    func testSmartQueueCuratorPrioritizesYTMusicHistoryThenPopularHits() {
        let seed = Track(
            id: "seed_1",
            title: "Teh Hijau",
            artist: "Tulus",
            durationSeconds: 213,
            playCountEstimate: 267_000_000
        )
        let historyMatch = Track(
            id: "hist_1",
            title: "Hati-Hati di Jalan",
            artist: "Tulus",
            durationSeconds: 242,
            playCountEstimate: 180_000_000
        )
        let popularRadioHit = Track(
            id: "pop_1",
            title: "Sial",
            artist: "Mahalini",
            durationSeconds: 243,
            playCountEstimate: 140_000_000
        )
        let obscureLowViews = Track(
            id: "junk_1",
            title: "Random Cover",
            artist: "Unknown",
            durationSeconds: 180,
            playCountEstimate: 3_200
        )
        let nonMusicClip = Track(
            id: "clip_1",
            title: "Short Teaser",
            artist: "Channel",
            durationSeconds: 18,
            playCountEstimate: 500_000
        )
        let alreadyPlayedSession = Track(
            id: "recent_sess",
            title: "Monokrom",
            artist: "Tulus",
            durationSeconds: 215,
            playCountEstimate: 210_000_000
        )

        let curated = SmartQueueCurator.curateNextTracks(
            context: SmartQueueCurator.Context(
                seed: seed,
                radioCandidates: [obscureLowViews, nonMusicClip, popularRadioHit, historyMatch, alreadyPlayedSession],
                ytMusicHistory: [historyMatch],
                likedTrackIDs: [],
                localRecent: [],
                recentlyPlayedSessionIDs: [alreadyPlayedSession.id],
                allowJitter: false
            ),
            limit: 10
        )

        // Priority #1: YT Music History match must rank ahead of Priority #2 popular radio hit
        XCTAssertEqual(curated.map(\.id), ["hist_1", "pop_1"])

        // Smart Shuffle keeps seed upfront and pushes recently played session track to the end
        let shuffled = SmartQueueCurator.smartShuffleQueue(
            tracks: [seed, obscureLowViews, historyMatch, alreadyPlayedSession],
            currentTrack: seed,
            ytMusicHistory: [historyMatch],
            likedTrackIDs: [],
            recentlyPlayedSessionIDs: [alreadyPlayedSession.id]
        )
        XCTAssertEqual(shuffled.first?.id, seed.id)
        XCTAssertEqual(shuffled.last?.id, alreadyPlayedSession.id)
    }

    func testParseNextResponseSupportsIndonesianLyricsTabAndWrapperRenderer() {
        let sampleNext: [String: Any] = [
            "contents": [
                "singleColumnMusicWatchNextResultsRenderer": [
                    "tabbedRenderer": [
                        "watchNextTabbedResultsRenderer": [
                            "tabs": [
                                [
                                    "tabRenderer": [
                                        "title": "Berikutnya",
                                        "content": [
                                            "musicQueueRenderer": [
                                                "content": [
                                                    "playlistPanelRenderer": [
                                                        "contents": [
                                                            [
                                                                "playlistPanelVideoWrapperRenderer": [
                                                                    "primaryRenderer": [
                                                                        "playlistPanelVideoRenderer": [
                                                                            "videoId": "abc12345678",
                                                                            "title": ["runs": [["text": "Monokrom"]]],
                                                                            "shortBylineText": ["runs": [["text": "Tulus"]]],
                                                                            "longBylineText": ["runs": [["text": "Tulus • 190 jt pemutaran"]]],
                                                                            "lengthText": ["runs": [["text": "3:35"]]]
                                                                        ]
                                                                    ]
                                                                ]
                                                            ]
                                                        ]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ],
                                [
                                    "tabRenderer": [
                                        "title": "Lirik",
                                        "endpoint": [
                                            "browseEndpoint": ["browseId": "MPLYt_test_123"]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let parsed = InnerTubeParser.parseNextResponse(from: sampleNext)
        XCTAssertEqual(parsed.lyricsBrowseId, "MPLYt_test_123")
        XCTAssertEqual(parsed.upNext.count, 1)
        XCTAssertEqual(parsed.upNext[0].id, "abc12345678")
        XCTAssertEqual(parsed.upNext[0].playCountEstimate, 190_000_000)
    }

    @MainActor
    func testLiquidLoupePhysicsCancelActiveTouchClearsHover() {
        let physics = LiquidLoupePhysics(initialTabIndex: 0)
        physics.updateTrackWidth(360)
        XCTAssertFalse(physics.wantsLoupeRender)
        // Pressing the Mini-Player must NOT wake Metal Loupe (keeps 0% Metal cost during scroll & mini interaction)
        physics.setMiniPlayerPressed(true)
        XCTAssertFalse(physics.wantsLoupeRender)
        physics.setMiniPlayerPressed(false)

        physics.handleDragChanged(localX: 135) { _ in }
        XCTAssertNotNil(physics.hoveredIndex)
        XCTAssertTrue(physics.wantsLoupeRender)
        physics.cancelActiveTouch()
        XCTAssertNil(physics.hoveredIndex)
        // Without morph inflation, cancelling touch settles wantsLoupeRender back to false immediately
        XCTAssertFalse(physics.wantsLoupeRender)

        // External tab switch activates flightBoost -> wantsLoupeRender == true
        physics.syncExternalTabSelection(2)
        XCTAssertTrue(physics.wantsLoupeRender)
    }

    func testLiquidDockUniformsStructAlignment() {
        XCTAssertEqual(MemoryLayout<LiquidDockUniforms>.size, 112)
        XCTAssertEqual(MemoryLayout<LiquidDockUniforms>.stride, 112)
        XCTAssertEqual(MemoryLayout<LiquidDockUniforms>.alignment, 16)
    }

    func testShuffleModeCycleAndSmartPlaylistInterleaving() {
        XCTAssertEqual(ShuffleMode.off.next, .standard)
        XCTAssertEqual(ShuffleMode.standard.next, .smart)
        XCTAssertEqual(ShuffleMode.smart.next, .off)

        let p1 = Track(id: "p1", title: "Lagu 1", artist: "Artis A")
        let p2 = Track(id: "p2", title: "Lagu 2", artist: "Artis B")
        let p3 = Track(id: "p3", title: "Lagu 3", artist: "Artis C")
        let p4 = Track(id: "p4", title: "Lagu 4", artist: "Artis D")
        let s1 = Track(id: "s1", title: "Smart Vibe 1", artist: "Artis E")
        let s2 = Track(id: "s2", title: "Smart Vibe 2", artist: "Artis F")

        let result = SmartQueueCurator.interleaveSmartRecommendations(
            playlistTail: [p1, p2, p3, p4],
            recommendations: [p2, s1, s2], // p2 is already in playlist -> must be deduplicated
            every: 2
        )
        XCTAssertEqual(result.tracks.map(\.id), ["p1", "p2", "s1", "p3", "p4", "s2"])
        XCTAssertEqual(result.injectedIDs, Set(["s1", "s2"]))
    }

    func testViralAuvalysPosterTemplatesAndEvenVideoDimensions() {
        XCTAssertEqual(PosterTemplate.allCases.count, 1)
        XCTAssertEqual(PosterTemplate.allCases.first, .depthCollage)
        for aspect in LyricStoryAspect.allCases {
            XCTAssertEqual(Int(aspect.renderSize.width) % 2, 0)
            XCTAssertEqual(Int(aspect.renderSize.height) % 2, 0)
        }
        let sampleTracks = (1...5).map { Track(id: "t\($0)", title: "Song \($0)", artist: "Artist \($0)") }
        for preset in DepthLayoutPreset.allCases {
            for n in 1...5 {
                let cards = DepthCardItem.buildDefaults(tracks: Array(sampleTracks.prefix(n)), preset: preset)
                XCTAssertEqual(cards.count, n)
                // Every card sits cleanly below the top-center Aurora watermark band!
                XCTAssertTrue(cards.allSatisfy { $0.y >= 0.24 && $0.y <= 0.88 })
            }
        }

        // Verify pure CoreGraphics + CoreImage 3D renderer produces valid even frames across all 3 aspects
        for theme in PosterCardTheme.allCases {
            let rgb = DepthPosterCoreRenderer.themeBaseRGB(theme: theme, artwork: nil)
            XCTAssertGreaterThanOrEqual(rgb.r, 0.0)
            XCTAssertLessThanOrEqual(rgb.r, 1.0)
            XCTAssertGreaterThanOrEqual(rgb.g, 0.0)
            XCTAssertLessThanOrEqual(rgb.g, 1.0)
            XCTAssertGreaterThanOrEqual(rgb.b, 0.0)
            XCTAssertLessThanOrEqual(rgb.b, 1.0)
        }
        let defaultCards = DepthCardItem.buildDefaults(tracks: Array(sampleTracks.prefix(3)), preset: .crownArc)
        for aspect in LyricStoryAspect.allCases {
            let input = DepthPosterCoreRenderer.RenderInput(
                aspect: aspect,
                customBG: nil,
                subjectCutout: nil,
                cards: defaultCards,
                emojis: [PosterEmojiItem(id: "e1", emoji: "✨", x: 0.72, y: 0.30, scale: 1.0, rotation: 8, inFrontOfSubject: true)],
                artworks: [:],
                cardTheme: .auto,
                bgBlur: 0,
                liquidIntensity: 0.8,
                glintIntensity: 0.9,
                subjectDepthShadow: 0.9,
                subjectPopOut: true,
                watermarkImage: nil,
                cardIconImage: nil
            )
            let flat = DepthPosterCoreRenderer.prepareFlatCards(for: input)
            XCTAssertEqual(flat.count, 3)
            let frame = DepthPosterCoreRenderer.renderFrame(
                input: input,
                targetSize: CGSize(width: 270, height: aspect == .square1x1 ? 270 : (aspect == .feed4x5 ? 338 : 480)),
                animPhase: 0.25,
                preRenderedCards: flat
            )
            XCTAssertNotNil(frame)
            XCTAssertEqual(frame?.width, 270)
        }
    }

    func testAuralysAudioEffectTemplatesAndStrictLyricsValidation() {
        XCTAssertEqual(AudioEffectTemplate.allCases.count, 12)
        XCTAssertTrue(AudioEffectTemplate.audio8D.spatial8D)
        XCTAssertGreaterThan(AudioEffectTemplate.slowedReverb.reverbWet, 0.3)
        XCTAssertLessThan(AudioEffectTemplate.slowedReverb.rate, 0.9)

        let syncedSample = "[00:10.00]Line 1\n[00:15.00]Line 2\n[00:20.00]Line 3\n[00:25.00]Line 4"
        // Instrumentals must NEVER pass strict lyrics validation
        XCTAssertTrue(LRCParser.isInstrumentalTrackTitle("bye (instrumental slowed)"))
        XCTAssertFalse(
            LRCParser.evaluateCandidate(
                rawTitle: "bye (instrumental slowed)",
                rawArtist: "Altare",
                trackDuration: 205,
                candidateTitle: "Bye",
                candidateArtist: "Altare",
                candidateDuration: 205,
                candidateInstrumental: false,
                syncedLyrics: syncedSample
            ).valid
        )
        // Wrong artist/title rejected
        XCTAssertFalse(
            LRCParser.evaluateCandidate(
                rawTitle: "Blinding Lights",
                rawArtist: "The Weeknd",
                trackDuration: 200,
                candidateTitle: "Random Song",
                candidateArtist: "Other Band",
                candidateDuration: 200,
                candidateInstrumental: false,
                syncedLyrics: syncedSample
            ).valid
        )
        // Exact match passes
        XCTAssertTrue(
            LRCParser.evaluateCandidate(
                rawTitle: "Blinding Lights",
                rawArtist: "The Weeknd",
                trackDuration: 200,
                candidateTitle: "Blinding Lights",
                candidateArtist: "The Weeknd",
                candidateDuration: 201,
                candidateInstrumental: false,
                syncedLyrics: syncedSample
            ).valid
        )

        // Slowed upload duration scaling stretches synced LRC timestamps proportionally
        let raw = [
            LyricLine(id: 0, timeSeconds: 10, text: "A"),
            LyricLine(id: 1, timeSeconds: 100, text: "B")
        ]
        let scaled = LRCParser.scaleSyncedLines(raw, lrcDuration: 180, trackDuration: 240)
        XCTAssertEqual(scaled[1].timeSeconds ?? 0, 133.33, accuracy: 0.2)

        // Tier 2 relaxed fuzzy match accepts regional/uploader mismatches while rejecting explicit instrumentals
        let relaxedPass = LRCParser.evaluateRelaxedCandidate(
            rawTitle: "Blinding Lights (Live Audio)",
            rawArtist: "Music Uploads Channel",
            trackDuration: 222,
            candidateTitle: "Blinding Lights",
            candidateArtist: "The Weeknd",
            candidateDuration: 200,
            candidateInstrumental: false,
            syncedLyrics: syncedSample,
            plainLyrics: nil
        )
        XCTAssertTrue(relaxedPass.valid)
        XCTAssertTrue(relaxedPass.isSynced)

        let relaxedInstrumental = LRCParser.evaluateRelaxedCandidate(
            rawTitle: "Blinding Lights (Instrumental)",
            rawArtist: "The Weeknd",
            trackDuration: 200,
            candidateTitle: "Blinding Lights",
            candidateArtist: "The Weeknd",
            candidateDuration: 200,
            candidateInstrumental: false,
            syncedLyrics: syncedSample,
            plainLyrics: nil
        )
        XCTAssertFalse(relaxedInstrumental.valid)

        let plainLines = LRCParser.parsePlainLines("Line one\n\nLine two\nLine three\nLine four")
        XCTAssertEqual(plainLines.count, 4)
        XCTAssertNil(plainLines[0].timeSeconds)
    }

    func testAuroraCloudSyncVaultEncodeDecodeAndConflictFreeMerge() {
        let tA = Track(id: "a", title: "Song A", artist: "Artist A", durationSeconds: 200)
        let tB = Track(id: "b", title: "Song B", artist: "Artist B", durationSeconds: 180)
        let local = PersistedStatsBlob(
            history: [],
            trackStats: ["a": TrackPlayStat(track: tA, playCount: 3, totalSeconds: 600, lastPlayedAt: Date(timeIntervalSince1970: 1000))],
            activeDayKeys: ["2026-12-06", "2026-12-07"],
            localPlaylists: [LocalPlaylist(id: "pl1", title: "Chill", tracks: [tA], isSyncedWithYTMusic: false, remotePlaylistId: nil, createdAt: Date(timeIntervalSince1970: 100))]
        )
        let remoteBlob = PersistedStatsBlob(
            history: [],
            trackStats: [
                "a": TrackPlayStat(track: tA, playCount: 8, totalSeconds: 1400, lastPlayedAt: Date(timeIntervalSince1970: 2000)),
                "b": TrackPlayStat(track: tB, playCount: 2, totalSeconds: 360, lastPlayedAt: Date(timeIntervalSince1970: 2100))
            ],
            activeDayKeys: ["2026-12-05", "2026-12-07", "2026-12-08"],
            localPlaylists: [LocalPlaylist(id: "pl2", title: "Night", tracks: [tB], isSyncedWithYTMusic: false, remotePlaylistId: nil, createdAt: Date(timeIntervalSince1970: 200))]
        )
        let payload = AuroraCloudSync.buildPayload(from: remoteBlob)
        let encoded = AuroraCloudSync.encode(payload)
        XCTAssertNotNil(encoded)
        let decoded = AuroraCloudSync.decode(from: encoded ?? "")
        XCTAssertNotNil(decoded)
        let merged = AuroraCloudSync.merge(local: local, remote: decoded!)
        XCTAssertEqual(merged.activeDayKeys.count, 4)
        XCTAssertEqual(merged.trackStats["a"]?.playCount, 8)
        XCTAssertEqual(merged.trackStats["b"]?.playCount, 2)
        XCTAssertEqual(merged.localPlaylists.count, 2)
    }

    func testStreamCandidateOrderingPrefersDirectMP4WhenDSPActive() {
        let now = Date().addingTimeInterval(3600)
        let hls = ResolvedAudioStream(
            url: URL(string: "https://manifest.googlevideo.com/hls/audio.m3u8")!,
            mimeType: "application/x-mpegURL",
            bitrate: 128_000,
            expiresAt: now,
            userAgent: "TestUA",
            isHLS: true,
            isProgressiveFallback: false,
            clientLabel: "VISIONOS-HLS"
        )
        let direct140 = ResolvedAudioStream(
            url: URL(string: "https://rr1.googlevideo.com/videoplayback?itag=140")!,
            mimeType: "audio/mp4; codecs=\"mp4a.40.2\"",
            bitrate: 131_000,
            expiresAt: now,
            userAgent: "TestUA",
            isHLS: false,
            isProgressiveFallback: false,
            clientLabel: "VISIONOS"
        )
        let progressive18 = ResolvedAudioStream(
            url: URL(string: "https://rr1.googlevideo.com/videoplayback?itag=18")!,
            mimeType: "video/mp4",
            bitrate: 96_000,
            expiresAt: now,
            userAgent: "TestUA",
            isHLS: false,
            isProgressiveFallback: true,
            clientLabel: "PRODUCER"
        )

        // Default (DSP bypassed): HLS first, then direct adaptive MP4, then progressive
        let defaultOrder = AudioStreamSelector.orderedCandidates([hls, direct140, progressive18, hls], preferDirectForDSP: false)
        XCTAssertEqual(defaultOrder.count, 3)
        XCTAssertTrue(defaultOrder[0].isHLS)
        XCTAssertFalse(defaultOrder[1].isHLS)
        XCTAssertFalse(defaultOrder[1].isProgressiveFallback)
        XCTAssertTrue(defaultOrder[2].isProgressiveFallback)

        // DSP Active: Direct adaptive audio/mp4 MUST rank ahead of HLS so MTAudioProcessingTap attaches,
        // while keeping HLS as resilient fallback.
        let dspOrder = AudioStreamSelector.orderedCandidates([hls, progressive18, direct140], preferDirectForDSP: true)
        XCTAssertEqual(dspOrder.count, 3)
        XCTAssertEqual(dspOrder[0].url, direct140.url)
        XCTAssertEqual(dspOrder[1].url, progressive18.url)
        XCTAssertTrue(dspOrder[2].isHLS)

        // HLS-only fallback remains available even when preferDirectForDSP == true
        let hlsOnly = AudioStreamSelector.orderedCandidates([hls], preferDirectForDSP: true)
        XCTAssertEqual(hlsOnly.count, 1)
        XCTAssertTrue(hlsOnly[0].isHLS)
    }

    func testAuroraCloudSyncPreservesRemotePlaylistIdAndLegacyV1Compatibility() {
        let track = Track(id: "t1", title: "Monokrom", artist: "Tulus", durationSeconds: 215)
        let syncedPL = LocalPlaylist(
            id: "PL_remote_abc",
            title: "Favorit Malam",
            tracks: [track],
            isSyncedWithYTMusic: true,
            remotePlaylistId: "PL_remote_abc",
            createdAt: Date(timeIntervalSince1970: 500)
        )
        let localOnlyPL = LocalPlaylist(
            id: "local_only_1",
            title: "Offline Mix",
            tracks: [track],
            isSyncedWithYTMusic: false,
            remotePlaylistId: nil,
            createdAt: Date(timeIntervalSince1970: 400)
        )

        let sourceBlob = PersistedStatsBlob(
            history: [],
            trackStats: [:],
            activeDayKeys: ["2026-12-10"],
            localPlaylists: [syncedPL, localOnlyPL]
        )
        let payload = AuroraCloudSync.buildPayload(from: sourceBlob)
        let encoded = AuroraCloudSync.encode(payload)
        XCTAssertNotNil(encoded)
        let decoded = AuroraCloudSync.decode(from: encoded ?? "")
        XCTAssertNotNil(decoded)

        let emptyLocal = PersistedStatsBlob(history: [], trackStats: [:], activeDayKeys: [], localPlaylists: [])
        let merged = AuroraCloudSync.merge(local: emptyLocal, remote: decoded!)
        let mergedSynced = merged.localPlaylists.first(where: { $0.id == "PL_remote_abc" })
        let mergedLocal = merged.localPlaylists.first(where: { $0.id == "local_only_1" })
        XCTAssertEqual(mergedSynced?.remotePlaylistId, "PL_remote_abc")
        XCTAssertEqual(mergedSynced?.isSyncedWithYTMusic, true)
        XCTAssertNil(mergedLocal?.remotePlaylistId)
        XCTAssertEqual(mergedLocal?.isSyncedWithYTMusic, false)

        // Existing local playlist without remotePlaylistId gets upgraded when remote carries rpid
        let localWithoutRpid = PersistedStatsBlob(
            history: [],
            trackStats: [:],
            activeDayKeys: [],
            localPlaylists: [
                LocalPlaylist(
                    id: "PL_remote_abc",
                    title: "Favorit Malam",
                    tracks: [],
                    isSyncedWithYTMusic: false,
                    remotePlaylistId: nil,
                    createdAt: Date(timeIntervalSince1970: 500)
                )
            ]
        )
        let upgraded = AuroraCloudSync.merge(local: localWithoutRpid, remote: decoded!)
        let upgradedPL = upgraded.localPlaylists.first(where: { $0.id == "PL_remote_abc" })
        XCTAssertEqual(upgradedPL?.remotePlaylistId, "PL_remote_abc")
        XCTAssertEqual(upgradedPL?.isSyncedWithYTMusic, true)

        // Legacy AURORA_SYNC_V1 JSON without "rpid" field must still decode cleanly
        let legacyJSON = #"{"v":1,"updatedAt":1700000000000,"activeDayKeys":["2026-12-01"],"totalSeconds":120,"topTracks":[],"playlists":[{"id":"legacy_pl","title":"Old Sync","createdAt":1700000000000,"tracks":[]}]}"#
        let legacyWire = AuroraCloudSync.prefix + Data(legacyJSON.utf8).base64EncodedString()
        let legacyDecoded = AuroraCloudSync.decode(from: legacyWire)
        XCTAssertNotNil(legacyDecoded)
        XCTAssertEqual(legacyDecoded?.playlists.first?.id, "legacy_pl")
        XCTAssertNil(legacyDecoded?.playlists.first?.rpid)
    }

    func testAudioDSPParametersBypassAndSoftLimiterSafety() {
        var params = AudioDSPParameters()
        XCTAssertTrue(params.isBypassed)
        XCTAssertFalse(params.isDSPActive)

        // Each DSP control flips isDSPActive independently
        params.g0 = 6.0
        XCTAssertFalse(params.isBypassed)
        XCTAssertTrue(params.isDSPActive)

        params = AudioDSPParameters()
        params.spatial8DEnabled = true
        XCTAssertTrue(params.isDSPActive)

        params = AudioDSPParameters()
        params.reverbWet = 0.25
        XCTAssertTrue(params.isDSPActive)

        params = AudioDSPParameters()
        params.toneFilterMode = .lofi
        XCTAssertTrue(params.isDSPActive)

        params.toneFilterMode = .underwater
        XCTAssertTrue(params.isDSPActive)

        // Soft limiter: linear within knee [-0.78, 0.78], smooth monotonic compression above knee, bounded < 1.0
        XCTAssertEqual(AudioEQTapProcessor.softLimit(0.5), 0.5, accuracy: 0.0001)
        XCTAssertEqual(AudioEQTapProcessor.softLimit(-0.6), -0.6, accuracy: 0.0001)

        let hot1 = AudioEQTapProcessor.softLimit(1.2)
        let hot2 = AudioEQTapProcessor.softLimit(3.5)
        let hotNeg = AudioEQTapProcessor.softLimit(-3.5)
        XCTAssertGreaterThan(hot1, 0.78)
        XCTAssertLessThan(hot1, hot2)
        XCTAssertLessThan(hot2, 0.99)
        XCTAssertEqual(hotNeg, -hot2, accuracy: 0.0001)
        XCTAssertEqual(AudioEQTapProcessor.softLimit(.nan), 0)
        XCTAssertEqual(AudioEQTapProcessor.softLimit(.infinity), 0)
    }

    func testListeningThresholdAndExtendedMP4NormalizerWindow() throws {
        // Real listening threshold: >= 15s for normal songs, >= 40% for tracks shorter than 38s
        XCTAssertEqual(AudioPlayerEngine.playCountThresholdSeconds(forTrackDuration: 210), 15.0, accuracy: 0.001)
        XCTAssertEqual(AudioPlayerEngine.playCountThresholdSeconds(forTrackDuration: 38), 15.0, accuracy: 0.001)
        XCTAssertEqual(AudioPlayerEngine.playCountThresholdSeconds(forTrackDuration: 30), 12.0, accuracy: 0.001)
        XCTAssertEqual(AudioPlayerEngine.playCountThresholdSeconds(forTrackDuration: 0), 15.0, accuracy: 0.001)

        // Verify MP4DurationNormalizer handles moov box located well past 64 KB (> 80 KB padding)
        func makeBox(_ type: String, payload: [UInt8]) -> [UInt8] {
            let size = UInt32(8 + payload.count)
            var out: [UInt8] = [
                UInt8((size >> 24) & 0xFF), UInt8((size >> 16) & 0xFF),
                UInt8((size >> 8) & 0xFF), UInt8(size & 0xFF)
            ]
            out.append(contentsOf: type.utf8)
            out.append(contentsOf: payload)
            return out
        }

        var mvhdPayload = [UInt8](repeating: 0, count: 24)
        mvhdPayload[16] = 0x00; mvhdPayload[17] = 0x8F; mvhdPayload[18] = 0x40; mvhdPayload[19] = 0x04
        let ftyp = makeBox("ftyp", payload: Array("dash".utf8))
        let freePadding = makeBox("free", payload: [UInt8](repeating: 0, count: 80_000))
        let mvex = makeBox("mvex", payload: [0, 0, 0, 0])
        let moov = makeBox("moov", payload: makeBox("mvhd", payload: mvhdPayload) + mvex)

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aurora_test_extended_moov_\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        try Data(ftyp + freePadding + moov).write(to: tempURL)

        XCTAssertTrue(MP4DurationNormalizer.normalizeFragmentedMP4File(at: tempURL))
        XCTAssertFalse(MP4DurationNormalizer.normalizeFragmentedMP4File(at: tempURL))
    }

    func testAuroraCloudSyncV2RawDeflateRoundTripAndLegacyV1Decoding() {
        let t1 = Track(id: "vid1", title: "Monokrom", artist: "Tulus", durationSeconds: 215, thumbnailURL: URL(string: "https://i.ytimg.com/vi/vid1/hqdefault.jpg"))
        let t2 = Track(id: "vid2", title: "Instant Crush", artist: "Daft Punk", durationSeconds: 337, thumbnailURL: URL(string: "https://i.ytimg.com/vi/vid2/hqdefault.jpg"))

        let historyEntries = (0..<20).map { idx in
            PlayHistoryEntry(
                id: "h_\(idx)",
                track: idx % 2 == 0 ? t1 : t2,
                playedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(idx * 180)),
                listenedSeconds: 120
            )
        }
        let playlist = LocalPlaylist(
            id: "pl_v2_1",
            title: "Malam Tenang",
            tracks: [t1, t2],
            isSyncedWithYTMusic: true,
            remotePlaylistId: "PL_remote_v2",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_005_000)
        )
        let blob = PersistedStatsBlob(
            history: historyEntries,
            trackStats: [
                "vid1": TrackPlayStat(track: t1, playCount: 12, totalSeconds: 2400, lastPlayedAt: Date(timeIntervalSince1970: 1_700_003_600)),
                "vid2": TrackPlayStat(track: t2, playCount: 7, totalSeconds: 1800, lastPlayedAt: Date(timeIntervalSince1970: 1_700_003_000))
            ],
            activeDayKeys: ["2026-12-08", "2026-12-09", "2026-12-10"],
            localPlaylists: [playlist],
            deletedPlaylistIds: ["pl_deleted_old"],
            removedPlaylistTracks: ["pl_v2_1": ["removed_vid_x"]]
        )

        let payload = AuroraCloudSync.buildPayload(from: blob)
        let encoded = AuroraCloudSync.encode(payload)
        XCTAssertNotNil(encoded)
        XCTAssertTrue(encoded?.hasPrefix(AuroraCloudSync.prefixV2) == true)
        XCTAssertLessThanOrEqual(encoded?.count ?? 9999, 4600)

        // Verify Raw Deflate actually compresses significantly compared to uncompressed Base64 JSON
        if let rawJSON = try? JSONEncoder().encode(payload), let encoded {
            let uncompressedLen = AuroraCloudSync.prefixV2.count + rawJSON.base64EncodedString().count
            XCTAssertLessThan(encoded.count, uncompressedLen)
        }

        let decoded = AuroraCloudSync.decode(from: encoded ?? "")
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.v, 2)
        XCTAssertEqual(decoded?.history.count, 20)
        XCTAssertEqual(decoded?.playlists.first?.id, "pl_v2_1")
        XCTAssertEqual(decoded?.playlists.first?.rpid, "PL_remote_v2")
        XCTAssertNotNil(decoded?.playlists.first?.updatedAt)
        XCTAssertEqual(decoded?.deletedPlaylistIds, ["pl_deleted_old"])
        XCTAssertEqual(decoded?.removedPlaylistTracks["pl_v2_1"], ["removed_vid_x"])

        // Legacy AURORA_SYNC_V1 uncompressed payload must still decode seamlessly into PayloadV2
        let legacyJSON = #"{"v":1,"updatedAt":1700000000000,"activeDayKeys":["2026-12-09","2026-12-10"],"totalSeconds":420,"topTracks":[],"playlists":[{"id":"legacy_1","title":"V1 Mix","createdAt":1700000000000,"tracks":[]}]}"#
        let legacyWire = AuroraCloudSync.prefixV1 + Data(legacyJSON.utf8).base64EncodedString()
        let decodedLegacy = AuroraCloudSync.decode(from: legacyWire)
        XCTAssertNotNil(decodedLegacy)
        XCTAssertEqual(decodedLegacy?.activeDayKeys, ["2026-12-09", "2026-12-10"])
        XCTAssertEqual(decodedLegacy?.playlists.first?.id, "legacy_1")
        XCTAssertTrue(decodedLegacy?.history.isEmpty == true)
    }

    func testCrossOSStreakFormulaReturnsZeroWhenEmptyOrBroken() {
        // Empty set MUST return 0 (never max(1, ...))
        XCTAssertEqual(AuroraCloudSync.computeStreakFromDayKeys([], todayKey: "2026-12-10"), 0)

        // Broken streak (last played 2 days ago) MUST return 0
        XCTAssertEqual(
            AuroraCloudSync.computeStreakFromDayKeys(["2026-12-06", "2026-12-07", "2026-12-08"], todayKey: "2026-12-10"),
            0
        )

        // Active yesterday + 2 days ago (not yet listened today) -> 2
        XCTAssertEqual(
            AuroraCloudSync.computeStreakFromDayKeys(["2026-12-08", "2026-12-09"], todayKey: "2026-12-10"),
            2
        )

        // Active 5 consecutive days ending today -> 5
        XCTAssertEqual(
            AuroraCloudSync.computeStreakFromDayKeys(
                ["2026-12-06", "2026-12-07", "2026-12-08", "2026-12-09", "2026-12-10"],
                todayKey: "2026-12-10"
            ),
            5
        )

        // Gap breaks streak cleanly at 2
        XCTAssertEqual(
            AuroraCloudSync.computeStreakFromDayKeys(["2026-12-04", "2026-12-09", "2026-12-10"], todayKey: "2026-12-10"),
            2
        )
    }

    func testAuroraCloudSyncHistoryMergeDeduplicationAndTombstones() {
        let tA = Track(id: "tA", title: "Song A", artist: "Artist A", durationSeconds: 200)
        let tB = Track(id: "tB", title: "Song B", artist: "Artist B", durationSeconds: 180)
        let tC = Track(id: "tC", title: "Song C", artist: "Artist C", durationSeconds: 190)

        let baseTime: TimeInterval = 1_700_000_040 // Same minute bucket as +10s
        let local = PersistedStatsBlob(
            history: [
                PlayHistoryEntry(id: "loc_1", track: tA, playedAt: Date(timeIntervalSince1970: baseTime), listenedSeconds: 45)
            ],
            trackStats: [:],
            activeDayKeys: ["2026-12-09"],
            localPlaylists: [
                LocalPlaylist(id: "pl_keep", title: "Old Title", tracks: [tA, tB], isSyncedWithYTMusic: false, remotePlaylistId: nil, createdAt: Date(timeIntervalSince1970: 100), updatedAt: Date(timeIntervalSince1970: 1000)),
                LocalPlaylist(id: "pl_drop", title: "To Delete", tracks: [tA], isSyncedWithYTMusic: false, remotePlaylistId: nil, createdAt: Date(timeIntervalSince1970: 90))
            ]
        )

        let remotePayload = AuroraCloudSync.PayloadV2(
            v: 2,
            updatedAt: 1_700_005_000_000,
            activeDayKeys: ["2026-12-10"],
            totalSeconds: 500,
            topTracks: [],
            history: [
                // Collides in same (tA, minuteBucket) with larger listenedSeconds -> deduplicated into 1 entry
                AuroraCloudSync.CompactHistory(id: "tA", t: "Song A", a: "Artist A", th: nil, d: 200, pa: Int64((baseTime + 8) * 1000), ls: 180),
                // Separate minute bucket -> kept & sorted first (newest)
                AuroraCloudSync.CompactHistory(id: "tC", t: "Song C", a: "Artist C", th: nil, d: 190, pa: Int64((baseTime + 300) * 1000), ls: 150)
            ],
            playlists: [
                AuroraCloudSync.CompactPlaylist(
                    id: "pl_keep",
                    title: "Renamed On Android",
                    createdAt: 100_000,
                    updatedAt: 2_000_000,
                    rpid: nil,
                    tracks: [
                        AuroraCloudSync.CompactTrack(id: "tA", t: "Song A", a: "Artist A", th: nil, d: 200),
                        AuroraCloudSync.CompactTrack(id: "tC", t: "Song C", a: "Artist C", th: nil, d: 190)
                    ]
                )
            ],
            deletedPlaylistIds: ["pl_drop"],
            removedPlaylistTracks: ["pl_keep": ["tB"]]
        )

        let merged = AuroraCloudSync.merge(local: local, remote: remotePayload)
        // History deduplicated to 2 entries, sorted descending (tC newest, tA older with 180s)
        XCTAssertEqual(merged.history.count, 2)
        XCTAssertEqual(merged.history[0].track.id, "tC")
        XCTAssertEqual(merged.history[1].track.id, "tA")
        XCTAssertEqual(merged.history[1].listenedSeconds, 180, accuracy: 0.01)

        // Deleted playlist removed & tracked in tombstones
        XCTAssertEqual(merged.localPlaylists.count, 1)
        XCTAssertTrue(merged.deletedPlaylistIds.contains("pl_drop"))

        // Kept playlist renamed from newer updatedAt, tB removed via tombstone, tC added
        let kept = merged.localPlaylists.first
        XCTAssertEqual(kept?.title, "Renamed On Android")
        XCTAssertEqual(kept?.tracks.map(\.id), ["tA", "tC"])

        // Local re-add with strictly newer local updatedAt clears stale remote tombstone
        let localReadded = PersistedStatsBlob(
            history: [],
            trackStats: [:],
            activeDayKeys: [],
            localPlaylists: [
                LocalPlaylist(
                    id: "pl_keep",
                    title: "Local Re-add",
                    tracks: [tA, tB],
                    isSyncedWithYTMusic: false,
                    remotePlaylistId: nil,
                    createdAt: Date(timeIntervalSince1970: 100),
                    updatedAt: Date(timeIntervalSince1970: 5000)
                )
            ]
        )
        let mergedReadd = AuroraCloudSync.merge(local: localReadded, remote: remotePayload)
        XCTAssertTrue(mergedReadd.localPlaylists.first?.tracks.contains(where: { $0.id == "tB" }) == true)
        XCTAssertNil(mergedReadd.removedPlaylistTracks["pl_keep"]?.first(where: { $0 == "tB" }))
    }

    func testListenTogetherNTPDriftCalculationAndInviteParsing() {
        // NTP midpoint offset: serverNowMs - (reqStart + reqEnd) / 2
        let offset = ListenTogetherSyncEngine.computeNTPOffsetMs(
            serverNowMs: 1_700_000_500,
            reqStartMs: 1_700_000_000,
            reqEndMs: 1_700_000_200
        )
        XCTAssertEqual(offset, 400.0, accuracy: 0.001)

        // Predicted target position compensates for elapsed time + NTP clock offset
        let targetPlaying = ListenTogetherSyncEngine.predictedTargetPosition(
            positionSeconds: 42.0,
            isPlaying: true,
            updatedAtMs: 1_700_000_000,
            localNowMs: 1_700_001_600,
            clockOffsetMs: 400.0
        )
        XCTAssertEqual(targetPlaying, 44.0, accuracy: 0.001)

        let targetPaused = ListenTogetherSyncEngine.predictedTargetPosition(
            positionSeconds: 42.0,
            isPlaying: false,
            updatedAtMs: 1_700_000_000,
            localNowMs: 1_700_005_000,
            clockOffsetMs: 400.0
        )
        XCTAssertEqual(targetPaused, 42.0, accuracy: 0.001)

        // Drift < 0.20s -> aligned
        XCTAssertEqual(
            ListenTogetherSyncEngine.evaluateDriftCorrection(localPosition: 40.0, targetPosition: 40.12, isPlaying: true),
            .aligned
        )

        // Drift in +0.20s..+1.40s (behind host) -> micro speed-up nudge (1.0 < rate <= 1.015)
        if case .nudgeRate(let fastRate) = ListenTogetherSyncEngine.evaluateDriftCorrection(
            localPosition: 40.0,
            targetPosition: 40.65,
            isPlaying: true
        ) {
            XCTAssertGreaterThan(fastRate, 1.0)
            XCTAssertLessThanOrEqual(fastRate, 1.015)
        } else {
            XCTFail("Expected micro speed-up nudge for +0.65s drift")
        }

        // Drift in -0.20s..-1.40s (ahead of host) -> micro slow-down nudge (0.985 <= rate < 1.0)
        if case .nudgeRate(let slowRate) = ListenTogetherSyncEngine.evaluateDriftCorrection(
            localPosition: 40.85,
            targetPosition: 40.0,
            isPlaying: true
        ) {
            XCTAssertLessThan(slowRate, 1.0)
            XCTAssertGreaterThanOrEqual(slowRate, 0.985)
        } else {
            XCTFail("Expected micro slow-down nudge for -0.85s drift")
        }

        // Drift > 1.50s -> hard seek
        XCTAssertEqual(
            ListenTogetherSyncEngine.evaluateDriftCorrection(localPosition: 40.0, targetPosition: 42.1, isPlaying: true),
            .hardSeek(42.1)
        )

        // Deep link (query & path forms), Web link, LAN WebSocket URL normalization & strict room validation
        XCTAssertEqual(
            ListenTogetherSyncEngine.parseIncomingInvite("aurora-sync://listen?room=AUR-7421"),
            .internetRoom("AUR-7421")
        )
        XCTAssertEqual(
            ListenTogetherSyncEngine.parseIncomingInvite("aurora-sync://listen/AUR-8821"),
            .internetRoom("AUR-8821")
        )
        XCTAssertEqual(
            ListenTogetherSyncEngine.parseIncomingInvite("https://aurora.naan.my.id/listen/AUR-9912"),
            .internetRoom("AUR-9912")
        )
        XCTAssertNil(ListenTogetherSyncEngine.parseIncomingInvite("https://evil.example.com/listen/AUR-9912"))
        XCTAssertNil(ListenTogetherSyncEngine.parseIncomingInvite("custom://invalid"))
        XCTAssertNil(ListenTogetherSyncEngine.sanitizeRoomCode("AUR-1234!"))
        XCTAssertNil(ListenTogetherSyncEngine.sanitizeRoomCode("AUR-12😀3"))
        XCTAssertEqual(ListenTogetherSyncEngine.sanitizeRoomCode("aur-ab12cd"), "AUR-AB12CD")
        XCTAssertEqual(
            ListenTogetherSyncEngine.normalizedLANWebSocketURL(from: "192.168.1.42")?.absoluteString,
            "ws://192.168.1.42:41729"
        )
        XCTAssertEqual(
            ListenTogetherSyncEngine.normalizedLANWebSocketURL(from: "ws://192.168.1.42")?.absoluteString,
            "ws://192.168.1.42:41729"
        )
        XCTAssertEqual(
            ListenTogetherSyncEngine.normalizedLANWebSocketURL(from: "ws://192.168.1.42:9000")?.absoluteString,
            "ws://192.168.1.42:9000"
        )
    }

    func testImageCacheStoreLRUDiskCapPruning() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aurora_cache_test_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let oldFile = tempDir.appendingPathComponent("oldest.img")
        let midFile = tempDir.appendingPathComponent("middle.img")
        let newFile = tempDir.appendingPathComponent("newest.img")
        let payload = Data(repeating: 0xAB, count: 400)

        try payload.write(to: oldFile)
        try payload.write(to: midFile)
        try payload.write(to: newFile)

        let now = Date()
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-300)], ofItemAtPath: oldFile.path)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-120)], ofItemAtPath: midFile.path)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: newFile.path)

        let store = ImageCacheStore(diskDirectory: tempDir, initialLimit: .mb100)
        let beforeSize = await store.diskCacheByteCount()
        XCTAssertEqual(beforeSize, 1200)

        let removed = await store.pruneDiskCacheIfNeeded(maxBytes: 850)
        XCTAssertEqual(removed, 1)
        let afterSize = await store.diskCacheByteCount()
        XCTAssertLessThanOrEqual(afterSize, 850)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: midFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: newFile.path))
        XCTAssertNil(CacheStorageLimit.unlimited.maxBytes)
    }

    func testSpotifyCatalogParserAndUpdateCheckerSemantics() {
        let spotifyJSON = """
        {
          "tracks": {
            "items": [
              {
                "id": "sp123456",
                "name": "Blinding Lights",
                "duration_ms": 200040,
                "explicit": false,
                "artists": [{ "name": "The Weeknd" }],
                "album": {
                  "name": "After Hours",
                  "images": [{ "url": "https://i.scdn.co/image/test600" }]
                }
              }
            ]
          }
        }
        """.data(using: .utf8)!

        let parsedSP = SpotifyCatalogService.parseSpotifySearchJSON(spotifyJSON)
        XCTAssertEqual(parsedSP.count, 1)
        XCTAssertEqual(parsedSP[0].id, "sp123456")
        XCTAssertEqual(parsedSP[0].artist, "The Weeknd")
        XCTAssertEqual(parsedSP[0].durationSeconds, 200.04, accuracy: 0.1)

        // Semantic version comparison for in-app update banner
        XCTAssertTrue(AuroraUpdateChecker.isVersion("1.5.1", newerThan: "1.5.0"))
        XCTAssertTrue(AuroraUpdateChecker.isVersion("1.10.0", newerThan: "1.5.0"))
        XCTAssertTrue(AuroraUpdateChecker.isVersion("v2.0.0", newerThan: "1.5.0"))
        XCTAssertFalse(AuroraUpdateChecker.isVersion("1.5.0", newerThan: "1.5.0"))
        XCTAssertFalse(AuroraUpdateChecker.isVersion("1.4.9", newerThan: "1.5.0"))

        let releaseJSON = """
        {
          "platforms": {
            "ios": {
              "version": "1.6.0",
              "downloadUrl": "https://aurora.naan.my.id/download/ios",
              "changelog": ["Sync V2 lebih cepat", "Perbaikan audio DSP"]
            }
          }
        }
        """.data(using: .utf8)!
        let update = AuroraUpdateChecker.parseReleaseUpdate(from: releaseJSON, currentVersion: "1.5.0")
        XCTAssertEqual(update?.version, "1.6.0")
        XCTAssertEqual(update?.downloadURL.absoluteString, "https://aurora.naan.my.id/download/ios")
        XCTAssertEqual(update?.changelogLines.count, 2)

        // Untrusted scheme or host MUST be rejected
        let untrustedJSON = """
        {
          "platforms": {
            "ios": {
              "version": "1.6.0",
              "downloadUrl": "http://evil.example.com/payload.ipa"
            }
          }
        }
        """.data(using: .utf8)!
        XCTAssertNil(AuroraUpdateChecker.parseReleaseUpdate(from: untrustedJSON, currentVersion: "1.5.0"))
        XCTAssertTrue(AuroraUpdateChecker.isTrustedDownloadURL(URL(string: "https://github.com/user/Aurora/releases")!))
        XCTAssertFalse(AuroraUpdateChecker.isTrustedDownloadURL(URL(string: "http://aurora.naan.my.id/download")!))
    }

    /// Live end-to-end verification on iOS Simulator: resolves Tulus - Teh Hijau (`5F28ye50-Kc`)
    /// and verifies Apple's real AVURLAsset loads playable audio tracks & duration > 60s.
    func testLiveAudioStreamResolvesAndLoadsInAppleAVAsset() async throws {
        let plan: ResolvedPlaybackPlan
        do {
            plan = try await StreamExtractor.shared.resolvePlaybackPlan(
                videoId: "5F28ye50-Kc",
                quality: .high,
                session: nil,
                forceRefresh: true
            )
        } catch {
            // Do not fail offline or datacenter-throttled environments
            throw XCTSkip("Live YouTube network unavailable in test environment: \(error.localizedDescription)")
        }

        XCTAssertFalse(plan.candidates.isEmpty, "Expected at least one verified playable stream candidate")
        guard let primary = plan.primary else {
            XCTFail("Missing primary candidate")
            return
        }

        let asset = AVURLAsset(
            url: primary.url,
            options: [AVURLAssetHTTPUserAgentKey: primary.userAgent]
        )
        let isPlayable: Bool
        let loadedDuration: CMTime
        do {
            isPlayable = try await asset.load(.isPlayable)
            loadedDuration = try await asset.load(.duration)
        } catch {
            throw XCTSkip("CI media stream load throttled by datacenter IP: \(error.localizedDescription)")
        }
        XCTAssertTrue(isPlayable, "Resolved audio stream must be playable by Apple AVFoundation")
        XCTAssertGreaterThan(loadedDuration.seconds, 60.0, "Teh Hijau duration should exceed 60 seconds")
    }

    // MARK: - Aurora v1.6.0 Upgrade Verification Tests

    func testThemeAwareSmartShuffleRejectsOffThemeHistoryAndPrioritizesOnTheme() {
        let phonkSeed = Track(
            id: "phonk_seed",
            title: "METAMORPHOSIS",
            artist: "INTERWORLD",
            durationSeconds: 143,
            playCountEstimate: 350_000_000
        )
        let onThemeRadioPhonk = Track(
            id: "phonk_radio",
            title: "RAVE (Brazilian Phonk)",
            artist: "Dxrk",
            durationSeconds: 169,
            playCountEstimate: 220_000_000
        )
        let onThemeHistoryPhonk = Track(
            id: "phonk_hist",
            title: "MURDER IN MY MIND (Phonk)",
            artist: "KORDHELL",
            durationSeconds: 145,
            playCountEstimate: 410_000_000
        )
        let offThemeFrequentGalau = Track(
            id: "galau_offtheme",
            title: "Sial (Acoustic Ballad)",
            artist: "Mahalini",
            durationSeconds: 243,
            playCountEstimate: 180_000_000
        )
        let offThemeCalmIndie = Track(
            id: "indie_offtheme",
            title: "Bertaut (Slowed)",
            artist: "Nadin Amizah",
            durationSeconds: 315,
            playCountEstimate: 95_000_000
        )

        // Theme compatibility must strongly favor Phonk over calm Indo ballads
        let phonkCompat = SmartQueueCurator.themeCompatibility(seed: phonkSeed, candidate: onThemeHistoryPhonk)
        let galauCompat = SmartQueueCurator.themeCompatibility(seed: phonkSeed, candidate: offThemeFrequentGalau)
        XCTAssertGreaterThanOrEqual(phonkCompat, 0.70)
        XCTAssertLessThan(galauCompat, 0.30)

        let curated = SmartQueueCurator.curateNextTracks(
            context: SmartQueueCurator.Context(
                seed: phonkSeed,
                radioCandidates: [onThemeRadioPhonk],
                ytMusicHistory: [offThemeFrequentGalau, onThemeHistoryPhonk],
                likedTrackIDs: [offThemeFrequentGalau.id, offThemeCalmIndie.id],
                localRecent: [offThemeCalmIndie],
                recentlyPlayedSessionIDs: [],
                localPlayCounts: [offThemeFrequentGalau.id: 42],
                allowJitter: false
            ),
            limit: 10
        )

        let curatedIDs = curated.map(\.id)
        XCTAssertTrue(curatedIDs.contains("phonk_radio"), "On-theme radio candidate must be included")
        XCTAssertTrue(curatedIDs.contains("phonk_hist"), "Theme-coherent history track must be included")
        XCTAssertFalse(curatedIDs.contains("galau_offtheme"), "Off-theme frequent pop ballad MUST be rejected")
        XCTAssertFalse(curatedIDs.contains("indie_offtheme"), "Off-theme calm indie track MUST be rejected")
    }

    func testThemeProfileDoesNotFalsePositiveOnShortSubstrings() {
        // "Bertaut Slowed Reverb" has "ed " inside "slowed " — must NOT be tagged jpopAnime / japanese!
        let bertautSlowed = Track(
            id: "fp_1",
            title: "Bertaut Slowed Reverb",
            artist: "Nadin Amizah",
            durationSeconds: 310
        )
        let bertautProfile = SmartQueueCurator.themeProfile(for: bertautSlowed)
        XCTAssertFalse(bertautProfile.clusters.contains(.jpopAnime), "Substring 'ed ' inside 'slowed' must not trigger jpopAnime")
        XCTAssertNotEqual(bertautProfile.language, .japanese)

        // "Hip Hop Pop Star" has "op " inside "hop "/"pop " — must NOT be tagged jpopAnime / japanese!
        let hipHopPop = Track(
            id: "fp_2",
            title: "Hip Hop Pop Star",
            artist: "DJ Sample",
            durationSeconds: 205
        )
        let hipHopProfile = SmartQueueCurator.themeProfile(for: hipHopPop)
        XCTAssertFalse(hipHopProfile.clusters.contains(.jpopAnime), "Substring 'op ' inside 'hop'/'pop' must not trigger jpopAnime")
        XCTAssertNotEqual(hipHopProfile.language, .japanese)

        // Genuine anime opening with whole-token OP + anime context MUST still classify as jpopAnime / japanese
        let genuineAnime = Track(
            id: "fp_3",
            title: "Gurenge (Anime Opening OP)",
            artist: "LiSA",
            durationSeconds: 237
        )
        let animeProfile = SmartQueueCurator.themeProfile(for: genuineAnime)
        XCTAssertTrue(animeProfile.clusters.contains(.jpopAnime))
        XCTAssertEqual(animeProfile.language, .japanese)
    }

    func testSmartShuffleQueueSpacesIdenticalArtistsAndDeduplicates() {
        let seed = Track(id: "t0", title: "Monokrom", artist: "Tulus", durationSeconds: 215)
        let a1 = Track(id: "a1", title: "Hati-Hati di Jalan", artist: "Tulus", durationSeconds: 242)
        let a2 = Track(id: "a2", title: "Interaksi", artist: "Tulus", durationSeconds: 195)
        let b1 = Track(id: "b1", title: "Sial", artist: "Mahalini", durationSeconds: 243)
        let c1 = Track(id: "c1", title: "Komang", artist: "Raim Laode", durationSeconds: 222)
        let d1 = Track(id: "d1", title: "Separuh Aku", artist: "NOAH", durationSeconds: 268)

        // Pass duplicates intentionally to verify deduplication
        let input = [seed, a1, a2, a1, b1, c1, d1, b1]
        let shuffled = SmartQueueCurator.smartShuffleQueue(
            tracks: input,
            currentTrack: seed,
            ytMusicHistory: [a1, a2],
            likedTrackIDs: [a1.id, a2.id],
            recentlyPlayedSessionIDs: [],
            allowJitter: false
        )

        XCTAssertEqual(shuffled.count, 6, "Duplicate tracks must be removed cleanly")
        XCTAssertEqual(Set(shuffled.map(\.id)).count, 6)
        XCTAssertEqual(shuffled.first?.id, seed.id)

        // No two consecutive tracks should share the identical primary artist when diverse artists exist
        for i in 1..<shuffled.count {
            let prevKey = SmartQueueCurator.primaryArtistKey(shuffled[i - 1].artist)
            let currKey = SmartQueueCurator.primaryArtistKey(shuffled[i].artist)
            XCTAssertNotEqual(prevKey, currKey, "Adjacent tracks at \(i - 1) and \(i) clumped same artist '\(currKey)'")
        }
    }

    func testUpgradedLRCParserOffsetColonELRCArtistSplitAndGuardedScaling() {
        // 1. [offset:+500] shifts timestamps 0.5s earlier, [mm:ss:xx] colon centiseconds, ELRC <mm:ss.xx> parsing/stripping,
        //    trailing blank suppression, and instrumental breather (>= 5s gap) retention.
        let sampleELRC = """
        [offset:+500]
        [00:05:50]<00:05.50>Hello <00:06.20>world
        [00:08.00]
        [00:10.00]Short blank before this must vanish
        [00:12.00]
        [00:19.00]Instrumental breather before this stays
        [00:24.00]
        """
        let parsed = LRCParser.parse(sampleELRC)
        XCTAssertEqual(parsed.count, 4)
        XCTAssertEqual(parsed[0].timeSeconds ?? -1, 5.0, accuracy: 0.01)
        XCTAssertEqual(parsed[0].text, "Hello world", "Raw ELRC <mm:ss.xx> tags must be stripped from text")
        XCTAssertEqual(parsed[0].wordCues?.count, 2)
        XCTAssertEqual(parsed[0].wordCues?[0].timeSeconds ?? -1, 5.0, accuracy: 0.01)
        XCTAssertEqual(parsed[0].wordCues?[1].timeSeconds ?? -1, 5.7, accuracy: 0.01)
        XCTAssertEqual(parsed[1].text, "Short blank before this must vanish")
        XCTAssertEqual(parsed[2].text, "•••", "Gap >= 5.0s between lyrics should keep breather marker")
        XCTAssertEqual(parsed[3].text, "Instrumental breather before this stays")
        // Trailing blank at [00:24.00] must NOT produce a trailing "•••"
        XCTAssertNotEqual(parsed.last?.text, "•••")

        // 2. Artist cleaning preserves `&` bands/duets & strips VEVO / Topic / Official / Records
        XCTAssertEqual(LRCParser.cleanArtist("Simon & Garfunkel - Topic"), "Simon & Garfunkel")
        XCTAssertEqual(LRCParser.cleanArtist("Taylor SwiftVEVO"), "Taylor Swift")
        XCTAssertEqual(LRCParser.cleanArtist("Dewa 19 Official Records"), "Dewa 19")

        // 3. "Artist - Title" splitting works without breaking hyphenated titles
        let split = LRCParser.splitArtistAndTitle(
            rawTitle: "The Weeknd - Blinding Lights (Official Music Video)",
            rawArtist: "Random Uploader"
        )
        XCTAssertEqual(split.artist, "The Weeknd")
        XCTAssertEqual(split.title, "Blinding Lights")

        let hyphenated = LRCParser.splitArtistAndTitle(
            rawTitle: "Hati-Hati di Jalan",
            rawArtist: "Tulus"
        )
        XCTAssertEqual(hyphenated.title, "Hati-Hati di Jalan")
        XCTAssertEqual(hyphenated.artist, "Tulus")

        // 4. Deterministic ordered search queries
        let q1 = LRCParser.buildSearchQueries(rawTitle: "The Weeknd - Blinding Lights", rawArtist: "The Weeknd")
        let q2 = LRCParser.buildSearchQueries(rawTitle: "The Weeknd - Blinding Lights", rawArtist: "The Weeknd")
        XCTAssertEqual(q1, q2, "Search queries must be strictly deterministic")
        XCTAssertEqual(q1.first, "Blinding Lights The Weeknd")

        // 5. Guarded scaling MUST NOT stretch normal (non-speed-modified) music videos
        let baseLines = [
            LyricLine(id: 0, timeSeconds: 10.0, text: "First"),
            LyricLine(id: 1, timeSeconds: 100.0, text: "Second")
        ]
        let normalResult = LRCParser.scaleSyncedLinesIfNeeded(
            baseLines,
            trackTitle: "Blinding Lights (Official Video)",
            lrcDuration: 200,
            trackDuration: 260
        )
        XCTAssertEqual(normalResult[1].timeSeconds ?? 0, 100.0, accuracy: 0.001, "Normal tracks must NEVER be stretched")

        let slowedResult = LRCParser.scaleSyncedLinesIfNeeded(
            baseLines,
            trackTitle: "Blinding Lights (Slowed + Reverb)",
            lrcDuration: 200,
            trackDuration: 240
        )
        XCTAssertEqual(slowedResult[1].timeSeconds ?? 0, 120.0, accuracy: 0.1, "Slowed tracks should scale proportionally")

        // 8D Audio and standalone Reverb (without Slowed/Sped Up/Nightcore) must NOT scale timestamps
        XCTAssertFalse(LRCParser.isSpeedModifiedTrackTitle("Blinding Lights (8D Audio)"))
        XCTAssertFalse(LRCParser.isSpeedModifiedTrackTitle("Blinding Lights (Reverb)"))

        // 6. Multi-timestamp ELRC chorus line shifts word cues to each timestamp occurrence
        let multiELRC = "[00:10.00][01:10.00]<00:10.00>Chorus <00:11.00>line"
        let multiParsed = LRCParser.parse(multiELRC)
        XCTAssertEqual(multiParsed.count, 2)
        XCTAssertEqual(multiParsed[0].wordCues?[1].timeSeconds ?? -1, 11.0, accuracy: 0.01)
        XCTAssertEqual(multiParsed[1].wordCues?[0].timeSeconds ?? -1, 70.0, accuracy: 0.01)
        XCTAssertEqual(multiParsed[1].wordCues?[1].timeSeconds ?? -1, 71.0, accuracy: 0.01)
    }

    @MainActor
    func testLibraryTrackCountExtractionIgnoresAlbumYear() {
        XCTAssertEqual(LibraryView.extractTrackCount(from: "Album • Tulus • 2024 • 11 lagu"), 11)
        XCTAssertEqual(LibraryView.extractTrackCount(from: "Album • Tulus • 2024"), 0)
        XCTAssertEqual(LibraryView.extractTrackCount(from: "Playlist • 48 tracks"), 48)
        XCTAssertEqual(LibraryView.extractTrackCount(from: "Playlist • 12"), 12)
    }

    @MainActor
    func testLiquidLoupePhysicsRubberBandOverscrollAndZeroWaterRipple() {
        // Asymptotic rubber-band curve: monotonic, odd-symmetric, strictly bounded < maxTravel, NaN-safe
        XCTAssertEqual(LiquidLoupePhysics.rubberBandOffset(forRawOverscroll: 0, maxTravel: 12), 0, accuracy: 0.0001)
        XCTAssertEqual(LiquidLoupePhysics.rubberBandOffset(forRawOverscroll: .nan, maxTravel: 12), 0, accuracy: 0.0001)
        XCTAssertEqual(LiquidLoupePhysics.rubberBandOffset(forRawOverscroll: .infinity, maxTravel: 12), 0, accuracy: 0.0001)
        let smallPull = LiquidLoupePhysics.rubberBandOffset(forRawOverscroll: 15, maxTravel: 12)
        let bigPull = LiquidLoupePhysics.rubberBandOffset(forRawOverscroll: 150, maxTravel: 12)
        let negPull = LiquidLoupePhysics.rubberBandOffset(forRawOverscroll: -15, maxTravel: 12)
        XCTAssertGreaterThan(smallPull, 0)
        XCTAssertGreaterThan(bigPull, smallPull)
        XCTAssertLessThan(bigPull, 12.0)
        XCTAssertEqual(negPull, -smallPull, accuracy: 0.0001)

        // Pulling past edges updates physics cleanly & settles on cancelActiveTouch without waking on mini press
        let physics = LiquidLoupePhysics(initialTabIndex: 0)
        physics.updateTrackWidth(360)
        physics.handleDragChanged(localX: 20) { _ in }
        physics.handleDragChanged(localX: -60) { _ in }
        XCTAssertTrue(physics.wantsLoupeRender)
        physics.cancelActiveTouch()
        XCTAssertNil(physics.hoveredIndex)
        XCTAssertEqual(physics.barElasticScaleX, 1.0, accuracy: 0.05)
    }

    func testInnerTubeAndroidVRProfileAndUnauthenticatedGuard() {
        let vr = InnerTubeClientProfile.androidVR
        XCTAssertEqual(vr.clientId, "28")
        XCTAssertEqual(vr.clientVersion, "1.60.19")
        XCTAssertEqual(vr.baseURL, "https://www.youtube.com/youtubei/v1")
        XCTAssertFalse(vr.loginSupported)
        XCTAssertFalse(vr.requiresVisitorData)
        XCTAssertTrue(vr.userAgent.contains("com.google.android.apps.youtube.vr.oculus/1.60.19"))

        let ctx = vr.clientContext()
        XCTAssertEqual(ctx["clientName"] as? String, "ANDROID_VR")
        XCTAssertEqual(ctx["deviceMake"] as? String, "Oculus")
        XCTAssertEqual(ctx["deviceModel"] as? String, "Quest 3")
        XCTAssertEqual(ctx["osName"] as? String, "Android")
        XCTAssertEqual(ctx["osVersion"] as? String, "12L")

        // Strictly unauthenticated profiles MUST NEVER emit Cookie, Authorization, Origin, or Referer
        let fakeSession = YTMusicSession(
            cookies: ["SAPISID": "UNITTEST_DUMMY_VAL", "SID": "DUMMY_SID"],
            updatedAt: Date(),
            profile: nil
        )
        let unauthenticatedProfiles: [InnerTubeClientProfile] = [
            .visionOS01, .visionOS102, .iosProducer, .ios, .androidVR
        ]
        for profile in unauthenticatedProfiles {
            XCTAssertFalse(profile.loginSupported)
            let headers = profile.defaultHeaders(session: fakeSession)
            XCTAssertNil(headers["Cookie"], "\(profile) must not send Cookie")
            XCTAssertNil(headers["Authorization"], "\(profile) must not send Authorization")
            XCTAssertNil(headers["Origin"], "\(profile) must not send Origin")
            XCTAssertNil(headers["Referer"], "\(profile) must not send Referer")
        }

        // Only .webRemix sends auth + Origin/Referer when signed-in
        let webHeaders = InnerTubeClientProfile.webRemix.defaultHeaders(session: fakeSession)
        XCTAssertTrue(InnerTubeClientProfile.webRemix.loginSupported)
        XCTAssertNotNil(webHeaders["Cookie"])
        XCTAssertNotNil(webHeaders["Authorization"])
        XCTAssertEqual(webHeaders["Origin"], "https://music.youtube.com")
        XCTAssertEqual(webHeaders["Referer"], "https://music.youtube.com/")
    }
}
