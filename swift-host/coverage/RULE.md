# Sample rule

Fixed before the first search, download or scan. Changing it means a new sample, not an edit.

## Search

90 cells: 10 topics × 3 repository sizes × 3 creation periods, in this order.

- Topics: `todo`, `expense`, `weather`, `recipe`, `workout`, `music`, `news`, `game`, `chat`, `notes`
- Sizes in KB: `1..300`, `301..3000`, `3001..60000`
- Created: `2019-06-03..2021-06-30`, `2021-07-01..2023-06-30`, `2023-07-01..2026-12-26`

Each cell sends one GitHub repository search and keeps the first page of 100, stars descending:

    <topic> swiftui in:name,description,topics,readme language:Swift license:mit license:apache-2.0
    license:bsd-2-clause license:bsd-3-clause license:unlicense license:isc
    fork:false archived:false is:public size:<size> created:<period>

Each cell yields up to two projects:

1. **Starred**: the first eligible repository among the first 6 returned.
2. **Drawn**: order all returned repositories by SHA-256 of `vphone-coverage-v1:<owner/name>`, drop those already
   screened in this cell, and take the first eligible among the first 6 left.

An owner appears once in the sample. A repository screened in an earlier cell keeps its verdict. A cell with no
eligible repository stays empty. The default branch tip at download is the pinned commit.

## Eligibility

Checked by `sample.py` from file names, project files and Swift syntax only. Linux support plays no part.

- The license is one of the six above, and a root license file contains that license's wording.
- The archive is at most 80 MB with at most 20,000 entries.
- The root has no `Package.swift` with a `.library(` product (a library, not an app).
- Outside `Pods`, `Carthage`, `.build`, `DerivedData`, `SourcePackages` and `node_modules` there are one to three
  `.xcodeproj` bundles with a readable `project.pbxproj`. More means a course or a collection.
- One has an iOS application target. Take the shallowest path, then alphabetical order. With several iOS application
  targets, take the one with the most Swift files, then alphabetical order.
- That target has at least 3 Swift files and 150 nonblank lines, and at least 2 types that declare `View` conformance.
- At least half of its files that import SwiftUI or UIKit import SwiftUI. This skips UIKit apps with one SwiftUI screen.
- The owner is not `tobygodat` or `YahiaAngelo`, and not an owner from the earlier VPHO-15, VPHO-49 or VPHO-57 samples,
  because this host was tuned on those.

Projects that only exist after running a generator (XcodeGen, Tuist) and `.swiftpm` apps have no `.xcodeproj`, so they
are out. That is a limit of the sample.

## Holdout

Sort the final sample by SHA-256 of `vphone-holdout-v1:<owner/name>`. The first third, rounded down, is held out of
the ranking and reported separately.

## Definitions

- **Use**: one place in the target's Swift files where a SwiftUI type, modifier, property wrapper, function or named
  value is written.
- **Form**: the name plus its argument labels and any `.member` arguments, such as `frame(maxWidth: .infinity)`.
- **Works**: the probe compiles, runs, and its effect reaches the drawing or the checked behavior.
- **Partial**: it compiles, but nothing changes, only trace metadata changes, or a documented difference applies.
- **Missing**: the probe doesn't compile, or the host refuses it at run time.
- A project's SwiftUI use is covered when no form it uses is missing. The strict count also excludes partial forms.
