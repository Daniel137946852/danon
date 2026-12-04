// FORK CHANGE (Danon): a small copy of a picture's pixels made by Windows itself (the
// Windows Imaging Component), entirely on the processor. Used for cover colours: reading
// hundreds of covers back from the graphics card during the first scan of a big library
// crashed the NVIDIA driver (nvwgf2umx.dll). Pure Dart + dart:ffi (no Flutter imports).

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

/// [side] x [side] pixels (premultiplied red, green, blue, alpha) of the picture in
/// [encoded] (JPEG, PNG, GIF, BMP, WebP where Windows has the codec). Null when Windows
/// cannot read it. Blocking: call it from a background isolate.
Uint8List? windowsThumbnail(Uint8List encoded, int side) {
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
      _Object factory = nullptr, stream = nullptr, decoder = nullptr;
      _Object frame = nullptr, scaler = nullptr, converter = nullptr;
      try {
        final out = arena<Pointer<Void>>();
        // CLSID_WICImagingFactory, IID_IWICImagingFactory.
        final hr = create(
          _guid(arena, 0xcacaf262, 0x9370, 0x4615, [0xa1, 0x3b, 0x9f, 0x55, 0x39, 0xda, 0x4c, 0x0a]),
          nullptr,
          1, // in this process
          _guid(arena, 0xec5ec8a9, 0xc395, 0x4314, [0x9c, 0x77, 0x54, 0xd7, 0xa9, 0x35, 0xff, 0x70]),
          out,
        );
        if (hr < 0) return null;
        factory = out.value;

        final bytes = arena<Uint8>(encoded.length);
        bytes.asTypedList(encoded.length).setAll(0, encoded);
        stream = memoryStream(bytes, encoded.length);
        if (stream == nullptr) return null;

        // IWICImagingFactory::CreateDecoderFromStream
        if (Pointer<NativeFunction<Int32 Function(_Object, _Object, _Object, Int32, _Out)>>.fromAddress(_method(factory, 4))
                .asFunction<int Function(_Object, _Object, _Object, int, _Out)>()(factory, stream, nullptr, 0, out) < 0) {
          return null;
        }
        decoder = out.value;
        // IWICBitmapDecoder::GetFrame
        if (Pointer<NativeFunction<Int32 Function(_Object, Uint32, _Out)>>.fromAddress(_method(decoder, 13))
                .asFunction<int Function(_Object, int, _Out)>()(decoder, 0, out) < 0) {
          return null;
        }
        frame = out.value;
        // IWICImagingFactory::CreateBitmapScaler, then IWICBitmapScaler::Initialize
        if (Pointer<NativeFunction<Int32 Function(_Object, _Out)>>.fromAddress(_method(factory, 11))
                .asFunction<int Function(_Object, _Out)>()(factory, out) < 0) {
          return null;
        }
        scaler = out.value;
        const linear = 1; // gives the colours closest to the engine's own resizing
        if (Pointer<NativeFunction<Int32 Function(_Object, _Object, Uint32, Uint32, Int32)>>.fromAddress(_method(scaler, 8))
                .asFunction<int Function(_Object, _Object, int, int, int)>()(scaler, frame, side, side, linear) < 0) {
          return null;
        }
        // IWICImagingFactory::CreateFormatConverter, then IWICFormatConverter::Initialize
        if (Pointer<NativeFunction<Int32 Function(_Object, _Out)>>.fromAddress(_method(factory, 10))
                .asFunction<int Function(_Object, _Out)>()(factory, out) < 0) {
          return null;
        }
        converter = out.value;
        // GUID_WICPixelFormat32bppPRGBA, the same layout as Flutter's rawRgba.
        final format = _guid(arena, 0x3cc4a650, 0xa527, 0x4d37, [0xa9, 0x16, 0x31, 0x42, 0xc7, 0xeb, 0xed, 0xba]);
        if (Pointer<NativeFunction<Int32 Function(_Object, _Object, Pointer<Uint8>, Int32, _Object, Double, Int32)>>.fromAddress(_method(converter, 8))
                .asFunction<int Function(_Object, _Object, Pointer<Uint8>, int, _Object, double, int)>()(converter, scaler, format, 0, nullptr, 0, 0) < 0) {
          return null;
        }
        final size = side * side * 4;
        final pixels = arena<Uint8>(size);
        // IWICBitmapSource::CopyPixels
        if (Pointer<NativeFunction<Int32 Function(_Object, _Object, Uint32, Uint32, Pointer<Uint8>)>>.fromAddress(_method(converter, 7))
                .asFunction<int Function(_Object, _Object, int, int, Pointer<Uint8>)>()(converter, nullptr, side * 4, size, pixels) < 0) {
          return null;
        }
        return Uint8List.fromList(pixels.asTypedList(size));
      } finally {
        _release(converter);
        _release(scaler);
        _release(frame);
        _release(decoder);
        _release(stream);
        _release(factory);
      }
    });
  } finally {
    if (initialized) uninitialize();
  }
}

/// [windowsThumbnail] in a background isolate. Top level, so that nothing else travels
/// with the closure.
Future<Uint8List?> windowsThumbnailInBackground(Uint8List encoded, int side) =>
    Isolate.run(() => windowsThumbnail(encoded, side));
