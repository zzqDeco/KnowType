# JSONValueTyping

## Responsibility

`JSONValueTyping` provides Darwin-safe runtime type discrimination for untyped
values decoded from `JSONSerialization` and `DistributedNotificationCenter`
`userInfo` dictionaries.

## Boundaries

- Internal to `KnowTypeProviders`; callers receive typed domain values instead
  of untyped Foundation objects.

## Behavior Notes

- On Darwin Foundation, `JSONSerialization` bridges JSON `0`, `1`, and `1.0` to
  `__NSCFNumber`, for which Swift's `is Bool` and `is Double` evaluate to `true`
  and `CFBoolean` bridges to numeric `0`/`1`.
- `isBoolean` and `booleanValue` check `CFGetTypeID(number) == CFBooleanGetTypeID()`
  so numeric `0`/`1`/`1.0` are never misclassified as booleans.
- `finiteDouble` rejects booleans and non-finite numbers while accepting `0`/`1`/`1.0`.
- `nonNegativeUInt64` rejects booleans, floats (`CFNumberIsFloatType`, Swift
  `Double`/`Float`, `NSDecimalNumber`), and negative values while supporting the
  full `0...UInt64.max` range.

## Tests

- `ProviderAdapterTests`
- `ProviderProfileTests`
