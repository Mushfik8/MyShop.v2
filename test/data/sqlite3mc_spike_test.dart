import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('sqlite3mc encrypts database at rest and blocks wrong keys', () {
    final tempDir = Directory.systemTemp.createTempSync('hishabflow_mc_');
    addTearDown(() => tempDir.deleteSync(recursive: true));
    final dbPath = p.join(tempDir.path, 'encrypted_test.sqlite');

    final db = sqlite3.open(dbPath);
    db.execute("PRAGMA key = 'super-secret-256bit-hex';");
    db.execute('CREATE TABLE secrets (id INTEGER PRIMARY KEY, val TEXT);');
    db.execute("INSERT INTO secrets (val) VALUES ('HishabFlow');");
    db.close();

    // Verify encrypted bytes on disk do NOT contain plaintext table/value
    final rawBytes = File(dbPath).readAsBytesSync();
    final rawText = String.fromCharCodes(rawBytes);
    expect(rawText.contains('SQLite format 3'), isFalse);
    expect(rawText.contains('HishabFlow'), isFalse);

    // Opening without key must fail to read encrypted schema
    final wrongDb = sqlite3.open(dbPath);
    expect(
      () => wrongDb.select('SELECT * FROM secrets;'),
      throwsA(isA<SqliteException>()),
    );
    wrongDb.close();

    // Opening with correct key succeeds
    final okDb = sqlite3.open(dbPath);
    okDb.execute("PRAGMA key = 'super-secret-256bit-hex';");
    final rows = okDb.select('SELECT val FROM secrets;');
    expect(rows.single['val'], 'HishabFlow');
    okDb.close();
  });
}
