// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import 'models.dart';

class TextPolisher {
  // Only sounds that are never words. "like", "you know" and "I mean" carry
  // meaning too often ("I like it") to be deleted by a rule.
  static final _fillerPattern = RegExp(
    r'(?<![\p{L}\p{N}])(?:um+|uh+|erm+|ah+)(?![\p{L}\p{N}])[,]?[ \t]*',
    caseSensitive: false,
    unicode: true,
  );
  // A filler the engine wrote as its own sentence ("Android. Um. The") goes
  // with its full stop, or the text would read "Android.. The".
  static final _fillerSentencePattern = RegExp(
    r'(?<=^|[.!?…][ \t]*)(?:um+|uh+|erm+|ah+)[.,]?(?![\p{L}\p{N}])[ \t]*',
    caseSensitive: false,
    unicode: true,
  );

  // Speech engines punctuate the pause around a spoken command ("today,
  // period, new line, please"), so each command also takes the mark the
  // engine hung on it. A sentence-ending command replaces any pause mark
  // before it. The others take only a comma before them: a full stop there
  // belongs to the text ("etc. comma" stays "etc.,"), and so does a colon
  // before a line break.
  static final _spokenCommands = <RegExp, String>{
    _command('new paragraph', before: ','): '\n\n',
    _command('new line', before: ','): '\n',
    _command('question mark'): '?',
    _command('exclamation mark'): '!',
    _command('semicolon', before: ','): ';',
    _command('colon', before: ','): ':',
    _command('comma', before: ','): ',',
    _command('period'): '.',
  };

  static RegExp _command(String words, {String before = '[,;:.]'}) => RegExp(
    '(?:[ \\t]*$before)?[ \\t]*'
    '(?<![\\p{L}\\p{N}])${words.replaceAll(' ', r'\s+')}(?![\\p{L}\\p{N}])'
    '(?:[,.;:!?](?![\\p{L}\\p{N}.]))?',
    caseSensitive: false,
    unicode: true,
  );

  static const _terminalMarks = '.!?…。！？؟۔';
  static const _closingMarks = '"\'”’)]}»';
  static final _noFinalPeriodScript = RegExp(
    r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}]',
    unicode: true,
  );
  static const _abbreviations = {
    'e.g',
    'i.e',
    'etc',
    'vs',
    'mr',
    'mrs',
    'ms',
    'dr',
    'prof',
    'approx',
    'z.b',
    'd.h',
    'u.a',
  };

  String polish(
    String input, {
    required DictationMode mode,
    bool removeFillers = true,
    bool smartPunctuation = true,
  }) {
    var text = input.trim();
    if (text.isEmpty) return text;

    if (smartPunctuation) {
      text = _applyDictationCommands(text);
    }
    if (removeFillers) {
      text = text
          .replaceAll(_fillerSentencePattern, '')
          .replaceAll(_fillerPattern, '');
    }
    text = text
        .split('\n')
        .map((line) => line.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
        .join('\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    if (text.isEmpty) return text;
    if (smartPunctuation) {
      text = _fixPunctuation(text);
    }
    text = _applyMode(text, mode);
    return text.trim();
  }

  String _applyDictationCommands(String text) {
    var output = text;
    for (final entry in _spokenCommands.entries) {
      output = output.replaceAll(entry.key, entry.value);
    }
    return output;
  }

  String _fixPunctuation(String text) {
    var output = text
        .replaceAllMapped(
          RegExp(r'[ \t]+([,.!?;:…؟،])'),
          (match) => match.group(1)!,
        )
        // A comma or sentence mark glued to the next word gets its space.
        // Digits are left alone so 1,000 and 3.5 stay intact.
        .replaceAllMapped(
          RegExp(r'([,;!?؟،])(?=\p{L})', unicode: true),
          (match) => '${match.group(1)!} ',
        )
        // A full stop or colon only splits a lowercase word from a capital,
        // which keeps domains (example.com), times (10:30) and decimals.
        .replaceAllMapped(
          RegExp(r'(?<=\p{Ll})([.:])(?=\p{Lu})', unicode: true),
          (match) => '${match.group(1)!} ',
        )
        .replaceAll(RegExp(r'[ \t]+\n'), '\n')
        .replaceAll(RegExp(r'\n[ \t]+'), '\n')
        .trim();
    if (!_endsWithTerminalMark(output)) {
      output = '$output.';
    }
    return _capitalizeSentences(output);
  }

  bool _endsWithTerminalMark(String text) {
    var index = text.length - 1;
    while (index >= 0 && _closingMarks.contains(text[index])) {
      index -= 1;
    }
    if (index < 0) return true;
    final last = text[index];
    if (_terminalMarks.contains(last) || last == ':' || last == ';') {
      return true;
    }
    return _noFinalPeriodScript.hasMatch(last);
  }

  String _capitalizeSentences(String text) {
    final buffer = StringBuffer();
    var capitalizeNext = true;
    var afterTerminal = false;
    final lowercase = RegExp(r'\p{Ll}', unicode: true);
    for (var index = 0; index < text.length; index += 1) {
      final char = text[index];
      final isSpace = char == ' ' || char == '\t';
      if (afterTerminal) {
        if (isSpace) {
          capitalizeNext = true;
          afterTerminal = false;
        } else if (!_closingMarks.contains(char)) {
          afterTerminal = false;
        }
      }
      if (capitalizeNext && lowercase.hasMatch(char)) {
        buffer.write(char.toUpperCase());
        capitalizeNext = false;
      } else {
        if (capitalizeNext && !isSpace && !_openingMark(char)) {
          capitalizeNext = false;
        }
        buffer.write(char);
      }
      if (char == '\n') {
        capitalizeNext = true;
        afterTerminal = false;
      } else if (_terminalMarks.contains(char) &&
          !_endsWithAbbreviation(text, index)) {
        afterTerminal = true;
      }
    }
    return buffer.toString();
  }

  bool _openingMark(String char) => '"\'“‘([{«-'.contains(char);

  bool _endsWithAbbreviation(String text, int dotIndex) {
    if (text[dotIndex] != '.') return false;
    var start = dotIndex;
    while (start > 0 && RegExp(r'[A-Za-z.]').hasMatch(text[start - 1])) {
      start -= 1;
    }
    final token = text.substring(start, dotIndex).toLowerCase();
    return _abbreviations.contains(token);
  }

  String _applyMode(String text, DictationMode mode) {
    return switch (mode.id) {
      'message' => _messageStyle(text),
      'notes' => _notes(text),
      'prompt' => _promptStyle(text),
      _ => _applyCustomInstruction(text, mode.instruction),
    };
  }

  String _messageStyle(String text) =>
      text.replaceAll(RegExp(r'\s*\n+\s*'), ' ');

  String _promptStyle(String text) => 'Task: $text';

  static final _bulletInstructionPattern = RegExp(
    r'\bbullet(s|ed|ing|\s*point)?\b|\bnotes?\b|\blist\b',
    caseSensitive: false,
  );
  static final _conciseInstructionPattern = RegExp(
    r'\bconcise\b|\bmessage\b|\bchat\b|\bshort\b|\b(one|single)[\s-]line\b|\bno\s+(line\s*breaks|paragraphs)\b',
    caseSensitive: false,
  );
  static final _taskInstructionPattern = RegExp(
    r'\btask\b|\bprompt\b|\binstruction\b',
    caseSensitive: false,
  );

  /// Custom modes have no built-in id to switch on, but their instruction
  /// promises to shape the output. Cleanup is rule-based, so the same keyword
  /// families the built-in modes cover pick the formatting.
  String _applyCustomInstruction(String text, String instruction) {
    if (_bulletInstructionPattern.hasMatch(instruction)) return _notes(text);
    if (_conciseInstructionPattern.hasMatch(instruction)) {
      return _messageStyle(text);
    }
    if (_taskInstructionPattern.hasMatch(instruction)) {
      return _promptStyle(text);
    }
    return text;
  }

  String _notes(String text) {
    final sentences = text
        .split(RegExp(r'(?<=[.!?…。！？؟])\s+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty);
    return sentences.map((line) => '- $line').join('\n');
  }
}
