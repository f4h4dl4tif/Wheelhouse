import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/test_library.dart';

void main() {
  test('relocating a root keeps track ids and user data after the folder moves', () async {
    final lib = await TestLibrary.create();
    addTearDown(lib.dispose);
    lib.add('tagged.mp3', 'Album/one.mp3');
    lib.add('tagged.flac', 'Album/two_%.flac'); // LIKE wildcards in the name
    await lib.scan();
    final before = await lib.allTracks();
    await lib.userData.setRating(before.first.id, 5);

    // The container moved: same files, new absolute path.
    final moved = p.join(lib.root.path, 'Moved', 'Documents');
    Directory(p.dirname(moved)).createSync();
    lib.music.renameSync(moved);
    final folder = (await lib.folders.all()).single;
    await lib.folders.relocateRoot(folder.id, folder.path, moved);

    final summary = await lib.scan(roots: [moved]);
    final after = await lib.allTracks();
    expect(after.map((t) => t.id), before.map((t) => t.id));
    expect(after.every((t) => p.isWithin(moved, t.path!) && t.isAvailable), isTrue);
    expect(summary.removed, 0);
    expect(summary.added, 0);
    expect(await lib.userData.rating(before.first.id), 5);
    expect((await lib.folders.all()).single.path, moved);
  });
}
