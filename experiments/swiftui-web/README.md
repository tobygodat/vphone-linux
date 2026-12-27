# Try swiftui-web as a second Swift engine

Run unmodified SwiftUI source on [swiftui-web](https://github.com/iamcgn/swiftui-web) (Apache-2.0) with our JSON steps. **This is an experiment.** `./vphone swift` does not use it, and nothing here runs unless you call it.

Use it for apps that our host can't compile. In a trial of 131 locked outside apps, swiftui-web type-checked 9 and our host none. Type-checking doesn't prove that an app works.

```sh
python3 experiments/swiftui-web/trial.py swift-host/examples/Market.swift \
  --checks swift-host/examples/market.json --output runs/web-market
```

You need Docker, Git and Python 3.10+. The first run fetches the pinned commit and its dependencies, then builds the engine offline. That took about five minutes on a 4-core cloud VM. A later app edit takes about 9 seconds, compared with about half a second on our host.

Each scenario writes `trace.json`, `screen.png` (the last screen) and `app.log`. The output directory must not exist. `report.json` names the engine commit. The exit code is 0 when every step passes, 1 when a step fails, and 2 when the source doesn't build. Add `--swift 5` for a project that uses Swift 5 mode.

## Differences to expect

- Text uses DejaVu Sans, not Apple's font, so widths and line breaks differ from an iPhone.
- Currency prints as `US$24.00` because the container has no US locale.
- `expect` also matches text that is painted but missing from the accessibility tree. If no control has the requested title, `tap` presses the matching element at its center. A pass doesn't show that the element is accessible.
- Traces are flat lists with rectangles, not the nested tree our host records. `render.py` accepts them but ignores the rectangles, so use `screen.png`.
- One app needs about 48 MiB, compared with 15 MiB on our host.

- The adapter handles buttons, links, toggles and text fields. It has no step for sliders, steppers or picker menus yet.
- Icons take part in names, under the engine's labels. In our `Mixer` example the button is `Speaker Vocals`, so its recorded steps stop at once. A button that holds only `arrow.right` is `Forward`. Read the names in `trace.json` before you write steps.

## Safety and licenses

App and engine code runs in a container with no network, no capabilities, your user ID and a read-only root. Only the image build and the fetch use the network. Use it for source you have read.

No engine source is in this repository. `trial.py` pins one commit and stops if the three places it hooks have changed. The checkout skips images, `.swiftinterface` files and the third-party apps. Read the engine's `LICENSE` and `NOTICE` before you share a binary built with it.
