import 'dart:io';

import '../../denial/plugins/denial_desktop/lib/src/widgets/osk/osk_pinyin.dart';

Future<void> main(List<String> args) async {
  void check(bool ok, String message) {
    if (!ok) throw StateError(message);
  }

  final table = OskPinyin.fromTsv(
    'ni\t你\t呢\t泥\t拟\nhao\t好\nnihao\t你好\nshijie\t世界\nxi\t西\nan\t安\nxian\t先\t现\n',
  );
  check(
    table.candidates('ni').take(4).join() == '你呢泥拟',
    'All ranked candidates remain accessible',
  );
  check(
    table.candidates('ni').last == 'ni',
    'Literal spelling remains available',
  );
  check(
    table.candidates('niha').first == '你好',
    'Partial full spelling completes',
  );
  check(
    table.candidates('nihaoshijie').first == '你好世界',
    'Known words compose without losing spelling',
  );
  check(
    table.candidates("xi'an").first == '西安',
    'Explicit syllable boundaries take precedence',
  );
  check(
    table.candidates('ni', limit: 1).single == '你',
    'Single-candidate lookup returns Chinese',
  );
  check(
    table.candidates('').isEmpty && table.candidates('ni', limit: 0).isEmpty,
    'Empty and bounded requests',
  );
  check(
    table.candidates('zzz').single == 'zzz',
    'Unknown spelling stays editable',
  );
  table.remember('ni', '拟');
  check(table.candidates('ni').first == '拟', 'Chosen candidate moves forward');
  final directory = await Directory.systemTemp.createTemp('denial-osk-test-');
  try {
    final lexicon = File('${directory.path}/pinyin.tsv');
    await lexicon.writeAsString('ni\t你\t呢\t拟\n');
    final user = '${directory.path}/user.json';
    final first = await OskPinyin.load(lexicon.path, userPath: user);
    first.remember('ni', '拟');
    await first.flush();
    final copy = await lexicon.copy('${directory.path}/second.tsv');
    final restored = await OskPinyin.load(copy.path, userPath: user);
    check(
      restored.candidates('ni').first == '拟',
      'User ranking survives a fresh load',
    );
    await File(user).writeAsString('{broken json');
    final third = await lexicon.copy('${directory.path}/third.tsv');
    check(
      (await OskPinyin.load(
            third.path,
            userPath: user,
          )).candidates('ni').first ==
          '你',
      'Corrupt learning data preserves base typing',
    );
    final missing = '${directory.path}/missing.tsv';
    try {
      await OskPinyin.load(missing, userPath: user);
    } on FileSystemException {
      /* expected */
    }
    await lexicon.copy(missing);
    check(
      (await OskPinyin.load(missing, userPath: user)).candidates('ni').first ==
          '你',
      'A missing dictionary can be retried after installation',
    );
  } finally {
    await directory.delete(recursive: true);
  }
  if (args.isNotEmpty) {
    final real = OskPinyin.fromTsv(
      await File(args.single).readAsString(),
      completions: await File(
        '${File(args.single).parent.path}/pinyin-completions.tsv',
      ).readAsString(),
    );
    check(
      real.candidates('niha').first == '你好',
      'Completion outranks premature segmentation',
    );
    for (final entry in {
      'nihao': '你好',
      'zhongguo': '中国',
      'shurufa': '输入法',
      'cdb': '词典笔',
      'bilibil i'.replaceAll(' ', ''): '哔哩哔哩',
    }.entries) {
      check(
        real.candidates(entry.key).contains(entry.value),
        'Dictionary missing ${entry.key}',
      );
    }
    check(
      real.candidates('yi').length > 16,
      'Individual character lookup is no longer cut to sixteen',
    );
    final watch = Stopwatch()..start();
    for (var n = 0; n < 1000; ++n) {
      real.candidates('nihaoshijieshipin');
    }
    watch.stop();
    print(
      'Full dictionary lookup: ${watch.elapsedMilliseconds} ms / 1000 requests',
    );
  }
  print(
    'Passed: full spelling, completion, phrases, boundaries, literal input, candidate learning, persistence and corrupt storage',
  );
}
