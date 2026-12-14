# NSRangeSafety

## Responsibility

`NSRangeSafety` centralizes overflow-safe `NSRange` and finite `CGRect`
validation helpers shared across IMK geometry, client seams, punctuation
context resolution, and AI accepted-feedback tracking.

## Boundaries

- Provides pure value helpers on `NSRange` and `CGRect` only.
- Must not perform IMK client calls, host IPC, logging, or policy decisions.

## Behavior Notes

- `isValidNonNegativeRange` and `isValidCollapsedRange` reject `NSNotFound`,
  negative locations, and negative lengths before any arithmetic occurs.
- `safeEndLocation` and `safeOffsetEndLocation` use checked addition
  (`addingReportingOverflow`) so hostile or malformed host ranges such as
  `{Int.max - 1, 4}` return `nil` instead of trapping.
- `safeInsertionStartLocation(selectedRange:markedRange:)` resolves the actual
  document insertion offset by preferring a valid `markedRange.location` over a
  caret `selectedRange.location` sitting at the end of active marked text,
  preventing off-by-marked-length drift in both punctuation context and AI
  replacement feedback tracking.
- `CGRect.hasAllFiniteGeometry` verifies origin, size, `maxX`, and `maxY` are
  all finite before screen intersection or accessibility coordinate conversion.

## Tests

- `CandidateAnchorPolicyTests`
- `CandidateAnchorResolverTests`
- `InputPunctuationContextResolverTests`
- `AIAcceptedFeedbackTrackerTests`
- `InputControllerCoordinatorTests`
