// FORK CHANGE (Danon): small copies of pictures made by Windows itself (the Windows Imaging
// Component), entirely on the processor. Used for cover colours: reading hundreds of covers
// back from the graphics card during the first scan of a big library crashed the NVIDIA
// driver (nvwgf2umx.dll); and for the small copies of big covers (cover_copies.dart).
// Pure Dart + dart:ffi (no Flutter imports).

import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _Object = Pointer<Void>;
typedef _Out = Pointer<Pointer<Void>>;

typedef _InitC = Int32 Function(Pointer<Void>, Uint32);
typedef _Init = int Function(Pointer<Void>, int);
typedef _DoneC = Void Function();
typedef _Done = void Function();
typedef _CreateC = Int32 Function(Pointer<Uint8>, _Object, Uint32, Pointer<Uint8>, _Out);
typedef _Create = int Function(Pointer<Uint8>, _Object, int, Pointer<Uint8>, _Out);
typedef _StreamC = _Object Function(Pointer<Uint8>, Uint32);
typedef _Stream = _Object Function(Pointer<Uint8>, int);

/// The address of method number [index] of the COM object [o].
int _method(_Object o, int index) => (o.cast<Pointer<IntPtr>>().value + index).value;

void _release(_Object o) {
  if (o == nullptr) return;
  Pointer<NativeFunction<Uint32 Function(_Object)>>.fromAddress(_method(o, 2))
      .asFunction<int Function(_Object)>()(o);
}

Pointer<Uint8> _guid(Allocator a, int d1, int d2, int d3, List<int> d4) {
  final p = a<Uint8>(16);
  final b = ByteData(16)
    ..setUint32(0, d1, Endian.little)
    ..setUint16(4, d2, Endian.little)
    ..setUint16(6, d3, Endian.little);
  for (var i = 0; i < 8; i++) {
    b.setUint8(8 + i, d4[i]);
  }
  p.asTypedList(16).setAll(0, b.buffer.asUint8List());
  return p;
}

/// A step that Windows refused: the picture is given up.
class _Refused implements Exception {
  const _Refused();
}

void _ok(int hr) {
  if (hr < 0) throw const _Refused();
}

/// One picture being worked on. What [keep] takes is released at the end.
class _Work {
  _Work(this.arena) : out = arena<Pointer<Void>>();

  final Arena arena;
  final _Out out;
  final _objects = <_Object>[];

  _Object keep(_Object o) {
    if (o == nullptr) throw const _Refused();
    _objects.add(o);
    return o;
  }

  /// The object the last call put in [out].
  _Object kept(int hr) {
    _ok(hr);
    return keep(out.value);
  }

  void release() {
    for (final o in _objects.reversed) {
      _release(o);
    }
  }
}

/// Opens the picture in [encoded] (JPEG, PNG, GIF, BMP, WebP where Windows has the codec) and
/// gives its first frame to [body]. Null when Windows cannot read it. Blocking.
T? _withPicture<T>(
  Uint8List encoded,
  T Function(_Work w, _Object factory, _Object frame, _Stream memoryStream) body,
) {
  if (encoded.isEmpty) return null;
  final ole = DynamicLibrary.open('ole32.dll');
  final initialize = ole.lookupFunction<_InitC, _Init>('CoInitializeEx');
  final uninitialize = ole.lookupFunction<_DoneC, _Done>('CoUninitialize');
  final create = ole.lookupFunction<_CreateC, _Create>('CoCreateInstance');
  final memoryStream = DynamicLibrary.open('shlwapi.dll')
      .lookupFunction<_StreamC, _Stream>('SHCreateMemStream');

  final initialized = initialize(nullptr, 0) >= 0; // multithreaded
  try {
    return using((arena) {
      final w = _Work(arena);
      try {
        // CLSID_WICImagingFactory, IID_IWICImagingFactory.
        final factory = w.kept(create(
          _guid(arena, 0xcacaf262, 0x9370, 0x4615, [0xa1, 0x3b, 0x9f, 0x55, 0x39, 0xda, 0x4c, 0x0a]),
          nullptr,
          1, // in this process
          _guid(arena, 0xec5ec8a9, 0xc395, 0x4314, [0x9c, 0x77, 0x54, 0xd7, 0xa9, 0x35, 0xff, 0x70]),
          w.out,
        ));
        final bytes = arena<Uint8>(encoded.length);
        bytes.asTypedList(encoded.length).setAll(0, encoded);
        final stream = w.keep(memoryStream(bytes, encoded.length));
        // IWICImagingFactory::CreateDecoderFromStream
        final decoder = w.kept(
          Pointer<NativeFunction<Int32 Function(_Object, _Object, _Object, Int32, _Out)>>.fromAddress(_method(factory, 4))
              .asFunction<int Function(_Object, _Object, _Object, int, _Out)>()(factory, stream, nullptr, 0, w.out),
        );
        // IWICBitmapDecoder::GetFrame
        final frame = w.kept(
          Pointer<NativeFunction<Int32 Function(_Object, Uint32, _Out)>>.fromAddress(_method(decoder, 13))
              .asFunction<int Function(_Object, int, _Out)>()(decoder, 0, w.out),
        );
        return body(w, factory, frame, memoryStream);
      } on _Refused {
        return null;
      } finally {
        w.release();
      }
    });
  } finally {
    if (initialized) uninitialize();
  }
}

/// [frame] resized to [width] x [height] ([mode] is a WICBitmapInterpolationMode), as [format].
_Object _resized(_Work w, _Object factory, _Object frame, int width, int height, int mode, Pointer<Uint8> format) {
  // IWICImagingFactory::CreateBitmapScaler, then IWICBitmapScaler::Initialize
  final scaler = w.kept(
    Pointer<NativeFunction<Int32 Function(_Object, _Out)>>.fromAddress(_method(factory, 11))
        .asFunction<int Function(_Object, _Out)>()(factory, w.out),
  );
  _ok(
    Pointer<NativeFunction<Int32 Function(_Object, _Object, Uint32, Uint32, Int32)>>.fromAddress(_method(scaler, 8))
        .asFunction<int Function(_Object, _Object, int, int, int)>()(scaler, frame, width, height, mode),
  );
  // IWICImagingFactory::CreateFormatConverter, then IWICFormatConverter::Initialize
  final converter = w.kept(
    Pointer<NativeFunction<Int32 Function(_Object, _Out)>>.fromAddress(_method(factory, 10))
        .asFunction<int Function(_Object, _Out)>()(factory, w.out),
  );
  _ok(
    Pointer<NativeFunction<Int32 Function(_Object, _Object, Pointer<Uint8>, Int32, _Object, Double, Int32)>>.fromAddress(_method(converter, 8))
        .asFunction<int Function(_Object, _Object, Pointer<Uint8>, int, _Object, double, int)>()(converter, scaler, format, 0, nullptr, 0, 0),
  );
  return converter;
}

/// [side] x [side] pixels (premultiplied red, green, blue, alpha) of the picture in [encoded].
/// Null when Windows cannot read it. Blocking: call it from a background isolate.
Uint8List? windowsThumbnail(Uint8List encoded, int side) =>
    _withPicture(encoded, (w, factory, frame, _) {
      const linear = 1; // gives the colours closest to the engine's own resizing
      // GUID_WICPixelFormat32bppPRGBA, the same layout as Flutter's rawRgba.
      final format = _guid(w.arena, 0x3cc4a650, 0xa527, 0x4d37, [0xa9, 0x16, 0x31, 0x42, 0xc7, 0xeb, 0xed, 0xba]);
      final picture = _resized(w, factory, frame, side, side, linear, format);
      final size = side * side * 4;
      final pixels = w.arena<Uint8>(size);
      // IWICBitmapSource::CopyPixels
      _ok(
        Pointer<NativeFunction<Int32 Function(_Object, _Object, Uint32, Uint32, Pointer<Uint8>)>>.fromAddress(_method(picture, 7))
            .asFunction<int Function(_Object, _Object, int, int, Pointer<Uint8>)>()(picture, nullptr, side * 4, size, pixels),
      );
      return Uint8List.fromList(pixels.asTypedList(size));
    });

/// [windowsThumbnail] in a background isolate. Top level, so that nothing else travels
/// with the closure.
Future<Uint8List?> windowsThumbnailInBackground(Uint8List encoded, int side) =>
    Isolate.run(() => windowsThumbnail(encoded, side));

/// [picture] with the colours of the profile in [frame] turned into the usual ones (sRGB).
_Object _usualColours(_Work w, _Object factory, _Object frame, _Object picture, Pointer<Uint8> format) {
  // IWICImagingFactory::CreateColorContext and CreateColorTransformer
  _Object make(int index) => w.kept(
    Pointer<NativeFunction<Int32 Function(_Object, _Out)>>.fromAddress(_method(factory, index))
        .asFunction<int Function(_Object, _Out)>()(factory, w.out),
  );
  final own = make(15), usual = make(15), transform = make(16);
  // IWICBitmapFrameDecode::GetColorContexts
  final one = w.arena<Pointer<Void>>()..value = own;
  final count = w.arena<Uint32>();
  _ok(
    Pointer<NativeFunction<Int32 Function(_Object, Uint32, _Out, Pointer<Uint32>)>>.fromAddress(_method(frame, 9))
        .asFunction<int Function(_Object, int, _Out, Pointer<Uint32>)>()(frame, 1, one, count),
  );
  if (count.value == 0) throw const _Refused();
  // IWICColorContext::InitializeFromExifColorSpace (1 is sRGB)
  _ok(
    Pointer<NativeFunction<Int32 Function(_Object, Uint32)>>.fromAddress(_method(usual, 5))
        .asFunction<int Function(_Object, int)>()(usual, 1),
  );
  // IWICColorTransform::Initialize
  _ok(
    Pointer<NativeFunction<Int32 Function(_Object, _Object, _Object, _Object, Pointer<Uint8>)>>.fromAddress(_method(transform, 8))
        .asFunction<int Function(_Object, _Object, _Object, _Object, Pointer<Uint8>)>()(transform, picture, own, usual, format),
  );
  return transform;
}

/// A JPEG of the picture in [encoded], resized so that its shorter side is [side]. Null when
/// Windows cannot read it, or when it is not at least half as big again; with [always], a small
/// one keeps its size instead. With [profile], the colour profile in it is applied. Transparency
/// is lost. Blocking.
Uint8List? windowsSmallJpeg(Uint8List encoded, int side, {bool profile = false, bool always = false}) =>
    _withPicture(encoded, (w, factory, frame, memoryStream) {
      // IWICBitmapSource::GetSize
      final size = w.arena<Uint32>(2);
      _ok(
        Pointer<NativeFunction<Int32 Function(_Object, Pointer<Uint32>, Pointer<Uint32>)>>.fromAddress(_method(frame, 3))
            .asFunction<int Function(_Object, Pointer<Uint32>, Pointer<Uint32>)>()(frame, size, size + 1),
      );
      final width = size[0], height = size[1];
      final shorter = width < height ? width : height;
      if (!always && shorter * 2 < side * 3) throw const _Refused();
      final scale = shorter <= side ? 1.0 : side / shorter;
      final newWidth = (width * scale).round(), newHeight = (height * scale).round();
      const fant = 3; // averages every pixel it leaves out
      // GUID_WICPixelFormat24bppBGR, what the JPEG encoder takes.
      final format = _guid(w.arena, 0x6fddc324, 0x4e03, 0x4bfe, [0xb1, 0x85, 0x3d, 0x77, 0x76, 0x8d, 0xc9, 0x0c]);
      var picture = _resized(w, factory, frame, newWidth, newHeight, fant, format);
      if (profile) picture = _usualColours(w, factory, frame, picture, format);

      final into = w.keep(memoryStream(nullptr, 0));
      // IWICImagingFactory::CreateEncoder (GUID_ContainerFormatJpeg), then Initialize
      final encoder = w.kept(
        Pointer<NativeFunction<Int32 Function(_Object, Pointer<Uint8>, _Object, _Out)>>.fromAddress(_method(factory, 8))
            .asFunction<int Function(_Object, Pointer<Uint8>, _Object, _Out)>()(
              factory,
              _guid(w.arena, 0x19e4a5aa, 0x5662, 0x4fc5, [0xa0, 0xc0, 0x17, 0x58, 0x02, 0x8e, 0x10, 0x57]),
              nullptr,
              w.out,
            ),
      );
      _ok(
        Pointer<NativeFunction<Int32 Function(_Object, _Object, Int32)>>.fromAddress(_method(encoder, 3))
            .asFunction<int Function(_Object, _Object, int)>()(encoder, into, 2), // no cache
      );
      // IWICBitmapEncoder::CreateNewFrame
      final options = w.arena<Pointer<Void>>();
      final page = w.kept(
        Pointer<NativeFunction<Int32 Function(_Object, _Out, _Out)>>.fromAddress(_method(encoder, 10))
            .asFunction<int Function(_Object, _Out, _Out)>()(encoder, w.out, options),
      );
      final bag = w.keep(options.value);
      _setOption(w, bag, 'ImageQuality', 4, (v) => v.setFloat32(8, 0.92, Endian.little)); // VT_R4
      _setOption(w, bag, 'JpegYCrCbSubsampling', 17, (v) => v.setUint8(8, 3)); // VT_UI1, 4:4:4
      // IWICBitmapFrameEncode::Initialize, SetSize, SetPixelFormat, WriteSource, Commit
      _ok(Pointer<NativeFunction<Int32 Function(_Object, _Object)>>.fromAddress(_method(page, 3)).asFunction<int Function(_Object, _Object)>()(page, bag));
      _ok(Pointer<NativeFunction<Int32 Function(_Object, Uint32, Uint32)>>.fromAddress(_method(page, 4)).asFunction<int Function(_Object, int, int)>()(page, newWidth, newHeight));
      _ok(Pointer<NativeFunction<Int32 Function(_Object, Pointer<Uint8>)>>.fromAddress(_method(page, 6)).asFunction<int Function(_Object, Pointer<Uint8>)>()(page, format));
      _ok(Pointer<NativeFunction<Int32 Function(_Object, _Object, _Object)>>.fromAddress(_method(page, 11)).asFunction<int Function(_Object, _Object, _Object)>()(page, picture, nullptr));
      _ok(_call(page, 12));
      _ok(_call(encoder, 11)); // IWICBitmapEncoder::Commit

      // IStream::Seek and Read
      final seek = Pointer<NativeFunction<Int32 Function(_Object, Int64, Uint32, Pointer<Uint64>)>>.fromAddress(_method(into, 5))
          .asFunction<int Function(_Object, int, int, Pointer<Uint64>)>();
      final end = w.arena<Uint64>();
      _ok(seek(into, 0, 2, end));
      final length = end.value;
      _ok(seek(into, 0, 0, end));
      final jpeg = w.arena<Uint8>(length);
      final read = w.arena<Uint32>();
      _ok(
        Pointer<NativeFunction<Int32 Function(_Object, Pointer<Uint8>, Uint32, Pointer<Uint32>)>>.fromAddress(_method(into, 3))
            .asFunction<int Function(_Object, Pointer<Uint8>, int, Pointer<Uint32>)>()(into, jpeg, length, read),
      );
      if (read.value != length || length == 0) throw const _Refused();
      return Uint8List.fromList(jpeg.asTypedList(length));
    });

int _call(_Object o, int index) =>
    Pointer<NativeFunction<Int32 Function(_Object)>>.fromAddress(_method(o, index)).asFunction<int Function(_Object)>()(o);

/// IPropertyBag2::Write of one encoder option ([type] is a VARTYPE).
void _setOption(_Work w, _Object bag, String name, int type, void Function(ByteData variant) value) {
  final option = w.arena<Uint8>(40); // PROPBAG2, all zero but the name
  option.asTypedList(40).fillRange(0, 40, 0);
  (option + 16).cast<Pointer<Utf16>>().value = name.toNativeUtf16(allocator: w.arena);
  final variant = w.arena<Uint8>(24);
  final bytes = variant.asTypedList(24)..fillRange(0, 24, 0);
  final data = ByteData.sublistView(bytes)..setUint16(0, type, Endian.little);
  value(data);
  _ok(
    Pointer<NativeFunction<Int32 Function(_Object, Uint32, Pointer<Uint8>, Pointer<Uint8>)>>.fromAddress(_method(bag, 4))
        .asFunction<int Function(_Object, int, Pointer<Uint8>, Pointer<Uint8>)>()(bag, 1, option, variant),
  );
}
