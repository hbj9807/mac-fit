# MacFit

**English** · [한국어](README.ko.md)

**Find out what your next MacBook actually needs, based on how you really use your Mac.**

MacFit is a free menu bar app. Leave it running for a week or two. It quietly measures how hard you push your Mac, then gives you a plain-language report: how much RAM to buy, whether the base chip is enough, whether you need a fan, and how much storage to get.

[![Download](https://img.shields.io/github/v/release/hbj9807/mac-fit?label=Download&color=2370cd&sort=semver)](https://github.com/hbj9807/mac-fit/releases/latest)
[![Buy me a coffee](https://img.shields.io/badge/Buy%20me%20a%20coffee-FFDD00?logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/hbj9807)
[![License: MIT](https://img.shields.io/badge/License-MIT-lightgrey)](LICENSE)

![MacFit report](docs/report-en.png)

## Why

Spec sheets can't tell you whether 16GB or 24GB is right for *you*. Buy too little and your Mac slows down for years; buy too much and you've wasted hundreds of dollars. MacFit answers the question with your own usage instead of guesswork.

## Download

1. Download `MacFit.zip` from the [latest release](https://github.com/hbj9807/mac-fit/releases/latest) and unzip it.
2. Move `MacFit.app` to your Applications folder and open it.
3. MacFit is not notarized by Apple, so macOS warns you the first time. Close the warning, open **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.
4. Click **Start Recording**. That's it.

Requires an Apple silicon Mac (M1 or later) running macOS 14 Sonoma or later.

## How to use it

- Just keep using your Mac as usual. MacFit takes a snapshot every 30 seconds and only counts time you are actually using the Mac.
- After **5 days and 20 hours** of use, you get a notification that your result is ready. A week or two gives a more reliable picture.
- Open the report from the menu bar icon: **Open Report**. It opens in your browser.
- To share it, use **Send Report**: an interactive file for another Mac, or a PDF for a phone.
- The app is in English by default. Switch to Korean from **Language / 언어** in the menu.

## What the report tells you

- **What your next MacBook needs:** RAM, chip tier, cooling (Air or Pro), and storage.
- **How your current Mac is doing:** six plain questions, each answered with the evidence behind it.
  - Can it handle many apps at once? (RAM)
  - Does it handle heavy work? (CPU)
  - Does it finish one task quickly? (single-core speed)
  - Are video and graphics smooth? (GPU)
  - Does heat slow it down?
  - Is there enough storage? Includes how fast your storage is growing, so the recommendation covers the next three years.
- **Try before you buy:** if one background app is the real problem, MacFit tells you to fix that app instead of buying a faster Mac.
- **Moments it likely slowed down:** times when your Mac ran short for a minute or more, and which apps were busy.
- **Compare models:** enter the MacBooks you are considering and see which are short, tight, just right, or more than you need.
- **Before and after a cleanup:** pick the day you closed tabs or removed apps and see whether it helped.
- **Usage by hour, day, week and month,** with per-app RAM, CPU and GPU.

## Privacy

- **Recorded:** app names; CPU, GPU and RAM use per app; overall usage; memory pressure and swap; heat level; Low Power Mode; storage used; whether you were using the Mac.
- **Never recorded:** window titles, websites, what you type, file names.
- Everything stays on your Mac in `~/Library/Application Support/MacFit/`. **Nothing is sent over the internet.**
- Detailed records are kept for 90 days, then reduced to daily totals. At 8 hours of use a day, that is about 80MB at most.
- Pause recording or erase everything at any time from the menu.

## How it decides

MacFit only counts time you were actually using the Mac. The thresholds come from experience and live in `Sources/Advisor.swift`.

| Item | Counted as short when | Sometimes short | Often short |
|---|---|---|---|
| RAM | macOS warns about memory pressure, or swap is busier than 2MB/s | 1% of the time | 5% |
| CPU | All cores together above 80% | 2% | 8% |
| Single core | One task in the front app keeps a core above 85% (overall CPU below 80%) | 3% | 10% |
| GPU | Above 85% | 3% | 10% |
| Heat | Serious heat level | 0.5% (or any heat 10%) | 3% |
| Storage | Share of the drive used | 80% | 90% |

- If one background app causes most of the load, MacFit recommends checking that app instead of a faster chip.
- If the CPU maxes out mostly while the Mac is hot, it recommends better cooling before a faster chip.
- If a single core is often the bottleneck, it recommends a newer-generation chip rather than more cores.
- Results based on less than 5 days and 20 hours are marked provisional.

## Build from source

```
./build.sh             # build build/MacFit.zip
./build.sh test        # run the logic tests
./build.sh test build  # run the tests and write sample reports to build/
```

Only the Xcode command line tools are needed. No other dependencies.

## Support

MacFit is free. If it helped you choose your next Mac, you can [buy me a coffee](https://buymeacoffee.com/hbj9807). ☕

The Korean report includes Coupang Partners links to MacBooks that match your result. Purchases through those links may earn a small commission at no extra cost to you. The English report has no shopping links.

## License

[MIT](LICENSE). You can use, modify and share MacFit freely, as long as you keep the copyright notice.
