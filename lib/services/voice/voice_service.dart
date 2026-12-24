import 'package:speech_to_text/speech_to_text.dart';

/// Thin wrapper over the platform speech recognizer. Audio is handled by the
/// Android system recognizer; Orbive only receives the transcript.
class VoiceService {
  final SpeechToText _stt = SpeechToText();
  bool _ready = false;

  // The recogniser is one shared engine that keeps only the FIRST listeners it is given. Orbive has two users of
  // it (commands and the call assistant), so events go to whichever one is listening now.
  static VoiceService? _current;
  void Function(String error)? _onError;
  void Function(String status)? _onStatus;

  Future<bool> init({
    void Function(String error)? onError,
    void Function(String status)? onStatus,
  }) async {
    _onError = onError;
    _onStatus = onStatus;
    _current ??= this;
    _ready = await _stt.initialize(
      onError: (e) => _current?._onError?.call(e.errorMsg),
      onStatus: (s) => _current?._onStatus?.call(s),
    );
    return _ready;
  }

  bool get isListening => _stt.isListening;

  Future<void> listen({
    required void Function(String text, bool isFinal) onResult,
    required void Function(double level) onLevel,
    String? localeId,
    bool patient = false,
  }) async {
    _current = this;
    await _stt.listen(
      onResult: (r) => onResult(r.recognizedWords, r.finalResult),
      onSoundLevelChange: (l) => onLevel(((l + 2) / 12).clamp(0.0, 1.0)),
      localeId: localeId,
      listenFor: Duration(seconds: patient ? 60 : 30),
      pauseFor: Duration(seconds: patient ? 6 : 3),
      listenOptions: SpeechListenOptions(
        partialResults: true,
        cancelOnError: true,
      ),
    );
  }

  Future<void> stop() => _stt.stop();
  Future<void> cancel() => _stt.cancel();
}
