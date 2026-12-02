/// 非 Web 平台的桥接占位实现：手机端直接用系统 TTS，不走服务端音频。
library;

import 'dart:typed_data';

bool speak(String text, {double rate = 0.7}) => false;

void warmUpSpeech() {}

void stopSpeak() {}

Future<bool> playAudioBytes(Uint8List bytes) async => false;

void stopAudio() {}

void downloadBytes(String filename, String mimeType, Uint8List bytes) {}

void lockPageScroll() {}
