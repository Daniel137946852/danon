# audio_metadata_reader 1.8.1, patched for Danon

A copy of [audio_metadata_reader](https://pub.dev/packages/audio_metadata_reader) 1.8.1
(MIT, Clément Béal, see `LICENSE`), the version YesPlayMusic uses, taken from pub.dev
unchanged except for two places (marked `FORK CHANGE`), used through `dependency_overrides`
in `../../pubspec.yaml`.

## The changes

The parsers pass sizes read from the file (ID3v2 frames, RIFF and AIFF chunks, FLAC pictures,
MP4 boxes, APE items, WebM elements) to `Buffer.read`, which allocated a list of that size
before reading. A damaged size field (up to 4 GB) was therefore allocated as it was: in a test
with 600 damaged copies of a few music files, about one damaged MP3 in thirty made it
allocate between 300 MB and 3.4 GB and take up to five seconds.

- `lib/src/utils/buffer.dart`, `Buffer.read`: throws `MetadataParserException`, as it already
  did for a short read that fits in its buffer, when the size is larger than what is left in
  the file.
- `lib/src/parsers/tags/id3v2.dart`, `ID3v2Parser.parse`: stops at a frame said to be longer
  than what is left of the file, keeping the frames read before it (the old code read them
  too, then went on with gigabytes of nothing).

Checked: the same tags as before on 47 whole music files; on 1,400 damaged ones, at most
2 MB and a few milliseconds per file.

When a newer release fixes this, remove the override and this folder.
