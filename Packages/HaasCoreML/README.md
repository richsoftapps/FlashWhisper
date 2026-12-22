# HaasCoreML

Runs [Haas-ja](https://huggingface.co/third-intelligence/Haas-ja-v1.5), a Japanese
speech recognition model by Third Intelligence, on Core ML.

The sources are Third Intelligence's, licensed under Apache 2.0
(`Sources/HaasCoreML/LICENSE`), from `ondevice/coreml/swift` of
[Haas-ASR](https://github.com/third-intelligence/Haas-ASR) at commit
`e8764a8b01a3db66b1260eb43b424c3a3536828a`. They are kept here because Swift
Package Manager cannot use a package in a subfolder of a repository, and because
the original returns text without times.

## Changes to the original

- `TimedTranscription.swift` is new: it transcribes one clip into sentences with
  their times.
- `Decoder.swift`: a decoding session records the encoder frames of each label.
- `Encoder.swift`: `encodePrepared` runs a window that is already loaded.
- `BoostingGuard.swift`: a listed word also has to sound like the text it replaces.
- `HaasTranscriber.swift`, `Tokenizer.swift`: some members are no longer
  private.
- `Package.swift`: only the library, without the command line tool, the example
  app and the tests.
