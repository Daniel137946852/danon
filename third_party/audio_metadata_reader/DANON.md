# audio_metadata_reader 1.8.1, patched for Danon

A copy of [audio_metadata_reader](https://pub.dev/packages/audio_metadata_reader) 1.8.1
(MIT, Clément Béal, see `LICENSE`), the version YesPlayMusic uses, taken from pub.dev
unchanged except for one place, used through `dependency_overrides` in `../../pubspec.yaml`.

## The change

`lib/src/utils/buffer.dart`, `Buffer.read`: the parsers pass sizes read from the file (ID3v2
frames, RIFF and AIFF chunks, FLAC pictures, MP4 boxes, APE items, WebM elements), and
`read` allocated a list of that size before reading. A damaged size field (up to 4 GB) was
therefore allocated as it was: in a test with 600 damaged copies of a few music files, about
one damaged MP3 in thirty made it allocate between 300 MB and 3.4 GB and take up to five
seconds. `read` now throws `MetadataParserException`, as it already did for a short read that
fits in its buffer, when the size is larger than what is left in the file. Nothing changes
for files that are whole.

When a newer release fixes this, remove the override and this folder.
