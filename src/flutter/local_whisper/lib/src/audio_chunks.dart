// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Mono 16-bit PCM audio read from a WAV file.
class PcmAudio {
  const PcmAudio(this.samples, this.sampleRate);

  final Int16List samples;
  final int sampleRate;

  double get duration => sampleRate <= 0 ? 0 : samples.length / sampleRate;
}

class AudioFormatException implements Exception {
  const AudioFormatException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Reads a PCM WAV file and folds any extra channels into mono. Both
/// recorders write 16 kHz mono 16-bit files, so anything else means the file
/// is damaged or came from somewhere unexpected.
Future<PcmAudio> readPcmWav(String path) async {
  final bytes = await File(path).readAsBytes();
  return parsePcmWav(bytes);
}

PcmAudio parsePcmWav(Uint8List bytes) {
  if (bytes.length < 12) {
    throw const AudioFormatException('The recording file is empty.');
  }
  final data = ByteData.sublistView(bytes);
  String tag(int offset) => String.fromCharCodes(bytes, offset, offset + 4);
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') {
    throw const AudioFormatException('The recording is not a WAV file.');
  }
  var offset = 12;
  int? channels;
  int? sampleRate;
  int? bitsPerSample;
  int? format;
  while (offset + 8 <= bytes.length) {
    final id = tag(offset);
    var size = data.getUint32(offset + 4, Endian.little);
    final body = offset + 8;
    if (id == 'fmt ') {
      format = data.getUint16(body, Endian.little);
      channels = data.getUint16(body + 2, Endian.little);
      sampleRate = data.getUint32(body + 4, Endian.little);
      bitsPerSample = data.getUint16(body + 14, Endian.little);
    } else if (id == 'data') {
      // A recorder stopped hard can leave the size field at zero or past
      // the end; the bytes that are present are still usable.
      if (size == 0 || body + size > bytes.length) {
        size = bytes.length - body;
      }
      if (format != 1 || bitsPerSample != 16 || channels == null) {
        throw const AudioFormatException(
          'The recording is not 16-bit PCM audio.',
        );
      }
      final frameCount = size ~/ (2 * channels);
      final samples = Int16List(frameCount);
      for (var frame = 0; frame < frameCount; frame += 1) {
        var sum = 0;
        for (var channel = 0; channel < channels; channel += 1) {
          sum += data.getInt16(
            body + (frame * channels + channel) * 2,
            Endian.little,
          );
        }
        samples[frame] = sum ~/ channels;
      }
      return PcmAudio(samples, sampleRate ?? 16000);
    }
    offset = body + size + (size.isOdd ? 1 : 0);
  }
  throw const AudioFormatException('The recording has no audio data.');
}

Uint8List encodePcmWav(Int16List samples, int sampleRate) {
  final dataBytes = samples.length * 2;
  final buffer = ByteData(44 + dataBytes);
  void writeTag(int offset, String value) {
    for (var index = 0; index < 4; index += 1) {
      buffer.setUint8(offset + index, value.codeUnitAt(index));
    }
  }

  writeTag(0, 'RIFF');
  buffer.setUint32(4, 36 + dataBytes, Endian.little);
  writeTag(8, 'WAVE');
  writeTag(12, 'fmt ');
  buffer.setUint32(16, 16, Endian.little);
  buffer.setUint16(20, 1, Endian.little);
  buffer.setUint16(22, 1, Endian.little);
  buffer.setUint32(24, sampleRate, Endian.little);
  buffer.setUint32(28, sampleRate * 2, Endian.little);
  buffer.setUint16(32, 2, Endian.little);
  buffer.setUint16(34, 16, Endian.little);
  writeTag(36, 'data');
  buffer.setUint32(40, dataBytes, Endian.little);
  for (var index = 0; index < samples.length; index += 1) {
    buffer.setInt16(44 + index * 2, samples[index], Endian.little);
  }
  return buffer.buffer.asUint8List();
}

/// Splits long audio into chunks no longer than [maxChunkSeconds].
///
/// Each cut lands on the quietest quarter second in the last stretch of its
/// window, so a word is not cut in half where a pause was available. Works
/// on any numeric sample list so both 16-bit and float audio can use it.
List<(int, int)> splitPoints(
  List<num> samples,
  int sampleRate, {
  required double maxChunkSeconds,
  double minChunkSeconds = 30,
  double searchSeconds = 20,
  double frameSeconds = 0.25,
}) {
  final total = samples.length;
  final maxLength = math.max(
    (maxChunkSeconds * sampleRate).toInt(),
    (math.min(minChunkSeconds, maxChunkSeconds) * sampleRate).toInt(),
  );
  if (maxLength <= 0 || total <= maxLength) return [(0, total)];
  final frame = math.max(1, (frameSeconds * sampleRate).toInt());
  final search = (math.min(searchSeconds, maxChunkSeconds / 3) * sampleRate)
      .toInt();
  final chunks = <(int, int)>[];
  var start = 0;
  while (total - start > maxLength) {
    final windowEnd = start + maxLength;
    final searchStart = math.max(start + frame, windowEnd - search);
    var bestCut = windowEnd;
    double? bestEnergy;
    var position = searchStart;
    while (position + frame <= windowEnd) {
      var energy = 0.0;
      for (var index = position; index < position + frame; index += 1) {
        final value = samples[index].toDouble();
        energy += value * value;
      }
      energy /= frame;
      if (bestEnergy == null || energy < bestEnergy) {
        bestEnergy = energy;
        bestCut = position + frame ~/ 2;
      }
      position += frame;
    }
    chunks.add((start, bestCut));
    start = bestCut;
  }
  if (total > start) chunks.add((start, total));
  return chunks;
}
