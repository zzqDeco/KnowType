import CoreGraphics
import Foundation
import XCTest
@testable import KnowTypeInputMethod

final class CandidateAnchorResolverTests: XCTestCase {
    func testValidationAcceptsZeroWidthCaretWithPositiveHeight() {
        XCTAssertTrue(
            CandidateAnchorValidation.isUsable(
                CGRect(x: 40, y: 40, width: 0, height: 18),
                screenProvider: screenProvider()
            )
        )
    }

    func testValidationRejectsZeroHeightAndOffscreenRects() {
        let screens = screenProvider()

        for rect in [
            CGRect.zero,
            CGRect(x: 0, y: 0, width: 1, height: 0),
            CGRect(x: 0, y: 0, width: 12, height: 0),
            CGRect(x: 0, y: 0, width: 1, height: 1),
            CGRect(x: 4, y: 0, width: 0, height: 0),
            CGRect(x: 40, y: 40, width: 0, height: 0),
            CGRect(x: 40, y: 40, width: 0, height: CandidateAnchorValidation.minimumCaretHeight)
        ] {
            XCTAssertEqual(
                CandidateAnchorValidation.rejectionReason(
                    for: rect,
                    screenProvider: screens
                ),
                .zeroHeight,
                "Expected zeroHeight rejection for \(rect)"
            )
        }
        XCTAssertEqual(
            CandidateAnchorValidation.rejectionReason(
                for: CGRect(x: 2_000, y: 2_000, width: 0, height: 18),
                screenProvider: screens
            ),
            .offscreen
        )
    }

    func testValidationStandardizesNegativeSizeRects() {
        let rect = CGRect(x: 100, y: 100, width: -10, height: -18)

        XCTAssertTrue(
            CandidateAnchorValidation.isUsable(
                rect,
                screenProvider: screenProvider()
            )
        )
        XCTAssertEqual(
            CandidateAnchorValidation.normalized(rect),
            CGRect(x: 90, y: 82, width: 10, height: 18)
        )
    }

    func testResolverUsesIMKSourcePrecedence() {
        let client = FakeInputClientGeometry(
            selectedRange: NSRange(location: 30, length: 0),
            markedRange: NSRange(location: 10, length: 4),
            firstRects: [
                NSRange(location: 14, length: 0): CGRect(x: 10, y: 10, width: 0, height: 18),
                NSRange(location: 30, length: 0): CGRect(x: 30, y: 10, width: 0, height: 18)
            ]
        )
        let resolver = CandidateAnchorResolver(screenProvider: screenProvider())

        let result = resolver.resolve(client: client, context: context())

        XCTAssertEqual(result.source, .firstRectMarkedEnd)
        XCTAssertEqual(result.rect, CGRect(x: 10, y: 10, width: 0, height: 18))
        XCTAssertTrue(result.isFresh)
    }

    func testResolverBoundsMaliciousHostGeometryProbes() {
        let accessibility = FakeAccessibilityAnchorProvider(rect: .infinite)
        let client = FakeInputClientGeometry(
            selectedRange: NSRange(location: 1_000, length: 1),
            markedRange: NSRange(location: 10, length: 200),
            defaultFirstRect: .infinite,
            defaultLineRect: CGRect(x: CGFloat.nan, y: 0, width: 0, height: 18)
        )
        let resolver = CandidateAnchorResolver(
            screenProvider: screenProvider(),
            accessibilityProvider: accessibility
        )

        let result = resolver.resolve(client: client, context: context())

        XCTAssertEqual(result.source, .safeScreenFallback)
        XCTAssertEqual(client.requestedFirstRects.count, CandidateAnchorPolicy.maximumFirstRectProbes)
        XCTAssertLessThanOrEqual(
            client.requestedLineRects.count,
            CandidateAnchorPolicy.maximumLineHeightProbes
        )
        XCTAssertEqual(accessibility.callCount, 1)
    }

    func testResolverUsesOnlyStrategicLineHeightIndexes() {
        let client = FakeInputClientGeometry(
            selectedRange: NSRange(location: 105, length: 0),
            markedRange: NSRange(location: 100, length: 5),
            firstRects: [
                NSRange(location: 105, length: 0): .zero,
                NSRange(location: 100, length: 0): .zero
            ],
            lineRects: [
                0: CGRect(x: 33, y: 44, width: 0, height: 18)
            ]
        )
        let resolver = CandidateAnchorResolver(screenProvider: screenProvider())

        let result = resolver.resolve(client: client, context: context())

        XCTAssertEqual(result.source, .lineHeightRect)
        XCTAssertEqual(result.rect, CGRect(x: 33, y: 44, width: 0, height: 18))
        XCTAssertEqual(client.requestedLineRects, [4, 0])
    }

    func testResolverUsesZeroLineHeightIndexWhenNoMarkedRangeExists() {
        let client = FakeInputClientGeometry(
            selectedRange: NSRange(location: 120, length: 0),
            markedRange: nil,
            firstRects: [
                NSRange(location: 120, length: 0): .zero
            ],
            lineRects: [
                0: CGRect(x: 70, y: 80, width: 0, height: 18)
            ]
        )
        let resolver = CandidateAnchorResolver(screenProvider: screenProvider())

        let result = resolver.resolve(client: client, context: context())

        XCTAssertEqual(result.source, .lineHeightRect)
        XCTAssertEqual(result.rect, CGRect(x: 70, y: 80, width: 0, height: 18))
    }

    func testResolverDoesNotCallFirstRectWithUnknownInsertionPoint() {
        let client = FakeInputClientGeometry(
            selectedRange: NSRange(location: NSNotFound, length: NSNotFound),
            markedRange: nil,
            firstRects: [
                NSRange(location: 0, length: 0): .zero
            ],
            lineRects: [
                0: CGRect(x: 40, y: 50, width: 0, height: 18)
            ]
        )
        let resolver = CandidateAnchorResolver(screenProvider: screenProvider())

        let result = resolver.resolve(client: client, context: context())

        XCTAssertFalse(client.requestedFirstRects.contains(NSRange(location: NSNotFound, length: 0)))
        XCTAssertEqual(result.source, .lineHeightRect)
    }

    func testResolverReturnsStandardizedRectForNegativeSizeFirstRect() {
        let client = FakeInputClientGeometry(
            selectedRange: NSRange(location: 10, length: 0),
            markedRange: nil,
            firstRects: [
                NSRange(location: 10, length: 0): CGRect(x: 100, y: 100, width: -10, height: -18)
            ]
        )
        let resolver = CandidateAnchorResolver(screenProvider: screenProvider())

        let result = resolver.resolve(client: client, context: context())

        XCTAssertEqual(result.source, .firstRectSelectedEnd)
        XCTAssertEqual(result.rect, CGRect(x: 90, y: 82, width: 10, height: 18))
    }

    func testResolverUsesAccessibilityFallbackAfterIMKFailure() {
        let client = FakeInputClientGeometry(
            selectedRange: NSRange(location: 0, length: 0),
            markedRange: nil,
            firstRects: [
                NSRange(location: 0, length: 0): .zero
            ],
            lineRects: [0: .zero]
        )
        let resolver = CandidateAnchorResolver(
            screenProvider: screenProvider(),
            accessibilityProvider: FakeAccessibilityAnchorProvider(
                rect: CGRect(x: 80, y: 90, width: 0, height: 20)
            )
        )

        let result = resolver.resolve(client: client, context: context())

        XCTAssertEqual(result.source, .accessibilityFocusedRange)
        XCTAssertEqual(result.rect, CGRect(x: 80, y: 90, width: 0, height: 20))
    }

    func testResolverUsesScopedCacheBeforeLineHeightAndAccessibility() {
        let accessibility = FakeAccessibilityAnchorProvider(
            rect: CGRect(x: 300, y: 300, width: 0, height: 20)
        )
        let resolver = CandidateAnchorResolver(
            screenProvider: screenProvider(),
            accessibilityProvider: accessibility
        )
        let anchor = CGRect(x: 60, y: 60, width: 0, height: 18)
        _ = resolver.resolve(
            client: FakeInputClientGeometry(
                selectedRange: NSRange(location: 0, length: 0),
                markedRange: nil,
                firstRects: [NSRange(location: 0, length: 0): anchor]
            ),
            context: context(now: 1_000)
        )
        let failedClient = FakeInputClientGeometry(
            selectedRange: NSRange(location: 0, length: 0),
            markedRange: nil,
            firstRects: [NSRange(location: 0, length: 0): .zero],
            lineRects: [0: CGRect(x: 200, y: 200, width: 0, height: 18)]
        )

        let result = resolver.resolve(
            client: failedClient,
            context: context(now: 1_000.05)
        )

        XCTAssertEqual(result.source, .lastUsableScoped)
        XCTAssertEqual(result.rect, anchor)
        XCTAssertEqual(failedClient.requestedLineRects, [])
        XCTAssertEqual(accessibility.callCount, 0)
    }

    func testMultiScreenScopedCachePrioritizesSameCompositionAndProbesNewCompositionOnSecondDisplay() {
        let screens = multiScreenProvider()
        let accessibility = FakeAccessibilityAnchorProvider(rect: nil)
        let resolver = CandidateAnchorResolver(
            screenProvider: screens,
            accessibilityProvider: accessibility
        )
        let cachedAnchor = CGRect(x: 60, y: 60, width: 0, height: 18)
        _ = resolver.resolve(
            client: FakeInputClientGeometry(
                selectedRange: NSRange(location: 0, length: 0),
                markedRange: nil,
                firstRects: [
                    NSRange(location: 0, length: 0): cachedAnchor
                ]
            ),
            context: context(compositionID: 1, now: 1_000)
        )
        let currentAnchor = CGRect(x: 900, y: 80, width: 0, height: 18)
        let sameCompositionClient = FakeInputClientGeometry(
            selectedRange: NSRange(location: 0, length: 0),
            markedRange: nil,
            firstRects: [NSRange(location: 0, length: 0): .zero],
            lineRects: [0: currentAnchor]
        )

        let sameCompositionResult = resolver.resolve(
            client: sameCompositionClient,
            context: context(compositionID: 1, now: 1_000.05)
        )
        XCTAssertEqual(sameCompositionResult.source, .lastUsableScoped)
        XCTAssertEqual(sameCompositionResult.rect, cachedAnchor)
        XCTAssertEqual(sameCompositionClient.requestedLineRects, [])
        XCTAssertEqual(accessibility.callCount, 0)

        let movedClient = FakeInputClientGeometry(
            selectedRange: NSRange(location: 0, length: 0),
            markedRange: nil,
            firstRects: [NSRange(location: 0, length: 0): .zero],
            lineRects: [0: currentAnchor]
        )
        let newCompositionResult = resolver.resolve(
            client: movedClient,
            context: context(compositionID: 2, now: 1_000.10)
        )
        XCTAssertEqual(newCompositionResult.source, .lineHeightRect)
        XCTAssertEqual(newCompositionResult.rect, currentAnchor)
        XCTAssertEqual(movedClient.requestedLineRects, [0])
        XCTAssertEqual(accessibility.callCount, 0)
    }

    func testMultiScreenScopedCachePrioritizesSameCompositionAndAllowsAccessibilityOnNewComposition() {
        let screens = multiScreenProvider()
        let currentAnchor = CGRect(x: 940, y: 100, width: 0, height: 20)
        let accessibility = FakeAccessibilityAnchorProvider(rect: currentAnchor)
        let resolver = CandidateAnchorResolver(
            screenProvider: screens,
            accessibilityProvider: accessibility
        )
        let cachedAnchor = CGRect(x: 60, y: 60, width: 0, height: 18)
        _ = resolver.resolve(
            client: FakeInputClientGeometry(
                selectedRange: NSRange(location: 0, length: 0),
                markedRange: nil,
                firstRects: [
                    NSRange(location: 0, length: 0): cachedAnchor
                ]
            ),
            context: context(compositionID: 1, now: 1_000)
        )

        let sameCompositionResult = resolver.resolve(
            client: FakeInputClientGeometry(
                selectedRange: NSRange(location: 0, length: 0),
                markedRange: nil,
                firstRects: [NSRange(location: 0, length: 0): .zero],
                lineRects: [0: .zero]
            ),
            context: context(compositionID: 1, now: 1_000.05)
        )
        XCTAssertEqual(sameCompositionResult.source, .lastUsableScoped)
        XCTAssertEqual(sameCompositionResult.rect, cachedAnchor)
        XCTAssertEqual(accessibility.callCount, 0)

        let newCompositionResult = resolver.resolve(
            client: FakeInputClientGeometry(
                selectedRange: NSRange(location: 0, length: 0),
                markedRange: nil,
                firstRects: [NSRange(location: 0, length: 0): .zero],
                lineRects: [0: .zero]
            ),
            context: context(compositionID: 2, now: 1_000.10)
        )
        XCTAssertEqual(newCompositionResult.source, .accessibilityFocusedRange)
        XCTAssertEqual(newCompositionResult.rect, currentAnchor)
        XCTAssertEqual(accessibility.callCount, 1)
    }

    func testAccessibilityProbeIsThrottledByCompositionAndAppFor100Milliseconds() {
        var monotonicTime: TimeInterval = 1_000
        let accessibility = FakeAccessibilityAnchorProvider(rect: nil)
        let resolver = CandidateAnchorResolver(
            screenProvider: screenProvider(),
            accessibilityProvider: accessibility,
            monotonicNow: { monotonicTime }
        )
        let client = FakeInputClientGeometry(
            selectedRange: NSRange(location: 0, length: 0),
            markedRange: nil
        )

        XCTAssertEqual(
            resolver.resolve(client: client, context: context(now: 1_000)).source,
            .safeScreenFallback
        )
        XCTAssertEqual(accessibility.callCount, 1)

        monotonicTime += 0.05
        _ = resolver.resolve(client: client, context: context(now: 1_000.05))
        XCTAssertEqual(accessibility.callCount, 1)

        _ = resolver.resolve(
            client: client,
            context: context(appBundleID: "com.example.other", now: 1_000.05)
        )
        XCTAssertEqual(accessibility.callCount, 2)

        _ = resolver.resolve(
            client: client,
            context: context(compositionID: 2, now: 1_000.05)
        )
        XCTAssertEqual(accessibility.callCount, 3)

        monotonicTime = 1_000 + CandidateAnchorResolver.accessibilityThrottleInterval + 0.001
        _ = resolver.resolve(client: client, context: context(now: 1_000.1))
        XCTAssertEqual(accessibility.callCount, 4)
    }

    func testAccessibilityThrottleStartsAtAttemptAfterSlowHostProbes() {
        var monotonicTime: TimeInterval = 1_000
        let accessibility = FakeAccessibilityAnchorProvider(rect: nil)
        let resolver = CandidateAnchorResolver(
            screenProvider: screenProvider(),
            accessibilityProvider: accessibility,
            monotonicNow: { monotonicTime }
        )
        let slowClient = FakeInputClientGeometry(
            selectedRange: NSRange(location: 0, length: 0),
            markedRange: nil,
            onLineHeightRect: { monotonicTime += 0.2 }
        )

        _ = resolver.resolve(client: slowClient, context: context(now: 1_000))
        XCTAssertEqual(accessibility.callCount, 1)

        _ = resolver.resolve(
            client: FakeInputClientGeometry(
                selectedRange: NSRange(location: 0, length: 0),
                markedRange: nil
            ),
            context: context(now: 1_000.2)
        )
        XCTAssertEqual(accessibility.callCount, 1)

        monotonicTime += CandidateAnchorResolver.accessibilityThrottleInterval + 0.001
        _ = resolver.resolve(
            client: FakeInputClientGeometry(
                selectedRange: NSRange(location: 0, length: 0),
                markedRange: nil
            ),
            context: context(now: 1_000.3)
        )
        XCTAssertEqual(accessibility.callCount, 2)
    }

    func testAccessibilityCoordinateConversionUsesScreenTopOrigin() {
        XCTAssertEqual(
            CandidateAnchorCoordinateConverter.appKitRect(
                fromAccessibilityRect: CGRect(x: 100, y: 200, width: 0, height: 20),
                screens: screenProvider().screens
            ),
            CGRect(x: 100, y: 580, width: 0, height: 20)
        )
    }

    func testAccessibilityCoordinateConversionUsesMenuBarScreenTopForVerticalDisplays() {
        let screens = [
            CandidateAnchorScreen(
                identifier: "main",
                frame: CGRect(x: 0, y: 0, width: 800, height: 800),
                visibleFrame: CGRect(x: 0, y: 0, width: 800, height: 760)
            ),
            CandidateAnchorScreen(
                identifier: "upper",
                frame: CGRect(x: 0, y: 800, width: 800, height: 600),
                visibleFrame: CGRect(x: 0, y: 800, width: 800, height: 560)
            )
        ]

        XCTAssertEqual(
            CandidateAnchorCoordinateConverter.appKitRect(
                fromAccessibilityRect: CGRect(x: 100, y: -220, width: 0, height: 20),
                screens: screens
            ),
            CGRect(x: 100, y: 1_000, width: 0, height: 20)
        )
    }

    func testLastUsableIsScopedToCompositionBundleAndScreen() {
        let client = FakeInputClientGeometry(
            selectedRange: NSRange(location: 0, length: 0),
            markedRange: nil,
            firstRects: [
                NSRange(location: 0, length: 0): CGRect(x: 60, y: 60, width: 0, height: 18)
            ]
        )
        let resolver = CandidateAnchorResolver(screenProvider: screenProvider())
        _ = resolver.resolve(
            client: client,
            context: context(compositionID: 7, appBundleID: "com.example.one")
        )

        let failedClient = FakeInputClientGeometry(
            selectedRange: NSRange(location: 0, length: 0),
            markedRange: nil,
            firstRects: [
                NSRange(location: 0, length: 0): .zero
            ],
            lineRects: [0: .zero]
        )

        XCTAssertEqual(
            resolver.resolve(
                client: failedClient,
                context: context(compositionID: 7, appBundleID: "com.example.one")
            ).source,
            .lastUsableScoped
        )
        XCTAssertEqual(
            resolver.resolve(
                client: failedClient,
                context: context(compositionID: 8, appBundleID: "com.example.one")
            ).source,
            .safeScreenFallback
        )
        XCTAssertEqual(
            resolver.resolve(
                client: failedClient,
                context: context(compositionID: 7, appBundleID: "com.example.two")
            ).source,
            .safeScreenFallback
        )
    }

    func testLastUsableExpiresBeforeLineHeightAndAccessibilityFallbacks() {
        let accessibility = FakeAccessibilityAnchorProvider(rect: nil)
        let resolver = CandidateAnchorResolver(
            screenProvider: screenProvider(),
            accessibilityProvider: accessibility,
            maxLastUsableAge: 2
        )
        _ = resolver.resolve(
            client: FakeInputClientGeometry(
                selectedRange: NSRange(location: 0, length: 0),
                markedRange: nil,
                firstRects: [
                    NSRange(location: 0, length: 0): CGRect(x: 60, y: 60, width: 0, height: 18)
                ]
            ),
            context: context(now: 1_000)
        )

        let result = resolver.resolve(
            client: FakeInputClientGeometry(
                selectedRange: NSRange(location: 0, length: 0),
                markedRange: nil
            ),
            context: context(now: 1_002.01)
        )

        XCTAssertEqual(result.source, .safeScreenFallback)
        XCTAssertEqual(accessibility.callCount, 1)
    }

    func testLastUsableRejectsChangedScreenIdentityInMultiScreenTopology() {
        let screens = FakeScreenGeometryProvider(
            screens: [
                CandidateAnchorScreen(
                    identifier: "main",
                    frame: CGRect(x: 0, y: 0, width: 800, height: 800),
                    visibleFrame: CGRect(x: 0, y: 0, width: 800, height: 760)
                ),
                CandidateAnchorScreen(
                    identifier: "secondary",
                    frame: CGRect(x: 800, y: 0, width: 800, height: 800),
                    visibleFrame: CGRect(x: 800, y: 0, width: 800, height: 760)
                )
            ]
        )
        let resolver = CandidateAnchorResolver(screenProvider: screens)
        _ = resolver.resolve(
            client: FakeInputClientGeometry(
                selectedRange: NSRange(location: 0, length: 0),
                markedRange: nil,
                firstRects: [
                    NSRange(location: 0, length: 0): CGRect(x: 900, y: 60, width: 0, height: 18)
                ]
            ),
            context: context(now: 1_000)
        )
        screens.screens[1].identifier = "replacement"

        let result = resolver.resolve(
            client: FakeInputClientGeometry(
                selectedRange: NSRange(location: 0, length: 0),
                markedRange: nil
            ),
            context: context(now: 1_000.05)
        )

        XCTAssertEqual(result.source, .safeScreenFallback)
        XCTAssertLessThan(result.rect.minX, 800)
    }

    func testResolverUsesSafeScreenFallbackAfterAllAnchorSourcesFail() {
        let client = FakeInputClientGeometry(
            selectedRange: NSRange(location: 0, length: 0),
            markedRange: nil,
            firstRects: [
                NSRange(location: 0, length: 0): .zero
            ],
            lineRects: [0: .zero]
        )
        let provider = screenProvider()
        let resolver = CandidateAnchorResolver(screenProvider: provider)

        let result = resolver.resolve(client: client, context: context())

        XCTAssertEqual(result.source, .safeScreenFallback)
        XCTAssertFalse(result.isFresh)
        XCTAssertTrue(CandidateAnchorValidation.isUsable(result.rect, screenProvider: provider))
    }

    func testResolverReturnsNoneWhenNoScreenCanHostFallback() {
        let client = FakeInputClientGeometry(
            selectedRange: NSRange(location: 0, length: 0),
            markedRange: nil,
            firstRects: [
                NSRange(location: 0, length: 0): .zero
            ],
            lineRects: [0: .zero]
        )
        let resolver = CandidateAnchorResolver(
            screenProvider: FakeScreenGeometryProvider(screens: [])
        )

        let result = resolver.resolve(client: client, context: context())

        XCTAssertEqual(result.source, .none)
    }

    func testValidationRejectsNonFiniteMaxXOrMaxYRects() {
        let screens = screenProvider()
        let overflowXRect = CGRect(x: 1e308, y: 40, width: 1e308, height: 18)
        let overflowYRect = CGRect(x: 40, y: 1e308, width: 10, height: 1e308)

        XCTAssertEqual(
            CandidateAnchorValidation.rejectionReason(for: overflowXRect, screenProvider: screens),
            .nonFiniteCoordinate
        )
        XCTAssertEqual(
            CandidateAnchorValidation.rejectionReason(for: overflowYRect, screenProvider: screens),
            .nonFiniteCoordinate
        )
        XCTAssertNil(
            CandidateAnchorCoordinateConverter.appKitRect(
                fromAccessibilityRect: overflowXRect,
                screens: screens.screens
            )
        )
        XCTAssertNil(
            CandidateAnchorCoordinateConverter.appKitRect(
                fromAccessibilityRect: overflowYRect,
                screens: screens.screens
            )
        )
    }

    func testDelayedAnchorRefreshRequiresSameRawInputAndComposition() {
        XCTAssertTrue(
            CandidateAnchorRefreshPolicy.shouldApplyDelayedAnchor(
                snapshotRawInput: "ni",
                currentRawInput: "ni",
                snapshotCompositionID: 3,
                currentCompositionID: 3,
                hasActiveComposition: true
            )
        )
        XCTAssertFalse(
            CandidateAnchorRefreshPolicy.shouldApplyDelayedAnchor(
                snapshotRawInput: "ni",
                currentRawInput: "nish",
                snapshotCompositionID: 3,
                currentCompositionID: 3,
                hasActiveComposition: true
            )
        )
        XCTAssertFalse(
            CandidateAnchorRefreshPolicy.shouldApplyDelayedAnchor(
                snapshotRawInput: "ni",
                currentRawInput: "ni",
                snapshotCompositionID: 3,
                currentCompositionID: 4,
                hasActiveComposition: true
            )
        )
        XCTAssertFalse(
            CandidateAnchorRefreshPolicy.shouldApplyDelayedAnchor(
                snapshotRawInput: "ni",
                currentRawInput: "ni",
                snapshotCompositionID: 3,
                currentCompositionID: 3,
                hasActiveComposition: false
            )
        )
    }

    func testResolverSkipsZeroHeightOriginSentinelsAndFallsBackToValidAnchor() {
        let markedStartRect = CGRect(x: 320, y: 410, width: 0, height: 18)
        let firstRectClient = FakeInputClientGeometry(
            selectedRange: NSRange(location: 14, length: 0),
            markedRange: NSRange(location: 10, length: 4),
            firstRects: [
                NSRange(location: 14, length: 0): CGRect(x: 0, y: 0, width: 1, height: 0),
                NSRange(location: 10, length: 0): markedStartRect
            ]
        )
        let resolver = CandidateAnchorResolver(screenProvider: screenProvider())

        let firstResult = resolver.resolve(client: firstRectClient, context: context(compositionID: 1))

        XCTAssertEqual(firstResult.source, .firstRectMarkedStart)
        XCTAssertEqual(firstResult.rect, markedStartRect)
        XCTAssertTrue(firstResult.isFresh)

        let lineRect = CGRect(x: 240, y: 360, width: 0, height: 20)
        let lineFallbackClient = FakeInputClientGeometry(
            selectedRange: NSRange(location: 5, length: 0),
            markedRange: nil,
            firstRects: [
                NSRange(location: 5, length: 0): CGRect(x: 0, y: 0, width: 1, height: 0)
            ],
            lineRects: [0: lineRect]
        )
        let lineResult = resolver.resolve(client: lineFallbackClient, context: context(compositionID: 2))

        XCTAssertEqual(lineResult.source, .lineHeightRect)
        XCTAssertEqual(lineResult.rect, lineRect)
        XCTAssertTrue(lineResult.isFresh)
    }

    func testResolverForwardsClientPIDAndBundleIDToAccessibilityProvider() {
        let accessibility = RecordingPIDAccessibilityAnchorProvider(
            rect: CGRect(x: 120, y: 240, width: 0, height: 18)
        )
        let client = FakeInputClientGeometry(
            selectedRange: NSRange(location: 0, length: 0),
            markedRange: nil,
            processIdentifier: 4321,
            firstRects: [NSRange(location: 0, length: 0): .zero],
            lineRects: [0: .zero]
        )
        let resolver = CandidateAnchorResolver(
            screenProvider: screenProvider(),
            accessibilityProvider: accessibility
        )

        let result = resolver.resolve(
            client: client,
            context: context(appBundleID: "com.apple.Spotlight")
        )

        XCTAssertEqual(result.source, .accessibilityFocusedRange)
        XCTAssertEqual(accessibility.recordedPreferredPIDs, [4321])
        XCTAssertEqual(accessibility.recordedPreferredBundleIDs, ["com.apple.Spotlight"])

        #if canImport(AppKit) && canImport(ApplicationServices)
        XCTAssertEqual(
            SystemAccessibilityAnchorProvider.candidatePIDs(
                preferredPID: 4321,
                bundlePIDs: [4321, 5555, 0, -1],
                frontmostPID: 9999
            ),
            [4321, 5555, 9999]
        )
        XCTAssertEqual(
            SystemAccessibilityAnchorProvider.candidatePIDs(
                preferredPID: nil,
                bundlePIDs: [5555],
                frontmostPID: 9999
            ),
            [5555, 9999]
        )
        XCTAssertEqual(
            SystemAccessibilityAnchorProvider.probeTargets(
                preferredPID: nil,
                bundlePIDs: [],
                frontmostPID: 9999,
                preferredBundleID: nil
            ),
            [.systemWide, .application(9999)]
        )
        XCTAssertEqual(SystemAccessibilityAnchorProvider.maximumProbeTargets, 2)
        XCTAssertEqual(
            SystemAccessibilityAnchorProvider.probeTargets(
                preferredPID: 4321,
                bundlePIDs: [5555],
                frontmostPID: 9999,
                preferredBundleID: "com.apple.Spotlight"
            ),
            [.application(4321), .systemWide]
        )
        XCTAssertEqual(
            SystemAccessibilityAnchorProvider.probeTargets(
                preferredPID: nil,
                bundlePIDs: [5555, 6666],
                frontmostPID: 9999,
                preferredBundleID: "com.google.Chrome"
            ),
            [.application(5555), .systemWide]
        )
        XCTAssertEqual(
            SystemAccessibilityAnchorProvider.probeTargets(
                preferredPID: 4321,
                bundlePIDs: [],
                frontmostPID: 4321,
                preferredBundleID: "com.apple.TextEdit"
            ),
            [.application(4321), .systemWide]
        )
        #endif
    }

    private func context(
        compositionID: Int = 1,
        appBundleID: String? = "com.example.app",
        now: TimeInterval = 1_000
    ) -> CandidateAnchorContext {
        CandidateAnchorContext(
            compositionID: compositionID,
            appBundleID: appBundleID,
            now: Date(timeIntervalSince1970: now)
        )
    }

    private func screenProvider() -> FakeScreenGeometryProvider {
        FakeScreenGeometryProvider(
            screens: [
                CandidateAnchorScreen(
                    identifier: "main",
                    frame: CGRect(x: 0, y: 0, width: 800, height: 800),
                    visibleFrame: CGRect(x: 0, y: 0, width: 800, height: 760)
                )
            ]
        )
    }

    private func multiScreenProvider() -> FakeScreenGeometryProvider {
        FakeScreenGeometryProvider(
            screens: [
                CandidateAnchorScreen(
                    identifier: "main",
                    frame: CGRect(x: 0, y: 0, width: 800, height: 800),
                    visibleFrame: CGRect(x: 0, y: 0, width: 800, height: 760)
                ),
                CandidateAnchorScreen(
                    identifier: "secondary",
                    frame: CGRect(x: 800, y: 0, width: 800, height: 800),
                    visibleFrame: CGRect(x: 800, y: 0, width: 800, height: 760)
                )
            ]
        )
    }

    func testAppKitRectRejectsZeroSentinelAndStandardizesNegativeSize() {
        let screens = screenProvider().screens
        for rect in [
            CGRect.zero,
            CGRect(x: 0, y: 0, width: 1, height: 0),
            CGRect(x: 0, y: 800, width: 1, height: 0),
            CGRect(x: 120, y: 200, width: 0, height: 0)
        ] {
            XCTAssertNil(
                CandidateAnchorCoordinateConverter.appKitRect(fromAccessibilityRect: rect, screens: screens),
                "Expected nil for \(rect)"
            )
        }
        let converted = CandidateAnchorCoordinateConverter.appKitRect(
            fromAccessibilityRect: CGRect(x: 120, y: 200, width: -10, height: -20),
            screens: screens
        )
        XCTAssertEqual(converted, CGRect(x: 110, y: 600, width: 10, height: 20))
    }

    func testResolveSnapshotsScreensOnce() {
        let countingScreens = CountingScreenGeometryProvider(screens: screenProvider().screens)
        let resolver = CandidateAnchorResolver(
            screenProvider: countingScreens,
            accessibilityProvider: FakeAccessibilityAnchorProvider(rect: nil),
            traceEnabled: false
        )
        let client = FakeInputClientGeometry(
            selectedRange: NSRange(location: 0, length: 0),
            markedRange: nil,
            defaultFirstRect: CGRect(x: 100, y: 200, width: 2, height: 18)
        )
        _ = resolver.resolve(client: client, context: context())
        XCTAssertEqual(countingScreens.readCount, 1)
    }

    func testChromiumHostTightensInvalidIMKProbesAndStopsProbingAfterTwoMissesInSameComposition() {
        let axRect = CGRect(x: 120, y: 240, width: 0, height: 18)
        let accessibility = FakeAccessibilityAnchorProvider(rect: axRect)
        let resolver = CandidateAnchorResolver(
            screenProvider: screenProvider(),
            accessibilityProvider: accessibility
        )
        let client = FakeInputClientGeometry(
            selectedRange: NSRange(location: 14, length: 2),
            markedRange: NSRange(location: 10, length: 4),
            defaultFirstRect: .zero,
            defaultLineRect: .zero
        )

        // Turn 1: Chromium host probes at most 1 firstRect and 0 lineHeightRect before AX fallback.
        let turn1 = resolver.resolve(
            client: client,
            context: context(compositionID: 1, appBundleID: "com.google.antigravity", now: 1_000)
        )
        XCTAssertEqual(turn1.source, .accessibilityFocusedRange)
        XCTAssertEqual(turn1.rect, axRect)
        XCTAssertEqual(client.requestedFirstRects.count, 1)
        XCTAssertEqual(client.requestedLineRects.count, 0)
        XCTAssertEqual(accessibility.callCount, 1)

        // Turn 2 (50ms delayed reanchor): allows 1 retry firstRect probe before reusing scoped anchor.
        let turn2 = resolver.resolve(
            client: client,
            context: context(compositionID: 1, appBundleID: "com.google.antigravity", now: 1_000.05)
        )
        XCTAssertEqual(turn2.source, .lastUsableScoped)
        XCTAssertEqual(turn2.rect, axRect)
        XCTAssertEqual(client.requestedFirstRects.count, 2)
        XCTAssertEqual(client.requestedLineRects.count, 0)
        XCTAssertEqual(accessibility.callCount, 1)

        let selectedReadsBeforeExhausted = client.selectedRangeReadCount
        let markedReadsBeforeExhausted = client.markedRangeReadCount

        // Turns 3 & 4 in the same composition skip selectedRange/markedRange/firstRect/lineHeightRect IPCs.
        let turn3 = resolver.resolve(
            client: client,
            context: context(compositionID: 1, appBundleID: "com.google.antigravity", now: 1_000.08)
        )
        let turn4 = resolver.resolve(
            client: client,
            context: context(compositionID: 1, appBundleID: "com.google.antigravity", now: 1_000.15)
        )
        XCTAssertEqual(turn3.source, .lastUsableScoped)
        XCTAssertEqual(turn4.source, .lastUsableScoped)
        XCTAssertEqual(client.requestedFirstRects.count, 2)
        XCTAssertEqual(client.requestedLineRects.count, 0)
        XCTAssertEqual(client.selectedRangeReadCount, selectedReadsBeforeExhausted)
        XCTAssertEqual(client.markedRangeReadCount, markedReadsBeforeExhausted)
        XCTAssertEqual(accessibility.callCount, 1)

        // New composition resets failure backoff and accepts a valid firstRect on probe #1.
        let freshRect = CGRect(x: 200, y: 300, width: 0, height: 18)
        let freshClient = FakeInputClientGeometry(
            selectedRange: NSRange(location: 14, length: 0),
            markedRange: NSRange(location: 10, length: 4),
            firstRects: [NSRange(location: 14, length: 0): freshRect]
        )
        let nextComposition = resolver.resolve(
            client: freshClient,
            context: context(compositionID: 2, appBundleID: "com.google.antigravity", now: 1_000.20)
        )
        XCTAssertEqual(nextComposition.source, .firstRectMarkedEnd)
        XCTAssertEqual(nextComposition.rect, freshRect)
        XCTAssertTrue(nextComposition.isFresh)
        XCTAssertEqual(freshClient.requestedFirstRects.count, 1)
    }

    func testUnknownHostBacksOffIMKProbesAfterTwoMissesAndResetsOnNewComposition() {
        let axRect = CGRect(x: 90, y: 150, width: 0, height: 18)
        let accessibility = FakeAccessibilityAnchorProvider(rect: axRect)
        let resolver = CandidateAnchorResolver(
            screenProvider: screenProvider(),
            accessibilityProvider: accessibility
        )
        let client = FakeInputClientGeometry(
            selectedRange: NSRange(location: 1_000, length: 1),
            markedRange: NSRange(location: 10, length: 20),
            defaultFirstRect: .zero,
            defaultLineRect: .zero
        )

        // Turn 1: unknown host uses standard probe budget (4 firstRect + lineHeightRect).
        _ = resolver.resolve(
            client: client,
            context: context(compositionID: 1, appBundleID: "com.acme.unknown-electron", now: 1_000)
        )
        XCTAssertEqual(client.requestedFirstRects.count, CandidateAnchorPolicy.maximumFirstRectProbes)
        XCTAssertGreaterThan(client.requestedLineRects.count, 0)

        // Turn 2: backs off to 1 firstRect and 0 additional lineHeightRect.
        let lineCountAfterTurn1 = client.requestedLineRects.count
        _ = resolver.resolve(
            client: client,
            context: context(compositionID: 1, appBundleID: "com.acme.unknown-electron", now: 1_000.05)
        )
        XCTAssertEqual(client.requestedFirstRects.count, CandidateAnchorPolicy.maximumFirstRectProbes + 1)
        XCTAssertEqual(client.requestedLineRects.count, lineCountAfterTurn1)

        // Turn 3: IMK geometry exhausted for composition 1 -> 0 additional IMK probes.
        let selectedBeforeTurn3 = client.selectedRangeReadCount
        let markedBeforeTurn3 = client.markedRangeReadCount
        let turn3 = resolver.resolve(
            client: client,
            context: context(compositionID: 1, appBundleID: "com.acme.unknown-electron", now: 1_000.09)
        )
        XCTAssertEqual(turn3.source, .lastUsableScoped)
        XCTAssertEqual(client.requestedFirstRects.count, CandidateAnchorPolicy.maximumFirstRectProbes + 1)
        XCTAssertEqual(client.selectedRangeReadCount, selectedBeforeTurn3)
        XCTAssertEqual(client.markedRangeReadCount, markedBeforeTurn3)

        // Composition 2 starts with a fresh standard budget again.
        let comp2Client = FakeInputClientGeometry(
            selectedRange: NSRange(location: 1_000, length: 1),
            markedRange: NSRange(location: 10, length: 20),
            defaultFirstRect: .zero,
            defaultLineRect: .zero
        )
        _ = resolver.resolve(
            client: comp2Client,
            context: context(compositionID: 2, appBundleID: "com.acme.unknown-electron", now: 1_000.20)
        )
        XCTAssertEqual(comp2Client.requestedFirstRects.count, CandidateAnchorPolicy.maximumFirstRectProbes)
    }
}

private final class CountingScreenGeometryProvider: ScreenGeometryProviding {
    private let backingScreens: [CandidateAnchorScreen]
    private(set) var readCount = 0

    init(screens: [CandidateAnchorScreen]) {
        self.backingScreens = screens
    }

    var screens: [CandidateAnchorScreen] {
        readCount += 1
        return backingScreens
    }
}

private final class FakeScreenGeometryProvider: ScreenGeometryProviding {
    var screens: [CandidateAnchorScreen]

    init(screens: [CandidateAnchorScreen]) {
        self.screens = screens
    }
}

private final class RecordingPIDAccessibilityAnchorProvider: AccessibilityAnchorProviding {
    var rect: CGRect?
    private(set) var recordedPreferredPIDs: [pid_t?] = []
    private(set) var recordedPreferredBundleIDs: [String?] = []

    init(rect: CGRect?) {
        self.rect = rect
    }

    func focusedCaretRect(screenProvider _: ScreenGeometryProviding) -> CGRect? {
        rect
    }

    func focusedCaretRect(
        screenProvider _: ScreenGeometryProviding,
        preferredPID: pid_t?,
        preferredBundleID: String?
    ) -> CGRect? {
        recordedPreferredPIDs.append(preferredPID)
        recordedPreferredBundleIDs.append(preferredBundleID)
        return rect
    }
}

private final class FakeAccessibilityAnchorProvider: AccessibilityAnchorProviding {
    var rect: CGRect?
    private(set) var callCount = 0

    init(rect: CGRect?) {
        self.rect = rect
    }

    func focusedCaretRect(screenProvider: ScreenGeometryProviding) -> CGRect? {
        callCount += 1
        return rect
    }
}

private final class FakeInputClientGeometry: InputClientGeometryProviding {
    private var selectedRangeValue: NSRange
    private var markedRangeValue: NSRange?
    var processIdentifier: pid_t?
    var firstRects: [NSRange: CGRect]
    var lineRects: [Int: CGRect]
    var defaultFirstRect: CGRect
    var defaultLineRect: CGRect
    private(set) var selectedRangeReadCount = 0
    private(set) var markedRangeReadCount = 0
    var requestedFirstRects: [NSRange] = []
    var requestedLineRects: [Int] = []
    var onLineHeightRect: (() -> Void)?

    var selectedRange: NSRange {
        selectedRangeReadCount += 1
        return selectedRangeValue
    }

    var markedRange: NSRange? {
        markedRangeReadCount += 1
        return markedRangeValue
    }

    init(
        selectedRange: NSRange,
        markedRange: NSRange?,
        processIdentifier: pid_t? = nil,
        firstRects: [NSRange: CGRect] = [:],
        lineRects: [Int: CGRect] = [:],
        defaultFirstRect: CGRect = .zero,
        defaultLineRect: CGRect = .zero,
        onLineHeightRect: (() -> Void)? = nil
    ) {
        self.selectedRangeValue = selectedRange
        self.markedRangeValue = markedRange
        self.processIdentifier = processIdentifier
        self.firstRects = firstRects
        self.lineRects = lineRects
        self.defaultFirstRect = defaultFirstRect
        self.defaultLineRect = defaultLineRect
        self.onLineHeightRect = onLineHeightRect
    }

    func firstRect(forCharacterRange range: NSRange) -> CGRect {
        requestedFirstRects.append(range)
        return firstRects[range] ?? defaultFirstRect
    }

    func lineHeightRect(forCharacterIndex index: Int) -> CGRect {
        requestedLineRects.append(index)
        onLineHeightRect?()
        return lineRects[index] ?? defaultLineRect
    }
}
