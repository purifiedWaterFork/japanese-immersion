# Third-party notices

Tuba is distributed under [GNU GPL version 3 only](LICENSE). The following components retain their copyright notices and license terms. The linked license files are included in this repository and the iOS app.

## Flow Android Client

Copyright (C) 2025–2026 Flow | A-EDev. [Flow Android Client](https://github.com/Flow-Tube/Flow) · [Reference revision](https://github.com/Flow-Tube/Flow/tree/a1e067b06548c23d0bec569b56c79db8705e15f6) · [GNU GPL v3](Tuba/Flow-License.txt)

In 2026, Tuba contributors adapted the FlowNeuro recommendation engine to Swift, integrated it with Tuba’s feeds and profile storage, and modified ranking and music processing. The port includes Flow model data in `FlowEmbedding.json` and `FlowVocabulary.json`. The [replay guide](Replay/README.md) documents the reference fixtures and differences from upstream.

## YouTubeKit

Copyright (c) 2022 Alexander Eichhorn. [YouTubeKit source at the pinned revision](https://github.com/alexeichhorn/YouTubeKit/tree/7618e15c0fe10c8b0aff86b7241cd90cbe447f35) · [MIT license](Tuba/YouTubeKit-License.txt)

Tuba uses this Swift package to resolve playback streams. [Package.resolved](Package.resolved) records the version used to build the app.

## Snowball

[Snowball](https://snowballstem.org/) · [Bundled C sources](Tuba/Snowball/) · [BSD 3-Clause license](Tuba/Snowball/Snowball-License.txt)

- Copyright (c) 2001, Dr Martin Porter
- Copyright (c) 2004, 2005, Richard Boulton
- Copyright (c) 2013, Yoshiki Shibukawa
- Copyright (c) 2006–2025, Olly Betts

All rights reserved. Tuba uses the Snowball runtime and seven stemmers for recommendation text processing.

## Hoshi Reader

[Hoshi Reader](https://github.com/Manhhao/Hoshi-Reader) · GPL-3.0-or-later · [License](Tuba/Hoshi/Hoshi-License.txt)

The dictionary popup, dictionary management, audio sources and AnkiMobile integration in `Tuba/Hoshi/` are adapted from it. [hoshidicts](https://github.com/Manhhao/hoshidicts) is used as a package under GPL-3.0.

## whisper.cpp

[whisper.cpp](https://github.com/ggml-org/whisper.cpp) · MIT license. Built from a pinned release with a [small vocabulary patch](vendor/whisper/patch.py).

## Kitsune

[Kitsune p0.05b](https://huggingface.co/subthx/kitsune-onnx) speech model, used for subtitle timing. Licensed [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/): non-commercial use only, with attribution. It is downloaded at build time and included in built apps. The timing method follows [SubThx](https://github.com/Kellenok/SubThx).

## ONNX Runtime and Silero VAD

[ONNX Runtime](https://github.com/microsoft/onnxruntime) (MIT) runs Kitsune. [Silero VAD](https://github.com/snakers4/silero-vad) (MIT) detects speech.

## Anki collection sync and duplicate check

`Tuba/Hoshi/AnkiSync*.swift` and `AnkiCollectionView.swift` are adapted from
[Hoshi Reader](https://github.com/Manhhao/Hoshi-Reader), GPL-3.0-or-later,
copyright Manhhao. They use [Zstandard](https://github.com/facebook/zstd) (BSD) and
[ZIPFoundation](https://github.com/weichsel/ZIPFoundation) (MIT).
