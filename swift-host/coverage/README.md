# Measure SwiftUI coverage

See how much of the SwiftUI in 131 real iOS apps this host accepts, and which APIs to add next. From the repository root:

```sh
./swift-host/coverage/run --docker             # pinned Swift image
./swift-host/coverage/run                      # swiftc on PATH
./swift-host/coverage/run --docker --outside   # also frameworks, packages and build inputs
```

It takes under a minute. It compiles and runs small probes written for this repository. **It downloads and runs no app.**

To show what a change does, save a result on `main`, then compare on your branch:

```sh
./swift-host/coverage/run --docker --json > /tmp/before.json
./swift-host/coverage/run --docker --compare /tmp/before.json
```

## Read the table

- **Works**: the probe compiles and runs, and its effect reaches the drawing or the checked behavior.
- **Partial**: it compiles, but has no effect, only changes trace metadata, or has a known difference from Apple.
- **Missing**: it doesn't compile, or the host refuses it at run time.

A **use** is one place in an app's source. A **form** is a name with its argument labels, such as `.frame(maxWidth: .infinity)`. An **API** groups the forms of one name. A project is covered when none of its forms is missing.

The 43 held-out apps never affect the ranking. The ranking adds the API whose apps have the least left to do. It counts every missing form of an API as done, so partial work on an API gains less.

Coverage here isn't proof that an app runs. An app also needs everything `--outside` lists, and probes don't check how APIs combine.

## Where the numbers come from

[RULE.md](RULE.md) fixed how apps were chosen before any search. [usage.json](usage.json) holds each app's URL, commit, license and counts. Neither it nor [packages.json](packages.json) contains third-party source.

`scan.swift` parses each app target with SwiftSyntax. `scan.py` counts a name as SwiftUI only when all of these hold:

- Apple's public documentation index lists it for SwiftUI, with argument labels that fit.
- The file imports SwiftUI.
- The app doesn't declare a type, function, initializer or value that hides it. A nested or generic type hides a name only in its own file.
- For a method, the start of the chain can be a SwiftUI value.

Declarations that need another framework, such as `UIViewRepresentable` or `.photosPicker`, count as that framework instead. So does `ObservableObject` or `@Published` in a file without `import SwiftUI`, which needs Combine.

Known limits: modifiers from packages can pass for SwiftUI when their labels match. A value whose type the parser can't see, such as `.background(Theme.card)`, counts as a plain color. A leading-dot value returned from a `switch` or function, such as `case .low: .gray`, isn't counted. `#if` branches follow an iOS debug build.

## Recreate the counts

This downloads the apps into a private directory outside the repository and takes several minutes. `sample.py` searches GitHub again, so today's results can differ. The recorded commits are the ones measured.

```sh
python3 swift-host/coverage/sample.py --help
python3 swift-host/coverage/scan.py --help
```

Run the tests with `python3 tests/test_vphone_dswift_coverage.py -v`. The compiler tests need `swiftc` on `PATH`.
