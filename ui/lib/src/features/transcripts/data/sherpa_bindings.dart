// The few calls Loom needs from sherpa-onnx's C API (Apache-2.0). The structs
// must match c-api.h of the exact version pubspec.yaml pins.
import "dart:ffi";
import "dart:typed_data";

import "package:ffi/ffi.dart";

final class _Config extends Struct {
  // SherpaOnnxFeatureConfig
  @Int32()
  external int sampleRate;
  @Int32()
  external int featureDim;
  // SherpaOnnxOnlineModelConfig
  external Pointer<Utf8> encoder;
  external Pointer<Utf8> decoder;
  external Pointer<Utf8> joiner;
  external Pointer<Utf8> paraformerEncoder;
  external Pointer<Utf8> paraformerDecoder;
  external Pointer<Utf8> zipformer2Ctc;
  external Pointer<Utf8> tokens;
  @Int32()
  external int threads;
  external Pointer<Utf8> provider;
  @Int32()
  external int debug;
  external Pointer<Utf8> modelType;
  external Pointer<Utf8> modelingUnit;
  external Pointer<Utf8> bpeVocab;
  external Pointer<Utf8> tokensBuf;
  @Int32()
  external int tokensBufSize;
  external Pointer<Utf8> nemoCtc;
  external Pointer<Utf8> toneCtc;
  external Pointer<Utf8> kaldiDir;
  // SherpaOnnxOnlineRecognizerConfig
  external Pointer<Utf8> decodingMethod;
  @Int32()
  external int maxActivePaths;
  @Int32()
  external int enableEndpoint;
  @Float()
  external double silenceBeforeSpeech;
  @Float()
  external double silenceAfterSpeech;
  @Float()
  external double longestUtterance;
  external Pointer<Utf8> hotwordsFile;
  @Float()
  external double hotwordsScore;
  external Pointer<Utf8> fstGraph;
  @Int32()
  external int fstMaxActive;
  external Pointer<Utf8> ruleFsts;
  external Pointer<Utf8> ruleFars;
  @Float()
  external double blankPenalty;
  external Pointer<Utf8> hotwordsBuf;
  @Int32()
  external int hotwordsBufSize;
  external Pointer<Utf8> homophoneDir;
  external Pointer<Utf8> homophoneLexicon;
  external Pointer<Utf8> homophoneRules;
}

final class _Result extends Struct {
  external Pointer<Utf8> text;
  external Pointer<Utf8> tokens;
  external Pointer<Pointer<Utf8>> pieces;
  external Pointer<Float> times;
  @Int32()
  external int count;
  external Pointer<Utf8> json;
}

typedef _P = Pointer<Void>;

class Recognizer {
  new(String library, String folder)
    : _lib = DynamicLibrary.open(library),
      _priority = _Priority() {
    using((arena) {
      Pointer<Utf8> s(String v) => v.toNativeUtf8(allocator: arena);
      final Pointer<_Config> config = arena<_Config>();
      config.ref
        ..sampleRate = 16000
        ..featureDim = 80
        ..encoder = s("$folder/encoder.onnx")
        ..decoder = s("$folder/decoder.onnx")
        ..joiner = s("$folder/joiner.onnx")
        ..tokens = s("$folder/tokens.txt")
        // One thread leaves the phone's other cores to the app.
        ..threads = 1
        ..provider = s("cpu")
        ..decodingMethod = s("greedy_search")
        ..maxActivePaths = 4
        ..enableEndpoint = 1
        ..silenceBeforeSpeech = 2.4
        ..silenceAfterSpeech = .8
        ..longestUtterance = 300;
      _model = _priority.low(
        () =>
            _lib.lookupFunction<
              _P Function(Pointer<_Config>),
              _P Function(Pointer<_Config>)
            >("SherpaOnnxCreateOnlineRecognizer")(config),
      );
    });
    if (_model == nullptr) throw StateError("Speech model did not load");
  }
  final DynamicLibrary _lib;
  final _Priority _priority;
  late final _P _model;

  late final _P Function(_P) _open = _lib
      .lookupFunction<_P Function(_P), _P Function(_P)>(
        "SherpaOnnxCreateOnlineStream",
      );
  late final void Function(_P, int, Pointer<Float>, int) _accept = _lib
      .lookupFunction<
        Void Function(_P, Int32, Pointer<Float>, Int32),
        void Function(_P, int, Pointer<Float>, int)
      >("SherpaOnnxOnlineStreamAcceptWaveform");
  late final int Function(_P, _P) _ready = _lib
      .lookupFunction<Int32 Function(_P, _P), int Function(_P, _P)>(
        "SherpaOnnxIsOnlineStreamReady",
      );
  late final void Function(_P, _P) _decode = _lib
      .lookupFunction<Void Function(_P, _P), void Function(_P, _P)>(
        "SherpaOnnxDecodeOnlineStream",
      );
  late final Pointer<_Result> Function(_P, _P) _result = _lib
      .lookupFunction<
        Pointer<_Result> Function(_P, _P),
        Pointer<_Result> Function(_P, _P)
      >("SherpaOnnxGetOnlineStreamResult");
  late final void Function(Pointer<_Result>) _freeResult = _lib
      .lookupFunction<
        Void Function(Pointer<_Result>),
        void Function(Pointer<_Result>)
      >("SherpaOnnxDestroyOnlineRecognizerResult");
  late final int Function(_P, _P) _endpoint = _lib
      .lookupFunction<Int32 Function(_P, _P), int Function(_P, _P)>(
        "SherpaOnnxOnlineStreamIsEndpoint",
      );
  late final void Function(_P) _finished = _lib
      .lookupFunction<Void Function(_P), void Function(_P)>(
        "SherpaOnnxOnlineStreamInputFinished",
      );
  late final void Function(_P) _closeStream = _lib
      .lookupFunction<Void Function(_P), void Function(_P)>(
        "SherpaOnnxDestroyOnlineStream",
      );

  RecognizerStream open(int rate, int startMs) =>
      RecognizerStream._(this, _open(_model), rate, startMs);

  void close() => _lib.lookupFunction<Void Function(_P), void Function(_P)>(
    "SherpaOnnxDestroyOnlineRecognizer",
  )(_model);
}

class RecognizerStream {
  new _(this._r, this._stream, this._rate, this._startMs);
  final Recognizer _r;
  final _P _stream;
  final int _rate;
  final int _startMs;
  int _taken = 0;

  void add(Int16List samples) {
    final Pointer<Float> data = malloc<Float>(samples.length);
    final Float32List floats = data.asTypedList(samples.length);
    for (var i = 0; i < samples.length; i++) {
      floats[i] = samples[i] / 32768;
    }
    _r._accept(_stream, _rate, data, samples.length);
    malloc.free(data);
    _work();
  }

  void _work() => _r._priority.low(() {
    while (_r._ready(_r._model, _stream) != 0) {
      _r._decode(_r._model, _stream);
    }
  });

  /// Word pieces found since the last call.
  List<({String piece, int at})> take() {
    final Pointer<_Result> result = _r._result(_r._model, _stream);
    if (result == nullptr) return const [];
    try {
      final _Result r = result.ref;
      if (r.count <= _taken || r.times == nullptr) return const [];
      return [
        for (; _taken < r.count; _taken++)
          (
            piece: r.pieces[_taken].toDartString(),
            at: _startMs + (r.times[_taken] * 1000).round(),
          ),
      ];
    } finally {
      _r._freeResult(result);
    }
  }

  /// Someone stopped talking, or has been going for five minutes.
  bool get paused => _r._endpoint(_r._model, _stream) != 0;

  /// Half a second of silence pushes the last words out.
  void finish() {
    final int count = _rate ~/ 2;
    final Pointer<Float> data = calloc<Float>(count);
    _r._accept(_stream, _rate, data, count);
    calloc.free(data);
    _r._finished(_stream);
    _work();
  }

  void close() => _r._closeStream(_stream);
}

/// Runs work at low CPU priority, so scrolling and calls win. Dart moves
/// isolates between threads, but never inside one synchronous call, so the
/// thread gets its own priority back before anything else can use it.
class _Priority {
  new() {
    final c = DynamicLibrary.process();
    _get = c
        .lookupFunction<Int32 Function(Int32, Uint32), int Function(int, int)>(
          "getpriority",
        );
    _set = c
        .lookupFunction<
          Int32 Function(Int32, Uint32, Int32),
          int Function(int, int, int)
        >("setpriority");
  }
  late final int Function(int, int) _get;
  late final int Function(int, int, int) _set;

  T low<T>(T Function() work) {
    // Who 0 is the calling thread on Linux; elsewhere it is the process.
    if (Abi.current() != Abi.androidArm64) return work();
    final int before = _get(0, 0);
    _set(0, 0, 10);
    try {
      return work();
    } finally {
      _set(0, 0, before);
    }
  }
}
